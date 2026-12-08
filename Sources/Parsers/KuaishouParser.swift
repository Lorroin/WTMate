import Foundation

/// 快手 / 快手极速版 / 快手图文
final class KuaishouParser: MediaParser {

    let platform: MediaPlatform = .kuaishou

    private func headers() -> [String: String] {
        [
            "User-Agent": UA.kuaishouApp,
            "Referer": "https://www.kuaishou.com/",
            "Cookie": "did=web_\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16)); clientid=3; client_key=65890b29effe9edb"
        ]
    }

    func parse(_ url: URL) async throws -> ParseResult {
        let client = HTTPClient.shared

        // 1) 展开短链
        var finalURL = url
        let s = url.absoluteString
        let hasID = s.containsMatch(#"/short-video/[A-Za-z0-9_-]{6,}"#) || s.containsMatch(#"/fw/photo/[A-Za-z0-9_-]{6,}"#)
        if !hasID {
            finalURL = (try? await client.expand(url, headers: headers())) ?? url
        }

        guard let photoID = extractPhotoID(from: finalURL.absoluteString) ?? extractPhotoID(from: s) else {
            throw ParseError.notFound("没能识别快手作品 ID")
        }

        // 2) 移动端详情页（多域名轮询）
        let pages = [
            "https://m.gifshow.com/fw/photo/photo?id=\(photoID)",
            "https://v.m.chenzhongtech.com/fw/photo/photo?id=\(photoID)",
            "https://www.kuaishou.com/short-video/\(photoID)",
            "https://m.kuaishou.com/short-video/\(photoID)"
        ]

        for page in pages {
            guard let u = URL(string: page) else { continue }
            guard let resp = try? await client.get(u, headers: headers()) else { continue }
            let html = resp.text

            var assets = parseFromJSON(html: html, photoID: photoID)
            if assets.isEmpty {
                assets = parseFromRegex(html: html, photoID: photoID)
            }
            guard !assets.isEmpty else { continue }

            let title = extractTitle(html: html) ?? "快手作品-\(photoID.prefix(8))"
            // 快手把作者塞在 INIT_STATE 里，字段名不稳定，两种都试
            let author = html.firstMatch(#""userName"\s*:\s*"([^"]{1,40})""#)
                ?? html.firstMatch(#""author"\s*:\s*\{[^}]*"name"\s*:\s*"([^"]{1,40})""#)
            return ParseResult(platform: platform.displayName,
                               title: title,
                               author: (author?.trimmed.isEmpty == false) ? author!.trimmed : nil,
                               sourceURL: url,
                               assets: assets)
        }

        throw ParseError.notFound("快手解析失败：接口已变更或作品需要登录（\(photoID)）")
    }

    // MARK: - JSON 路线

    private func parseFromJSON(html: String, photoID: String) -> [MediaAsset] {
        let candidates = ["window.INIT_STATE", "__APOLLO_STATE__", "window.__INITIAL_STATE__", "window.INIT_STATE="]
        var root: [String: Any]?
        for marker in candidates {
            if let obj = JSONExtractor.parseObject(after: marker, in: html) {
                root = obj
                break
            }
        }
        guard let root else { return [] }

        // 找到承载作品信息的那一层
        var photo: [String: Any]?
        if let fw = root["fw/photo/photo"] as? [String: Any] {
            photo = fw
        } else if let p = root["photo"] as? [String: Any] {
            photo = p
        } else {
            // 深层搜索
            for (_, v) in root {
                if let d = v as? [String: Any] {
                    for (_, v2) in d {
                        if let d2 = v2 as? [String: Any], d2["photoId"] != nil || d2["mainMvUrls"] != nil {
                            photo = d2
                            break
                        }
                    }
                }
                if photo != nil { break }
            }
        }
        guard let photo else { return [] }

        let title = (photo["caption"] as? String)?.htmlDecoded.trimmed
        let resolvedTitle = (title?.isEmpty == false) ? title! : "快手作品-\(photoID.prefix(8))"
        let h = headers()
        var assets: [MediaAsset] = []

        // 图集
        if let atlas = photo["atlas"] as? [String: Any] {
            let list = (atlas["cdnList"] as? [[String: Any]])
                ?? (atlas["list"] as? [[String: Any]])
                ?? (atlas["images"] as? [[String: Any]])
                ?? []
            for (idx, item) in list.enumerated() {
                if let s = item["url"] as? String, let u = URL(string: s) {
                    assets.append(MediaAsset(kind: .image,
                                             remoteURL: u,
                                             title: "\(resolvedTitle)_\(idx + 1)",
                                             platform: platform.displayName,
                                             fileExtension: ParseHelpers.fileExtension(for: u),
                                             headers: h,
                                             note: "第 \(idx + 1) 张"))
                }
            }
        }
        if assets.isEmpty, let imgs = photo["images"] as? [[String: Any]] {
            for (idx, item) in imgs.enumerated() {
                if let s = JSONExtractor.firstURLString(item), let u = URL(string: s) {
                    assets.append(MediaAsset(kind: .image,
                                             remoteURL: u,
                                             title: "\(resolvedTitle)_\(idx + 1)",
                                             platform: platform.displayName,
                                             fileExtension: ParseHelpers.fileExtension(for: u),
                                             headers: h))
                }
            }
        }
        if !assets.isEmpty { return assets }

        // 视频：manifest 里挑最高清晰度
        var best: (url: String, height: Int)?
        if let manifest = photo["manifest"] as? [String: Any],
           let sets = manifest["adaptationSet"] as? [[String: Any]] {
            for set in sets {
                if let reps = set["representation"] as? [[String: Any]] {
                    for rep in reps {
                        guard let s = rep["url"] as? String, s.hasPrefix("http") else { continue }
                        let height = (rep["height"] as? Int) ?? 0
                        if best == nil || height > best!.height {
                            best = (s, height)
                        }
                    }
                }
            }
        }

        // mainMvUrls（无水印主地址）
        if best == nil, let list = photo["mainMvUrls"] as? [[String: Any]], let first = list.first,
           let s = first["url"] as? String {
            best = (s, 0)
        }
        if best == nil, let s = photo["srcNoMark"] as? String {
            best = (s, 0)
        }
        if best == nil, let s = photo["photoUrl"] as? String {
            best = (s, 0)
        }
        // 万金油：递归采集
        if best == nil {
            var found: [String] = []
            URLHunter.harvest(photo, into: &found)
            let deduped = URLHunter.dedupe(found).filter { !$0.lowercased().contains(".jpg") && !$0.lowercased().contains(".png") }
            if let s = deduped.first { best = (s, 0) }
        }

        guard let bestURL = best?.url, let u = URL(string: bestURL.htmlDecoded) else { return assets }

        var cover: URL?
        if let c = (photo["coverUrl"] as? String) ?? (photo["coverUrls"] as? [[String: Any]])?.first?["url"] as? String {
            cover = URL(string: c)
        }

        var note = ""
        if let d = photo["duration"] as? Int, d > 0 {
            note = String(format: "时长 %.1fs", Double(d) / 1000.0)
        }
        if let height = best?.height, height > 0 {
            note += note.isEmpty ? "\(height)p" : " · \(height)p"
        }

        assets.append(MediaAsset(kind: .video,
                                 remoteURL: u,
                                 coverURL: cover,
                                 title: resolvedTitle,
                                 platform: platform.displayName,
                                 fileExtension: "mp4",
                                 headers: h,
                                 note: note))
        return assets
    }

    // MARK: - 正则路线

    private func parseFromRegex(html: String, photoID: String) -> [MediaAsset] {
        let title = extractTitle(html: html) ?? "快手作品-\(photoID.prefix(8))"
        var urls: [String] = []

        for pattern in [
            #""srcNoMark"\s*:\s*"([^"]+)""#,
            #""mainMvUrls"\s*:\s*\[\s*\{[^}]*?"url"\s*:\s*"([^"]+)""#,
            #""photoUrl"\s*:\s*"([^"]+)""#,
            #""representation"\s*:\s*\[\s*\{[^}]*?"url"\s*:\s*"([^"]+)""#,
            #"<video[^>]+src="([^"]+)""#
        ] {
            urls.append(contentsOf: html.allMatches(pattern))
        }

        // 图集
        let atlasURLs = html.allMatches(#""cdnList"\s*:\s*\[\s*\{[^}]*?"url"\s*:\s*"([^"]+)""#)

        var assets: [MediaAsset] = []
        let h = headers()

        for (idx, raw) in URLHunter.dedupe(atlasURLs).enumerated() {
            let clean = raw.replacingOccurrences(of: "\\u002F", with: "/").htmlDecoded
            guard let u = URL(string: clean) else { continue }
            assets.append(MediaAsset(kind: .image, remoteURL: u, title: "\(title)_\(idx + 1)",
                                     platform: platform.displayName,
                                     fileExtension: ParseHelpers.fileExtension(for: u), headers: h))
        }
        if !assets.isEmpty { return assets }

        for raw in URLHunter.dedupe(urls) {
            let clean = raw.replacingOccurrences(of: "\\u002F", with: "/").htmlDecoded
            guard let u = URL(string: clean) else { continue }
            if u.pathExtension.lowercased() == "jpg" || u.pathExtension.lowercased() == "png" { continue }
            assets.append(MediaAsset(kind: .video, remoteURL: u, title: title,
                                     platform: platform.displayName,
                                     fileExtension: "mp4", headers: h))
            break
        }
        return assets
    }

    // MARK: - 工具

    private func extractPhotoID(from s: String) -> String? {
        for p in [
            #"/short-video/([A-Za-z0-9_-]{6,})"#,
            #"/fw/photo/([A-Za-z0-9_-]{6,})"#,
            #"/photo/([A-Za-z0-9_-]{6,})"#,
            #"[?&]photoId=([A-Za-z0-9_-]{6,})"#
        ] {
            if let m = s.firstMatch(p) { return m }
        }
        return nil
    }

    private func extractTitle(html: String) -> String? {
        if let t = html.firstMatch(#""caption"\s*:\s*"([^"]{1,200})""#) {
            let decoded = t.replacingOccurrences(of: "\\u002F", with: "/")
                .replacingOccurrences(of: "\\n", with: " ")
                .htmlDecoded
                .trimmed
            if !decoded.isEmpty { return decoded }
        }
        return ParseHelpers.pageTitle(html)
    }
}
