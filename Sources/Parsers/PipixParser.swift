import Foundation

/// 皮皮虾
final class PipixParser: MediaParser {

    let platform: MediaPlatform = .pipix

    private let h: [String: String] = [
        "User-Agent": UA.iphone,
        "Referer": "https://h5.pipix.com/",
        "Accept": "application/json, text/plain, */*"
    ]

    func parse(_ url: URL) async throws -> ParseResult {
        let client = HTTPClient.shared

        var finalURL = url
        let s = url.absoluteString
        if s.contains("/s/") || !s.containsMatch(#"/item/\d{6,}"#) {
            finalURL = (try? await client.expand(url, headers: h)) ?? url
        }

        let itemID = finalURL.absoluteString.firstMatch(#"/item/(\d{6,})"#)
            ?? s.firstMatch(#"/item/(\d{6,})"#)
            ?? s.firstMatch(#"[?&]item_id=(\d{6,})"#)
            ?? s.firstMatch(#"/s/([A-Za-z0-9]+)"#)

        guard let itemID else {
            throw ParseError.notFound("没能识别皮皮虾作品 ID")
        }

        // 数字 ID 走接口
        if itemID.allSatisfy({ $0.isNumber }) {
            let api = "https://h5.pipix.com/bds/webapi/item/detail/?item_id=\(itemID)&source=share"
            if let json = try? await client.getJSON(api, headers: h),
               let data = json["data"] as? [String: Any],
               let item = data["item"] as? [String: Any] {
                if let result = build(item: item, itemID: itemID, source: url) { return result }
            }
        }

        // 页面兜底
        if let resp = try? await client.get(finalURL, headers: h) {
            let html = resp.text
            if let json = JSONExtractor.parseObject(after: "window._SSR_HYDRATED_DATA", in: html)
                ?? JSONExtractor.parseObject(after: "__INITIAL_STATE__", in: html) {
                if let data = json["data"] as? [String: Any],
                   let item = data["item"] as? [String: Any],
                   let result = build(item: item, itemID: itemID, source: url) {
                    return result
                }
            }
            // 正则
            var urls = html.allMatches(#""url_list"\s*:\s*\[\s*"([^"]+\.mp4[^"]*)""#)
            if urls.isEmpty { urls = html.allMatches(#""url"\s*:\s*"([^"]+\.mp4[^"]*)""#) }
            if !urls.isEmpty {
                var assets: [MediaAsset] = []
                for raw in URLHunter.dedupe(urls) {
                    let clean = raw.replacingOccurrences(of: "\\u002F", with: "/").htmlDecoded
                    guard let u = URL(string: clean) else { continue }
                    assets.append(MediaAsset(kind: .video, remoteURL: u, title: "皮皮虾视频",
                                             platform: platform.displayName, fileExtension: "mp4", headers: h))
                    break
                }
                if !assets.isEmpty {
                    return ParseResult(platform: platform.displayName, title: "皮皮虾视频", sourceURL: url, assets: assets)
                }
            }
        }

        throw ParseError.notFound("皮皮虾解析失败：内容可能已删除")
    }

    private func build(item: [String: Any], itemID: String, source: URL) -> ParseResult? {
        let content = (item["content"] as? String)?.htmlDecoded.trimmed
        let title = (content?.isEmpty == false ? content! : "皮皮虾-\(itemID.prefix(8))")
        var assets: [MediaAsset] = []

        // 图集
        for key in ["imgs", "images", "image_list"] {
            if let list = item[key] as? [[String: Any]], !list.isEmpty {
                for (idx, img) in list.enumerated() {
                    var urlStr: String?
                    if let urls = img["url_list"] as? [String] {
                        urlStr = urls.first
                    }
                    if urlStr == nil { urlStr = img["url"] as? String }
                    guard let s = urlStr, let u = URL(string: s) else { continue }
                    assets.append(MediaAsset(kind: .image, remoteURL: u, title: "\(title)_\(idx + 1)",
                                             platform: platform.displayName,
                                             fileExtension: ParseHelpers.fileExtension(for: u), headers: h))
                }
                if !assets.isEmpty { return ParseResult(platform: platform.displayName, title: title, sourceURL: source, assets: assets) }
            }
        }

        // 视频
        if let video = item["video"] as? [String: Any] {
            var best: String?
            if let urls = video["url_list"] as? [String], let first = urls.first {
                best = first
            }
            if best == nil { best = JSONExtractor.firstURLString(video) }
            if let s = best, let u = URL(string: s.htmlDecoded) {
                var cover: URL?
                if let c = video["cover_image"] as? [String: Any],
                   let cu = c["url_list"] as? [String], let cf = cu.first {
                    cover = URL(string: cf)
                }
                var note = ""
                if let d = video["video_duration"] as? Double {
                    note = String(format: "时长 %.1fs", d)
                } else if let d = video["video_duration"] as? Int {
                    note = "时长 \(d)s"
                }
                assets.append(MediaAsset(kind: .video, remoteURL: u, coverURL: cover, title: title,
                                         platform: platform.displayName, fileExtension: "mp4",
                                         headers: h, note: note))
            }
        }

        guard !assets.isEmpty else { return nil }
        return ParseResult(platform: platform.displayName, title: title, sourceURL: source, assets: assets)
    }
}
