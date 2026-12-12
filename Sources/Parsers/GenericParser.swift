import Foundation

/// 通用兜底：走用户自建的聚合解析接口
/// 适配绝大多数「去水印 API」返回格式：
///   {"code":200,"data":{"url":"...","title":"...","cover":"...","images":["..."]}}
///   {"url":"..."}
///   {"data":"https://...mp4"}
final class GenericParser: MediaParser {

    let platform: MediaPlatform = .unknown

    static let endpointDefaultsKey = "parse_api_endpoint"

    static var endpoint: String? {
        let v = UserDefaults.standard.string(forKey: endpointDefaultsKey)?.trimmed
        return (v?.isEmpty == false) ? v : nil
    }

    func parse(_ url: URL) async throws -> ParseResult {
        guard let template = Self.endpoint else {
            throw ParseError.unsupported(MediaPlatform.detect(from: url).displayName)
        }

        let encoded = url.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? url.absoluteString
        var target: String
        if template.contains("{url}") {
            target = template.replacingOccurrences(of: "{url}", with: encoded)
        } else if template.contains("?") {
            target = template + "&url=" + encoded
        } else {
            target = template + "?url=" + encoded
        }

        guard let apiURL = URL(string: target) else { throw ParseError.invalidLink }

        let resp = try await HTTPClient.shared.get(apiURL, headers: [
            "User-Agent": UA.iphone,
            "Accept": "application/json, text/plain, */*"
        ])

        // 纯文本直链
        let text = resp.text.trimmed
        if text.hasPrefix("http"), !text.contains(" ") {
            if let u = URL(string: text) {
                return ParseResult(platform: MediaPlatform.detect(from: url).displayName,
                                   title: "解析结果",
                                   sourceURL: url,
                                   assets: [MediaAsset(kind: kindFor(u), remoteURL: u,
                                                       title: "解析结果",
                                                       platform: MediaPlatform.detect(from: url).displayName,
                                                       fileExtension: ParseHelpers.fileExtension(for: u),
                                                       headers: ["User-Agent": UA.iphone])])
            }
        }

        guard let json = resp.json() else {
            throw ParseError.notFound("聚合接口返回的不是 JSON")
        }

        let title = (JSONExtractor.firstValue(whereKeyContains: "title", in: json) as? String)
            ?? (JSONExtractor.firstValue(whereKeyContains: "desc", in: json) as? String)
            ?? "解析结果"
        let platformName = MediaPlatform.detect(from: url).displayName

        var assets: [MediaAsset] = []

        // 1) 直接字符串数组（多图）
        if let dict = json as? [String: Any] {
            for key in ["images", "imgs", "pics", "image_list", "imageList"] {
                if let list = dict[key] as? [String], !list.isEmpty {
                    for (idx, s) in list.enumerated() {
                        guard let u = URL(string: s) else { continue }
                        assets.append(MediaAsset(kind: .image, remoteURL: u,
                                                 title: "\(title)_\(idx + 1)",
                                                 platform: platformName,
                                                 fileExtension: ParseHelpers.fileExtension(for: u),
                                                 headers: ["User-Agent": UA.iphone]))
                    }
                    break
                }
                if let list = JSONExtractor.dig(dict, ["data", key]) as? [String], !list.isEmpty {
                    for (idx, s) in list.enumerated() {
                        guard let u = URL(string: s) else { continue }
                        assets.append(MediaAsset(kind: .image, remoteURL: u,
                                                 title: "\(title)_\(idx + 1)",
                                                 platform: platformName,
                                                 fileExtension: ParseHelpers.fileExtension(for: u),
                                                 headers: ["User-Agent": UA.iphone]))
                    }
                    break
                }
            }
        }

        // 2) 递归采集媒体直链
        var found: [String] = []
        URLHunter.harvest(json, into: &found)
        let deduped = URLHunter.dedupe(found)

        for raw in deduped {
            guard let u = URL(string: raw) else { continue }
            if assets.contains(where: { $0.remoteURL == u }) { continue }
            let kind = kindFor(u)
            if kind == .image && !assets.isEmpty && assets.allSatisfy({ $0.kind == .image }) {
                assets.append(MediaAsset(kind: .image, remoteURL: u,
                                         title: "\(title)_\(assets.count + 1)",
                                         platform: platformName,
                                         fileExtension: ParseHelpers.fileExtension(for: u),
                                         headers: ["User-Agent": UA.iphone]))
                continue
            }
            if kind == .video {
                assets.insert(MediaAsset(kind: .video, remoteURL: u, title: title,
                                         platform: platformName,
                                         fileExtension: "mp4",
                                         headers: ["User-Agent": UA.iphone],
                                         note: "聚合接口"), at: 0)
                break
            }
        }

        guard !assets.isEmpty else {
            throw ParseError.notFound("聚合接口没有返回可下载地址")
        }

        return ParseResult(platform: platformName, title: title, sourceURL: url, assets: assets)
    }

    private func kindFor(_ url: URL) -> MediaKind {
        let ext = url.pathExtension.lowercased()
        if ["jpg", "jpeg", "png", "webp", "heic", "gif"].contains(ext) { return .image }
        if ["mp3", "m4a", "aac", "wav"].contains(ext) { return .audio }
        return .video
    }
}
