import Foundation

/// 抖音 / 抖音图文
final class DouyinParser: MediaParser {

    let platform: MediaPlatform = .douyin

    private let baseHeaders: [String: String] = [
        "User-Agent": UA.douyinApp,
        "Referer": "https://www.douyin.com/"
    ]

    func parse(_ url: URL) async throws -> ParseResult {
        let client = HTTPClient.shared

        // 0) 预热拿 ttwid cookie，否则网页版会返回验证码页
        await client.warmUp("https://www.douyin.com/")

        // 1) 展开短链
        var finalURL = url
        let raw = url.absoluteString
        let hasID = raw.containsMatch(#"/(?:video|note|slides)/\d{15,25}"#) || raw.containsMatch(#"modal_id=\d{15,25}"#)
        if !hasID {
            finalURL = (try? await client.expand(url, headers: ["User-Agent": UA.douyinApp])) ?? url
        }

        guard let awemeID = extractAwemeID(from: finalURL.absoluteString) else {
            throw ParseError.notFound("没能从链接里识别出抖音作品 ID，请确认是作品分享链接")
        }

        // 2) 分享页 _ROUTER_DATA（当前最稳）
        if let result = try? await parseViaRouter(awemeID: awemeID, original: url), !result.assets.isEmpty {
            return result
        }

        // 3) 老版 iteminfo 接口
        if let result = try? await parseViaItemInfo(awemeID: awemeID, original: url), !result.assets.isEmpty {
            return result
        }

        // 4) 页面正则兜底
        if let result = try? await parseViaHTML(awemeID: awemeID, original: url), !result.assets.isEmpty {
            return result
        }

        throw ParseError.notFound("抖音解析失败：接口已变更或作品被限制访问（\(awemeID)）")
    }

    // MARK: - 路线 A：分享页内嵌 JSON

    private func parseViaRouter(awemeID: String, original: URL) async throws -> ParseResult {
        let candidates = [
            "https://www.iesdouyin.com/share/video/\(awemeID)/",
            "https://www.douyin.com/video/\(awemeID)",
            "https://www.iesdouyin.com/share/note/\(awemeID)/"
        ]

        for link in candidates {
            guard let u = URL(string: link) else { continue }
            guard let resp = try? await HTTPClient.shared.get(u, headers: baseHeaders) else { continue }

            guard let json = JSONExtractor.parseObject(after: "_ROUTER_DATA", in: resp.text)
                    ?? JSONExtractor.parseObject(after: "window.__INIT_PROPS__ =", in: resp.text) else {
                continue
            }

            if let item = findItem(in: json) {
                return try build(item: item, awemeID: awemeID, original: original)
            }
        }
        throw ParseError.notFound("分享页未返回作品数据")
    }

    /// 在 loaderData 里找到第一个带 item_list 的节点
    private func findItem(in json: [String: Any]) -> [String: Any]? {
        if let loader = json["loaderData"] as? [String: Any] {
            for (_, v) in loader {
                if let d = v as? [String: Any] {
                    if let res = d["videoInfoRes"] as? [String: Any],
                       let list = res["item_list"] as? [[String: Any]],
                       let first = list.first {
                        return first
                    }
                    if let list = d["item_list"] as? [[String: Any]], let first = list.first {
                        return first
                    }
                }
            }
            // 有的版本 loaderData 直接就是作品
            for (_, v) in loader {
                if let d = v as? [String: Any], d["video"] != nil || d["images"] != nil {
                    return d
                }
            }
        }
        if let res = json["videoInfoRes"] as? [String: Any],
           let list = res["item_list"] as? [[String: Any]], let first = list.first {
            return first
        }
        return nil
    }

    // MARK: - 路线 B：iteminfo 接口

    private func parseViaItemInfo(awemeID: String, original: URL) async throws -> ParseResult {
        let api = "https://www.iesdouyin.com/web/api/v2/aweme/iteminfo/?item_ids=\(awemeID)&aid=1128"
        let json = try await HTTPClient.shared.getJSON(api, headers: baseHeaders)
        guard let list = json["item_list"] as? [[String: Any]], let item = list.first else {
            throw ParseError.notFound("iteminfo 返回空列表")
        }
        return try build(item: item, awemeID: awemeID, original: original)
    }

    // MARK: - 路线 C：HTML 正则

    private func parseViaHTML(awemeID: String, original: URL) async throws -> ParseResult {
        guard let u = URL(string: "https://www.iesdouyin.com/share/video/\(awemeID)/") else {
            throw ParseError.invalidLink
        }
        let resp = try await HTTPClient.shared.get(u, headers: baseHeaders)
        let html = resp.text

        var urls: [String] = []
        for pattern in [
            #""playAddr"\s*:\s*"([^"]+)""#,
            #""play_addr"\s*:\s*\{[^}]*"url_list"\s*:\s*\["([^"]+)""#,
            #""srcNoMark"\s*:\s*"([^"]+)""#,
            #"<video[^>]+src="([^"]+)""#
        ] {
            urls.append(contentsOf: html.allMatches(pattern))
        }

        var assets: [MediaAsset] = []
        for raw in URLHunter.dedupe(urls) {
            let cleaned = ParseHelpers.stripDouyinWatermark(raw.htmlDecoded)
            guard let mediaURL = URL(string: cleaned) else { continue }
            assets.append(MediaAsset(kind: .video,
                                     remoteURL: mediaURL,
                                     title: ParseHelpers.pageTitle(html) ?? "抖音作品",
                                     platform: platform.displayName,
                                     fileExtension: "mp4",
                                     headers: ["User-Agent": UA.douyinApp, "Referer": "https://www.douyin.com/"]))
        }

        guard !assets.isEmpty else { throw ParseError.notFound("页面里没有可用的视频地址") }
        return ParseResult(platform: platform.displayName,
                           title: ParseHelpers.pageTitle(html) ?? "抖音作品",
                           sourceURL: original,
                           assets: assets)
    }

    // MARK: - 结果构建

    private func build(item: [String: Any], awemeID: String, original: URL) throws -> ParseResult {
        let desc = (item["desc"] as? String)?.htmlDecoded.trimmed
        let title = (desc?.isEmpty == false ? desc! : "抖音作品-\(awemeID.prefix(8))")
        // 作者优先取 item.author（结构稳定），嗅探器只是兜底
        let authorNode = item["author"] as? [String: Any]
        let author = ((authorNode?["nickname"] as? String).nonEmptyTrimmed)
            ?? ((authorNode?["unique_id"] as? String).nonEmptyTrimmed)
            ?? ParseResult.sniffAuthor(from: item)
        var assets: [MediaAsset] = []

        let headers: [String: String] = [
            "User-Agent": UA.douyinApp,
            "Referer": "https://www.douyin.com/"
        ]

        // 图集
        let images = (item["images"] as? [[String: Any]])
            ?? (item["image_infos"] as? [[String: Any]])
            ?? (item["image_infos_v2"] as? [[String: Any]])
            ?? []

        for (idx, img) in images.enumerated() {
            var urlStr: String?
            // 取最后一档（通常分辨率最高）
            if let list = img["url_list"] as? [String], let last = list.last {
                urlStr = last
            } else if let s = JSONExtractor.firstURLString(img) {
                urlStr = s
            }
            guard let s = urlStr, let mediaURL = URL(string: s.htmlDecoded) else { continue }
            // 条目里带配套短视频就是实况照片
            let paired = ParseHelpers.pairedVideoURL(in: img)
            assets.append(MediaAsset(kind: paired != nil ? .livePhoto : .image,
                                     remoteURL: mediaURL,
                                     pairedVideoURL: paired,
                                     coverURL: mediaURL,
                                     title: "\(title)_\(idx + 1)",
                                     platform: platform.displayName,
                                     fileExtension: ParseHelpers.fileExtension(for: mediaURL),
                                     headers: headers,
                                     note: paired != nil ? "第 \(idx + 1) 张 · 实况" : "第 \(idx + 1) 张"))
        }

        // 视频
        if let video = item["video"] as? [String: Any], images.isEmpty {
            guard let raw = bestVideoURL(in: video) else {
                throw ParseError.notFound("视频地址为空")
            }
            let cleaned = ParseHelpers.stripDouyinWatermark(raw.htmlDecoded)
            guard let mediaURL = URL(string: cleaned) else {
                throw ParseError.notFound("视频地址格式错误")
            }

            var cover: URL?
            if let c = JSONExtractor.firstURLString(video["origin_cover"]) ?? JSONExtractor.firstURLString(video["cover"]) {
                cover = URL(string: c.htmlDecoded)
            }

            var noteParts: [String] = []
            if let d = video["duration"] as? Int, d > 0 {
                noteParts.append(String(format: "时长 %.1fs", Double(d) / 1000.0))
            }
            if let ratio = video["ratio"] as? String { noteParts.append("画质 \(ratio)") }
            if let br = highestBitrate(in: video), br > 0 {
                noteParts.append(String(format: "%.1f Mbps", Double(br) / 1_000_000.0))
            }

            assets.append(MediaAsset(kind: .video,
                                     remoteURL: mediaURL,
                                     coverURL: cover,
                                     title: title,
                                     platform: platform.displayName,
                                     fileExtension: "mp4",
                                     headers: headers,
                                     note: noteParts.joined(separator: " · ")))

            // 音频（BGM）
            if let music = item["music"] as? [String: Any] {
                let musicURL = JSONExtractor.firstURLString(music["play_url"]) ?? JSONExtractor.firstURLString(music["play_url_h265"])
                if let m = musicURL, let u = URL(string: m.htmlDecoded) {
                    let name = (music["title"] as? String) ?? "背景音乐"
                    assets.append(MediaAsset(kind: .audio,
                                             remoteURL: u,
                                             title: "\(title)_\(name)",
                                             platform: platform.displayName,
                                             fileExtension: "mp3",
                                             headers: headers,
                                             note: "背景音乐"))
                }
            }
        }

        guard !assets.isEmpty else {
            throw ParseError.notFound("这条作品没有可下载的媒体（可能是纯文字/直播）")
        }

        return ParseResult(platform: platform.displayName,
                           title: title,
                           author: author,
                           sourceURL: original,
                           assets: assets)
    }

    // MARK: - 画质选择

    /// 从 video 节点挑码率最高的一档无水印地址。
    /// bit_rate 数组里每档都带 play_addr（无水印），按 bit_rate 降序取第一；
    /// 没有 bit_rate 时依次回退 play_addr_h264 / play_addr / play_addr_265。
    private func bestVideoURL(in video: [String: Any]) -> String? {
        if let rates = video["bit_rate"] as? [[String: Any]], !rates.isEmpty {
            let sorted = rates.sorted { a, b in
                let ba = (a["bit_rate"] as? Int) ?? 0
                let bb = (b["bit_rate"] as? Int) ?? 0
                return ba > bb
            }
            for rate in sorted {
                if let s = JSONExtractor.firstURLString(rate["play_addr"]), s.hasPrefix("http") {
                    return s
                }
            }
        }

        for key in ["play_addr_h264", "play_addr", "play_addr_265"] {
            if let s = JSONExtractor.firstURLString(video[key]), s.hasPrefix("http") {
                return s
            }
        }

        return nil
    }

    private func highestBitrate(in video: [String: Any]) -> Int? {
        guard let rates = video["bit_rate"] as? [[String: Any]], !rates.isEmpty else { return nil }
        return rates.compactMap { $0["bit_rate"] as? Int }.max()
    }

    // MARK: - ID 提取

    private func extractAwemeID(from s: String) -> String? {
        let patterns = [
            #"/share/video/(\d{15,25})"#,
            #"/share/note/(\d{15,25})"#,
            #"/share/slides/(\d{15,25})"#,
            #"/video/(\d{15,25})"#,
            #"/note/(\d{15,25})"#,
            #"[?&]modal_id=(\d{15,25})"#,
            #"[?&]aweme_id=(\d{15,25})"#,
            #"[?&]item_id=(\d{15,25})"#
        ]
        for p in patterns {
            if let m = s.firstMatch(p) { return m }
        }
        return s.firstMatch(#"(\d{19})"#)
    }
}
