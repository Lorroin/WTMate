import Foundation

/// 小红书（视频 / 图文）
final class XiaohongshuParser: MediaParser {

    let platform: MediaPlatform = .xiaohongshu

    private func headers() -> [String: String] {
        [
            "User-Agent": UA.xhsApp,
            "Referer": "https://www.xiaohongshu.com/",
            "Accept": "text/html,application/xhtml+xml,application/json;q=0.9,*/*;q=0.8"
        ]
    }

    func parse(_ url: URL) async throws -> ParseResult {
        let client = HTTPClient.shared

        // 0) 预热拿 a1 cookie，否则详情页会返回登录墙
        await client.warmUp("https://www.xiaohongshu.com/")

        // 1) 展开短链
        var finalURL = url
        let s = url.absoluteString
        let hasID = s.containsMatch(#"/(?:explore|discovery/item|item)/([0-9a-f]{20,32})"#)
        if !hasID {
            finalURL = (try? await client.expand(url, headers: headers())) ?? url
        }

        guard let noteID = extractNoteID(from: finalURL.absoluteString) ?? extractNoteID(from: s) else {
            throw ParseError.notFound("没能识别小红书笔记 ID")
        }

        // 2) 保留 xsec_token（重要：没有它会被风控）
        var token: String?
        if let q = finalURL.query {
            token = q.firstMatch(#"xsec_token=([^&]+)"#, group: 1)
        }

        var candidates: [String] = []
        if let t = token {
            candidates.append("https://www.xiaohongshu.com/explore/\(noteID)?xsec_token=\(t)&xsec_source=app_share")
        }
        candidates.append("https://www.xiaohongshu.com/explore/\(noteID)")
        candidates.append("https://www.xiaohongshu.com/discovery/item/\(noteID)")

        for link in candidates {
            guard let u = URL(string: link) else { continue }
            guard let resp = try? await client.get(u, headers: headers()) else { continue }
            let html = resp.text

            if let result = parseHTML(html: html, noteID: noteID, source: url) {
                return result
            }
        }

        // 3) 移动端分享页兜底
        if let u = URL(string: "https://www.xiaohongshu.com/discovery/item/\(noteID)?source=item_share") ,
           let resp = try? await client.get(u, headers: headers()) ,
           let result = parseHTML(html: resp.text, noteID: noteID, source: url) {
            return result
        }

        throw ParseError.notFound("小红书解析失败：笔记可能需要登录或被删除（\(noteID)）")
    }

    // MARK: - 页面解析

    private func parseHTML(html: String, noteID: String, source: URL) -> ParseResult? {
        if let json = JSONExtractor.parseObject(after: "window.__INITIAL_STATE__", in: html) {
            if let result = parseState(json: json, noteID: noteID, source: source) {
                return result
            }
        }
        return parseViaRegex(html: html, noteID: noteID, source: source)
    }

    private func parseState(json: [String: Any], noteID: String, source: URL) -> ParseResult? {
        var note: [String: Any]?

        // 标准结构 note.noteDetailMap[noteID].note
        if let noteRoot = json["note"] as? [String: Any] {
            if let map = noteRoot["noteDetailMap"] as? [String: Any] {
                if let entry = map[noteID] as? [String: Any], let n = entry["note"] as? [String: Any] {
                    note = n
                } else {
                    for (_, v) in map {
                        if let entry = v as? [String: Any], let n = entry["note"] as? [String: Any] {
                            note = n
                            break
                        }
                    }
                }
            }
            if note == nil, let n = noteRoot["noteData"] as? [String: Any] { note = n }
            if note == nil, let n = noteRoot["note"] as? [String: Any], n["imageList"] != nil { note = n }
        }
        if note == nil, let n = json["noteData"] as? [String: Any] { note = n }
        if note == nil, let detail = json["noteDetailMap"] as? [String: Any] {
            for (_, v) in detail {
                if let entry = v as? [String: Any], let n = entry["note"] as? [String: Any] {
                    note = n
                    break
                }
            }
        }

        guard let note else { return nil }

        let titleRaw = (note["title"] as? String)?.trimmed
        let desc = (note["desc"] as? String)?.trimmed
        var title = titleRaw?.isEmpty == false ? titleRaw! : (desc ?? "")
        if title.isEmpty { title = "小红书笔记-\(noteID.prefix(8))" }
        if title.count > 60 { title = String(title.prefix(60)) }

        // 作者：note.user.nickname，嗅探器兜底
        let author = (((note["user"] as? [String: Any])?["nickname"] as? String).nonEmptyTrimmed)
            ?? ParseResult.sniffAuthor(from: note)

        let h = headers()
        var assets: [MediaAsset] = []

        // 图片
        let imageList = (note["imageList"] as? [[String: Any]]) ?? []
        for (idx, img) in imageList.enumerated() {
            var urlStr: String?
            // infoList 里挑 URL 最长的那一档（通常是原图）
            if let infos = img["infoList"] as? [[String: Any]], !infos.isEmpty {
                let urls = infos.compactMap { $0["url"] as? String }
                urlStr = urls.max(by: { $0.count < $1.count })
            }
            if urlStr == nil { urlStr = img["urlDefault"] as? String }
            if urlStr == nil { urlStr = img["urlPre"] as? String }
            if urlStr == nil { urlStr = img["url"] as? String }
            guard let s = urlStr, let u = URL(string: s.htmlDecoded) else { continue }
            let paired = ParseHelpers.pairedVideoURL(in: img)
            assets.append(MediaAsset(kind: paired != nil ? .livePhoto : .image,
                                     remoteURL: u,
                                     pairedVideoURL: paired,
                                     coverURL: u,
                                     title: "\(title)_\(idx + 1)",
                                     platform: platform.displayName,
                                     fileExtension: ParseHelpers.fileExtension(for: u),
                                     headers: h,
                                     note: paired != nil ? "第 \(idx + 1) 张 · 实况" : "第 \(idx + 1) 张"))
        }

        // 视频
        if let video = note["video"] as? [String: Any] {
            var videoURL: URL?
            var noteText = ""

            // stream.h264 / h265 / av1：按分辨率降序、码率降序取最高档
            if let media = video["media"] as? [String: Any],
               let streams = media["stream"] as? [String: Any] {

                for codec in ["h264", "h265", "av1"] {
                    guard let list = streams[codec] as? [[String: Any]], !list.isEmpty else { continue }

                    let sorted = list.sorted { a, b in
                        let ha = (a["height"] as? Int) ?? 0
                        let hb = (b["height"] as? Int) ?? 0
                        if ha != hb { return ha > hb }
                        let ba = (a["videoBitrate"] as? Int) ?? (a["avgBitrate"] as? Int) ?? 0
                        let bb = (b["videoBitrate"] as? Int) ?? (b["avgBitrate"] as? Int) ?? 0
                        return ba > bb
                    }

                    for item in sorted {
                        if let s = item["masterUrl"] as? String, let u = URL(string: s) {
                            videoURL = u
                            if let h = item["height"] as? Int, h > 0 {
                                noteText = "\(h)P"
                            }
                            break
                        }
                        if let backups = item["backupUrls"] as? [String],
                           let s = backups.first, let u = URL(string: s) {
                            videoURL = u
                            break
                        }
                    }
                    if videoURL != nil { break }
                }

                // 直接 originVideoKey 拼 CDN
                if videoURL == nil,
                   let consumer = video["consumer"] as? [String: Any],
                   let origin = consumer["originVideoKey"] as? String {
                    videoURL = URL(string: "https://sns-video-bd.xhscdn.com/\(origin)")
                }
            }
            if videoURL == nil, let consumer = video["consumer"] as? [String: Any],
               let origin = consumer["originVideoKey"] as? String {
                videoURL = URL(string: "https://sns-video-bd.xhscdn.com/\(origin)")
            }
            if noteText.isEmpty, let capa = video["capa"] as? [String: Any],
               let d = capa["duration"] as? Int {
                noteText = "时长 \(d)s"
            }

            if let u = videoURL {
                var cover: URL?
                if let c = video["image"] as? [String: Any], let first = c["firstFrame"] as? String {
                    cover = URL(string: first)
                }
                assets.insert(MediaAsset(kind: .video,
                                         remoteURL: u,
                                         coverURL: cover,
                                         title: title,
                                         platform: platform.displayName,
                                         fileExtension: "mp4",
                                         headers: h,
                                         note: noteText), at: 0)
            }
        }

        guard !assets.isEmpty else { return nil }
        return ParseResult(platform: platform.displayName, title: title, author: author,
                           sourceURL: source, assets: assets)
    }

    // MARK: - 正则兜底

    private func parseViaRegex(html: String, noteID: String, source: URL) -> ParseResult? {
        let title = findTitle(html: html) ?? "小红书笔记-\(noteID.prefix(8))"
        let h = headers()
        var assets: [MediaAsset] = []

        // 视频：masterUrl 优先
        let videoCandidates = html.allMatches(#""masterUrl"\s*:\s*"([^"]+)""#)
            + html.allMatches(#""backupUrls"\s*:\s*\[\s*"([^"]+)""#)
        for raw in URLHunter.dedupe(videoCandidates) {
            let clean = raw.replacingOccurrences(of: "\\u002F", with: "/").htmlDecoded
            guard let u = URL(string: clean) else { continue }
            assets.append(MediaAsset(kind: .video, remoteURL: u, title: title,
                                     platform: platform.displayName, fileExtension: "mp4", headers: h))
            break
        }

        // 图片
        let imageCandidates = html.allMatches(#""urlDefault"\s*:\s*"([^"]+)""#)
        if assets.isEmpty {
            for (idx, raw) in URLHunter.dedupe(imageCandidates).enumerated() {
                let clean = raw.replacingOccurrences(of: "\\u002F", with: "/").htmlDecoded
                guard let u = URL(string: clean) else { continue }
                assets.append(MediaAsset(kind: .image, remoteURL: u, title: "\(title)_\(idx + 1)",
                                         platform: platform.displayName,
                                         fileExtension: ParseHelpers.fileExtension(for: u), headers: h))
            }
        }

        guard !assets.isEmpty else { return nil }
        return ParseResult(platform: platform.displayName, title: title, sourceURL: source, assets: assets)
    }

    // MARK: - 工具

    private func extractNoteID(from s: String) -> String? {
        for p in [
            #"/explore/([0-9a-f]{20,32})"#,
            #"/discovery/item/([0-9a-f]{20,32})"#,
            #"/item/([0-9a-f]{20,32})"#,
            #"[?&]noteId=([0-9a-f]{20,32})"#
        ] {
            if let m = s.firstMatch(p) { return m }
        }
        return nil
    }

    private func findTitle(html: String) -> String? {
        if let t = html.firstMatch(#"<title>([^<]*)</title>"#) {
            let cleaned = t.htmlDecoded
                .replacingOccurrences(of: "- 小红书", with: "")
                .trimmed
            if !cleaned.isEmpty { return cleaned }
        }
        return nil
    }
}
