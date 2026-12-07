import Foundation

/// 微信视频号
///
/// 说明：视频号的媒体流用 `decode_key` 做了自研加密，直链拿到的大概率是加密数据。
/// 这里尽力从分享页的 `__INITIAL_STATE__` 里抽出直链和封面，
/// 能抽到就交给下载器，抽不到给出明确提示，让用户走聚合接口。
final class WechatChannelsParser: MediaParser {

    let platform: MediaPlatform = .wechat

    private var headers: [String: String] {
        [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 MicroMessenger/8.0.49(0x18003128) NetType/WIFI Language/zh_CN",
            "Referer": "https://channels.weixin.qq.com/",
            "Accept": "text/html,application/xhtml+xml,application/json;q=0.9,*/*;q=0.8"
        ]
    }

    func parse(_ url: URL) async throws -> ParseResult {
        let client = HTTPClient.shared

        // 1) 展开短链（v 域或 /sph/ 短码）
        var finalURL = url
        let host = url.host?.lowercased() ?? ""
        if host.hasSuffix("weixin.qq.com") == false || url.path.count < 12 {
            finalURL = (try? await client.expand(url, headers: headers)) ?? url
        }

        var pages = [finalURL.absoluteString]
        if finalURL.absoluteString != url.absoluteString {
            pages.append(url.absoluteString)
        }

        var lastPayload: String?
        var lastStatus: Int?

        for page in pages {
            guard let u = URL(string: page) else { continue }
            guard let resp = try? await client.get(u, headers: headers) else { continue }
            lastStatus = resp.statusCode
            lastPayload = resp.text
            let html = resp.text

            let title = extractTitle(html: html) ?? "微信视频号"

            // 2) 结构化：__INITIAL_STATE__ 里的 objectDesc
            if let json = JSONExtractor.parseObject(after: "__INITIAL_STATE__", in: html) {
                if let result = build(from: json, title: title, source: url) {
                    return result
                }
            }

            // 3) 正则：finder.video.qq.com 直链
            var urls: [String] = []
            for pattern in [
                #""url"\s*:\s*"(https?://finder\.video\.qq\.com[^"]+)""#,
                #"(https?://finder\.video\.qq\.com/251/20302/stodownload\?[^"'\s\\]+)"#,
                #""videoUrl"\s*:\s*"([^"]+)""#,
                #""coverUrl"\s*:\s*"([^"]+)""#
            ] {
                urls.append(contentsOf: html.allMatches(pattern))
            }

            var assets: [MediaAsset] = []
            for raw in URLHunter.dedupe(urls) {
                let clean = raw.replacingOccurrences(of: "\\u002F", with: "/")
                    .replacingOccurrences(of: "\\/", with: "/")
                    .htmlDecoded
                guard let mediaURL = URL(string: clean) else { continue }
                let isCover = clean.lowercased().contains("cover")
                assets.append(MediaAsset(kind: .video,
                                         remoteURL: mediaURL,
                                         coverURL: isCover ? mediaURL : nil,
                                         title: title,
                                         platform: displayName,
                                         fileExtension: "mp4",
                                         headers: headers,
                                         note: isCover ? "封面" : "视频号直链（可能经过加密）"))
            }

            if !assets.isEmpty {
                // 只要视频，封面单独作为 coverURL 更好
                let videos = assets.filter { $0.note != "封面" }
                let cover = assets.first { $0.note == "封面" }?.remoteURL
                let final = videos.isEmpty ? assets : videos.map { a -> MediaAsset in
                    var copy = a
                    copy.coverURL = cover
                    return copy
                }
                return ParseResult(platform: displayName, title: title, sourceURL: url, assets: final)
            }
        }

        FailureRecorder.record(platform: displayName,
                               url: url,
                               stage: "wechat-channels",
                               status: lastStatus,
                               message: "未从分享页抽到直链",
                               payload: lastPayload)

        throw ParseError.notFound("微信视频号：分享页里没有可直接下载的地址。视频号流经过加密，建议在设置里填一个支持视频号的聚合接口。")
    }

    // MARK: - 结构化提取

    private func build(from json: [String: Any], title: String, source: URL) -> ParseResult? {
        var roots: [Any] = [json]
        // 常见位置：objectDesc / feedInfo / object
        for key in ["objectDesc", "feedInfo", "object", "feed"] {
            if let v = json[key] { roots.append(v) }
        }

        var videoURL: URL?
        var coverURL: URL?

        for root in roots {
            if videoURL == nil {
                for path in ["media.0.url", "media.*.url", "videoUrl", "url"] {
                    for v in RulePath.values(path, in: root) {
                        if let s = v as? String, s.contains("finder.video.qq.com") || s.contains(".mp4") {
                            videoURL = URL(string: s)
                            break
                        }
                    }
                    if videoURL != nil { break }
                }
            }
            if coverURL == nil {
                for path in ["coverUrl", "cover", "media.0.coverUrl", "media.0.thumbUrl"] {
                    for v in RulePath.values(path, in: root) {
                        if let s = v as? String, s.hasPrefix("http") {
                            coverURL = URL(string: s)
                            break
                        }
                    }
                    if coverURL != nil { break }
                }
            }
            if videoURL != nil && coverURL != nil { break }
        }

        guard let videoURL else { return nil }

        let asset = MediaAsset(kind: .video,
                               remoteURL: videoURL,
                               coverURL: coverURL,
                               title: title,
                               platform: displayName,
                               fileExtension: "mp4",
                               headers: headers,
                               note: "视频号直链（部分内容加密，若播放异常请改用聚合接口）")
        return ParseResult(platform: displayName, title: title, sourceURL: source, assets: [asset])
    }

    private func extractTitle(html: String) -> String? {
        if let t = html.firstMatch(#"<meta[^>]+property=["']og:title["'][^>]+content=["']([^"']{1,120})["']"#) {
            let s = t.htmlDecoded.trimmed
            if !s.isEmpty { return s }
        }
        if let t = html.firstMatch(#""desc"\s*:\s*"([^"]{1,120})""#) {
            let s = t.replacingOccurrences(of: "\\n", with: " ").htmlDecoded.trimmed
            if !s.isEmpty { return s }
        }
        return nil
    }
}
