import Foundation

/// 哔哩哔哩（普通视频 / 分 P / 短链）
final class BilibiliParser: MediaParser {

    let platform: MediaPlatform = .bilibili

    private let apiHeaders: [String: String] = [
        "User-Agent": UA.iphone,
        "Referer": "https://www.bilibili.com/",
        "Origin": "https://www.bilibili.com"
    ]

    func parse(_ url: URL) async throws -> ParseResult {
        let client = HTTPClient.shared

        // 1) 展开短链
        var finalURL = url
        let s = url.absoluteString
        let hasID = s.containsMatch(#"[Bb][Vv][0-9A-Za-z]{10}"#)
            || s.containsMatch(#"/video/av\d+"#)
            || s.containsMatch(#"/bangumi/play/(ep|ss)\d+"#)
        if !hasID {
            finalURL = (try? await client.expand(url, headers: apiHeaders)) ?? url
        }

        let final = finalURL.absoluteString
        guard let bvid = final.firstMatch(#"([Bb][Vv][0-9A-Za-z]{10})"#) else {
            if final.contains("/bangumi/play/") {
                throw ParseError.notFound("番剧 / 影视链接需要登录态，建议改用普通投稿视频链接")
            }
            throw ParseError.notFound("没能识别 BV 号")
        }

        // 2) 取 view 信息
        let view = try await client.getJSON("https://api.bilibili.com/x/web-interface/view?bvid=\(bvid)",
                                            headers: apiHeaders)
        guard let code = view["code"] as? Int, code == 0, let data = view["data"] as? [String: Any] else {
            let msg = (view["message"] as? String) ?? "接口返回异常"
            throw ParseError.notFound("B 站接口错误：\(msg)")
        }

        let title = (data["title"] as? String) ?? "B站视频-\(bvid)"
        let pages = (data["pages"] as? [[String: Any]]) ?? []
        let pageIndex = max(0, (Int(final.firstMatch(#"[?&]p=(\d+)"#) ?? "1") ?? 1) - 1)
        let targetIndex = min(max(0, pageIndex), max(0, pages.count - 1))

        var asset: MediaAsset?
        var lastError: Error?

        if pages.count > 1 {
            // 多分P：只拉用户指定的那一 P
            let page = pages[targetIndex]
            if let cid = page["cid"] as? Int {
                let part = (page["part"] as? String) ?? "P\(targetIndex + 1)"
                do {
                    asset = try await buildAsset(bvid: bvid,
                                                 cid: cid,
                                                 title: "\(title) \(part)",
                                                 source: url)
                } catch {
                    lastError = error
                }
            }
        } else if let cid = (pages.first?["cid"] as? Int) ?? (data["cid"] as? Int) {
            do {
                asset = try await buildAsset(bvid: bvid, cid: cid, title: title, source: url)
            } catch {
                lastError = error
            }
        } else {
            throw ParseError.notFound("没有拿到 cid")
        }

        guard let asset else {
            throw lastError ?? ParseError.notFound("没有取到可播放的视频流")
        }

        let author = ((data["owner"] as? [String: Any])?["name"] as? String)
            .flatMap { \.trimmed.isEmpty ? nil : \.trimmed }
            ?? ParseResult.sniffAuthor(from: data)
        return ParseResult(platform: platform.displayName, title: title, author: author,
                           sourceURL: url, assets: [asset])
    }

    // MARK: - 取流（DASH 优先，画质最高）

    private func buildAsset(bvid: String, cid: Int, title: String, source: URL) async throws -> MediaAsset {
        let headers = apiHeaders

        // ★ 顺序很重要：先 DASH（能拿到账号权限内的最高画质），再 html5（720P 兜底）
        var dashError: Error?
        do {
            return try await buildDashAsset(bvid: bvid, cid: cid, title: title, headers: headers)
        } catch {
            dashError = error
        }

        do {
            return try await buildHtml5Asset(bvid: bvid, cid: cid, title: title, headers: headers)
        } catch {
            let hint = dashError?.localizedDescription ?? "未知原因"
            throw ParseError.notFound("没有取到可播放的视频流（DASH: \(hint)）——可能是充电专属 / 大会员内容 / 地区限制")
        }
    }

    // MARK: DASH（最高画质，音视频分离，下载后无损合并）

    private func buildDashAsset(bvid: String,
                                cid: Int,
                                title: String,
                                headers: [String: String]) async throws -> MediaAsset {
        // fnval=4048 覆盖 dash + HDR + 4K + 8K + 杜比 + AV1
        // qn=127 是"请求最高"，服务端会按当前账号权限降级，返回的 dash.video 里含全部可用档
        let api = "https://api.bilibili.com/x/player/playurl?bvid=\(bvid)&cid=\(cid)&qn=127&fnval=4048&fnver=0&fourk=1"
        let json = try await HTTPClient.shared.getJSON(api, headers: headers)

        if let code = json["code"] as? Int, code != 0 {
            let msg = (json["message"] as? String) ?? "code \(code)"
            throw ParseError.notFound(msg)
        }

        guard let data = json["data"] as? [String: Any],
              let dash = data["dash"] as? [String: Any] else {
            throw ParseError.notFound("未返回 DASH 数据")
        }

        let videos = (dash["video"] as? [[String: Any]]) ?? []
        guard !videos.isEmpty else { throw ParseError.notFound("DASH 视频列表为空") }

        // 排序：画质 id 降序 → 同画质优先 AVC（iPhone 全机型都能解）→ 码率降序
        let sortedVideo = videos.sorted { a, b in
            let qa = (a["id"] as? Int) ?? 0
            let qb = (b["id"] as? Int) ?? 0
            if qa != qb { return qa > qb }

            let ca = (a["codecid"] as? Int) ?? 7
            let cb = (b["codecid"] as? Int) ?? 7
            if ca != cb {
                if ca == 7 { return true }
                if cb == 7 { return false }
                return ca < cb
            }

            return ((a["bandwidth"] as? Int) ?? 0) > ((b["bandwidth"] as? Int) ?? 0)
        }

        guard let best = sortedVideo.first,
              let videoURLString = (best["baseUrl"] as? String) ?? (best["base_url"] as? String),
              let videoURL = URL(string: videoURLString) else {
            throw ParseError.notFound("DASH 视频地址为空")
        }

        // 音轨：优先 AAC（兼容性最好），同类型里取码率最高
        let audios = (dash["audio"] as? [[String: Any]]) ?? []
        let sortedAudio = audios.sorted { a, b in
            let ida = (a["id"] as? Int) ?? 0
            let idb = (b["id"] as? Int) ?? 0
            let aacA = ida < 30250 ? 0 : 1      // 30216/30232/30280 是 AAC
            let aacB = idb < 30250 ? 0 : 1
            if aacA != aacB { return aacA < aacB }
            return ((a["bandwidth"] as? Int) ?? 0) > ((b["bandwidth"] as? Int) ?? 0)
        }

        var audioURL: URL?
        if let a = sortedAudio.first,
           let s = (a["baseUrl"] as? String) ?? (a["base_url"] as? String) {
            audioURL = URL(string: s)
        }

        let qualityName = qualityLabel(id: (best["id"] as? Int) ?? 0)
        let bandwidth = (best["bandwidth"] as? Int) ?? 0
        let codec = codecLabel(codecid: (best["codecid"] as? Int) ?? 7)

        var notes = ["\(qualityName) · \(codec)"]
        if bandwidth > 0 {
            notes.append(String(format: "%.1f Mbps", Double(bandwidth) / 1_000_000.0))
        }
        notes.append(audioURL == nil ? "无音轨" : "无损合并音轨")

        return MediaAsset(kind: .video,
                          remoteURL: videoURL,
                          audioURL: audioURL,
                          title: title,
                          platform: platform.displayName,
                          fileExtension: "mp4",
                          headers: headers,
                          note: notes.joined(separator: " · "))
    }

    // MARK: html5 兜底（720P，服务端已合并音轨）

    private func buildHtml5Asset(bvid: String,
                                 cid: Int,
                                 title: String,
                                 headers: [String: String]) async throws -> MediaAsset {
        let api = "https://api.bilibili.com/x/player/playurl?bvid=\(bvid)&cid=\(cid)&qn=64&platform=html5&high_quality=1"
        let json = try await HTTPClient.shared.getJSON(api, headers: headers)

        guard let data = json["data"] as? [String: Any],
              let durl = data["durl"] as? [[String: Any]],
              let first = durl.first,
              let urlString = first["url"] as? String,
              let url = URL(string: urlString) else {
            throw ParseError.notFound("html5 接口未返回 durl")
        }

        let size = (first["size"] as? Int).map { String(format: "%.1f MB", Double($0) / 1_048_576.0) } ?? ""

        return MediaAsset(kind: .video,
                          remoteURL: url,
                          title: title,
                          platform: platform.displayName,
                          fileExtension: "mp4",
                          headers: headers,
                          note: ["720P 兜底", size].filter { !$0.isEmpty }.joined(separator: " · "))
    }

    // MARK: 工具

    private func qualityLabel(id: Int) -> String {
        switch id {
        case 127: return "8K"
        case 126: return "杜比视界"
        case 125: return "HDR"
        case 120: return "4K"
        case 116: return "1080P60"
        case 112: return "1080P+"
        case 80: return "1080P"
        case 74: return "720P60"
        case 64: return "720P"
        case 32: return "480P"
        case 16: return "360P"
        default: return "画质 \(id)"
        }
    }

    private func codecLabel(codecid: Int) -> String {
        switch codecid {
        case 7: return "AVC"
        case 12: return "HEVC"
        case 13: return "AV1"
        default: return "codec \(codecid)"
        }
    }
}
