import Foundation

/// 西瓜视频
final class XiguaParser: MediaParser {

    let platform: MediaPlatform = .xigua

    private let h: [String: String] = [
        "User-Agent": UA.iphone,
        "Referer": "https://www.ixigua.com/",
        "Accept-Language": "zh-CN,zh;q=0.9"
    ]

    func parse(_ url: URL) async throws -> ParseResult {
        let client = HTTPClient.shared

        var finalURL = url
        let s = url.absoluteString
        if s.contains("/video/") == false && s.containsMatch(#"ixigua\.com/\d{10,}"#) == false {
            finalURL = (try? await client.expand(url, headers: h)) ?? url
        }

        let itemID = finalURL.absoluteString.firstMatch(#"/video/(\d{10,})"#)
            ?? finalURL.absoluteString.firstMatch(#"ixigua\.com/(\d{10,})"#)
            ?? s.firstMatch(#"/(\d{19})"#)

        var pages = [finalURL.absoluteString]
        if let itemID, !finalURL.absoluteString.contains("/video/") {
            pages.insert("https://www.ixigua.com/\(itemID)", at: 0)
        }

        for page in pages {
            guard let u = URL(string: page) else { continue }
            guard let resp = try? await client.get(u, headers: h) else { continue }
            let html = resp.text
            let title = extractTitle(html: html) ?? "西瓜视频"

            // 结构化数据
            if let json = JSONExtractor.parseObject(after: "window._SSR_HYDRATED_DATA", in: html)
                ?? JSONExtractor.parseObject(after: "__INITIAL_STATE__", in: html) {
                if let assets = harvestStructured(json: json, title: title), !assets.isEmpty {
                    return ParseResult(platform: platform.displayName, title: title, sourceURL: url, assets: assets)
                }
            }

            // 正则 + base64 兜底
            var assets: [MediaAsset] = []
            let mainURLs = html.allMatches(#""main_url"\s*:\s*"([A-Za-z0-9+/=]{40,})""#)
            for raw in mainURLs {
                if let decoded = ParseHelpers.decodeBase64IfNeeded(raw), let u = URL(string: decoded) {
                    assets.append(MediaAsset(kind: .video, remoteURL: u, title: title,
                                             platform: platform.displayName, fileExtension: "mp4",
                                             headers: h, note: "西瓜视频直链"))
                    break
                }
            }
            if assets.isEmpty {
                for raw in html.allMatches(#""(https?:[^"]+\.mp4[^"]*)""#) {
                    let clean = raw.replacingOccurrences(of: "\\u002F", with: "/")
                        .replacingOccurrences(of: "\\/", with: "/").htmlDecoded
                    if let u = URL(string: clean) {
                        assets.append(MediaAsset(kind: .video, remoteURL: u, title: title,
                                                 platform: platform.displayName, fileExtension: "mp4",
                                                 headers: h))
                        break
                    }
                }
            }
            if !assets.isEmpty {
                return ParseResult(platform: platform.displayName, title: title, sourceURL: url, assets: assets)
            }
        }

        throw ParseError.notFound("西瓜视频解析失败：页面结构已变更")
    }

    private func harvestStructured(json: [String: Any], title: String) -> [MediaAsset]? {
        guard let data = json["data"] as? [String: Any] else { return nil }
        guard let resource = data["videoResource"] as? [String: Any] else { return nil }

        var assets: [MediaAsset] = []

        // normal / dash 里的 video_list
        for key in ["normal", "dash", "transcode"] {
            guard let section = resource[key] as? [String: Any],
                  let list = section["video_list"] as? [String: Any] else { continue }

            let sortedKeys = list.keys.sorted { a, b in
                // video_1 通常最高
                let na = Int(a.split(separator: "_").last.map(String.init) ?? "9") ?? 9
                let nb = Int(b.split(separator: "_").last.map(String.init) ?? "9") ?? 9
                return na < nb
            }

            for k in sortedKeys {
                guard let item = list[k] as? [String: Any] else { continue }
                var raw = item["main_url"] as? String
                if let r = raw, let decoded = ParseHelpers.decodeBase64IfNeeded(r) { raw = decoded }
                guard let s = raw, let u = URL(string: s) else { continue }
                let quality = (item["definition"] as? String) ?? k
                let size = (item["size"] as? Int).map { String(format: "%.1f MB", Double($0) / 1_048_576.0) } ?? ""
                assets.append(MediaAsset(kind: .video, remoteURL: u, title: title,
                                         platform: platform.displayName, fileExtension: "mp4",
                                         headers: h,
                                         note: [quality, size].filter { !$0.isEmpty }.joined(separator: " · ")))
                break
            }
            if !assets.isEmpty { return assets }
        }

        // 兜底递归
        var found: [String] = []
        URLHunter.harvest(data, into: &found)
        for raw in URLHunter.dedupe(found) {
            let decoded = ParseHelpers.decodeBase64IfNeeded(raw) ?? raw
            if let u = URL(string: decoded) {
                assets.append(MediaAsset(kind: .video, remoteURL: u, title: title,
                                         platform: platform.displayName, fileExtension: "mp4", headers: h))
                break
            }
        }
        return assets.isEmpty ? nil : assets
    }

    private func extractTitle(html: String) -> String? {
        if let t = html.firstMatch(#"<title>([^<]*)</title>"#) {
            let cleaned = t.htmlDecoded
                .replacingOccurrences(of: "- 西瓜视频", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty { return cleaned }
        }
        return nil
    }
}
