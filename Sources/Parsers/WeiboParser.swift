import Foundation

/// 微博视频
final class WeiboParser: MediaParser {

    let platform: MediaPlatform = .weibo

    private let h: [String: String] = [
        "User-Agent": UA.iphone,
        "Referer": "https://weibo.com/",
        "Cookie": "SUB=_2A25; SUBP=0033WrSXqPxfM725Ws9jqgMF55529P9D9W5"
    ]

    func parse(_ url: URL) async throws -> ParseResult {
        let client = HTTPClient.shared

        var finalURL = url
        if url.host?.hasSuffix("t.cn") == true || url.host?.hasSuffix("weibo.cn") == true {
            finalURL = (try? await client.expand(url, headers: h)) ?? url
        }
        let s = finalURL.absoluteString

        let fid = s.firstMatch(#"[?&]fid=(\d+:\d+)"#)
            ?? s.firstMatch(#"/tv/show/([0-9:]+)"#)
        let mid = s.firstMatch(#"/status/([A-Za-z0-9]{9,})"#)
            ?? s.firstMatch(#"/detail/([A-Za-z0-9]{9,})"#)

        var pages: [String] = []
        if let fid {
            pages.append("https://weibo.com/tv/show/\(fid)")
            pages.append("https://video.weibo.com/show?fid=\(fid)")
        }
        if let mid {
            pages.append("https://m.weibo.cn/status/\(mid)")
            pages.append("https://weibo.com/\(mid)")
        }
        pages.append(s)

        for page in pages {
            guard let u = URL(string: page) else { continue }
            guard let resp = try? await client.get(u, headers: h) else { continue }
            let html = resp.text

            var urls = html.allMatches(#""stream_url_hd"\s*:\s*"([^"]+)""#)
            if urls.isEmpty { urls = html.allMatches(#""stream_url"\s*:\s*"([^"]+)""#) }
            if urls.isEmpty { urls = html.allMatches(#""play_url"\s*:\s*"([^"]+)""#) }
            if urls.isEmpty { urls = html.allMatches(#""url"\s*:\s*"(https?:\\?/\\?/[^"]+\.mp4[^"]*)""#) }

            var assets: [MediaAsset] = []
            for raw in URLHunter.dedupe(urls) {
                let clean = raw.replacingOccurrences(of: "\\u002F", with: "/")
                    .replacingOccurrences(of: "\\/", with: "/")
                    .htmlDecoded
                guard let mediaURL = URL(string: clean), clean.contains("http") else { continue }
                assets.append(MediaAsset(kind: .video,
                                         remoteURL: mediaURL,
                                         title: extractTitle(html: html) ?? "微博视频",
                                         platform: platform.displayName,
                                         fileExtension: "mp4",
                                         headers: h,
                                         note: raw == urls.first ? "高清" : ""))
                if page.contains("weibo.com/tv/show") || page.contains("video.weibo.com") {
                    break // tv 页第一档就是最高清
                }
            }
            if !assets.isEmpty {
                return ParseResult(platform: platform.displayName,
                                   title: extractTitle(html: html) ?? "微博视频",
                                   sourceURL: url,
                                   assets: assets)
            }
        }

        // AJAX 兜底
        if let mid,
           let json = try? await client.getJSON("https://weibo.com/ajax/statuses/show?id=\(mid)", headers: h),
           let pageInfo = json["page_info"] as? [String: Any] {
            var assets: [MediaAsset] = []
            for key in ["stream_url_hd", "stream_url"] {
                if let info = pageInfo["media_info"] as? [String: Any],
                   let s = info[key] as? String, let u = URL(string: s) {
                    assets.append(MediaAsset(kind: .video, remoteURL: u,
                                             title: (json["text_raw"] as? String) ?? "微博视频",
                                             platform: platform.displayName,
                                             fileExtension: "mp4", headers: h))
                }
            }
            if !assets.isEmpty {
                return ParseResult(platform: platform.displayName,
                                   title: (json["text_raw"] as? String) ?? "微博视频",
                                   sourceURL: url,
                                   assets: assets)
            }
        }

        throw ParseError.notFound("微博视频解析失败：可能需要登录态或该微博没有视频")
    }

    private func extractTitle(html: String) -> String? {
        if let t = html.firstMatch(#"<meta[^>]+name=["']description["'][^>]+content=["']([^"']{1,120})["']"#) {
            let s = t.htmlDecoded.trimmed
            if !s.isEmpty { return s }
        }
        return ParseHelpers.pageTitle(html)
    }
}
