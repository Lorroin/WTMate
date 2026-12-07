import Foundation

/// 单个平台的解析器
protocol MediaParser: AnyObject, Sendable {
    var platform: MediaPlatform { get }
    /// 解析一条分享链接
    func parse(_ url: URL) async throws -> ParseResult
}

extension MediaParser {
    func canHandle(_ url: URL) -> Bool {
        MediaPlatform.detect(from: url) == platform
    }

    /// 给结果统一打上平台标记
    func makeResult(title: String, assets: [MediaAsset], source: URL) -> ParseResult {
        var fixed = assets
        for i in fixed.indices {
            if fixed[i].platform.isEmpty { fixed[i].platform = platform.displayName }
            if fixed[i].title.isEmpty { fixed[i].title = title }
        }
        return ParseResult(platform: platform.displayName,
                           title: title,
                           sourceURL: source,
                           assets: fixed)
    }
}

// MARK: - 解析调度

final class ParserRegistry: @unchecked Sendable {

    static let shared = ParserRegistry()

    private var parsers: [MediaParser] = []

    private init() {
        parsers = [
            DouyinParser(),
            KuaishouParser(),
            XiaohongshuParser(),
            BilibiliParser(),
            WeiboParser(),
            PipixParser(),
            XiguaParser()
        ]
    }

    func parser(for url: URL) -> MediaParser? {
        parsers.first { $0.canHandle(url) }
    }

    /// 主入口：从任意分享文案里解析出媒体资源
    func parse(text: String) async throws -> ParseResult {
        let raw = text.trimmed
        guard !raw.isEmpty else { throw ParseError.invalidLink }

        // 1) 抽链接
        guard let url = LinkExtractor.looseExtract(from: raw) else {
            throw ParseError.invalidLink
        }

        // 2) 匹配解析器
        if let p = parser(for: url) {
            do {
                let result = try await p.parse(url)
                if !result.assets.isEmpty { return result }
            } catch {
                // 主解析失败 → 尝试聚合 API 兜底
                if let fallback = try? await GenericParser().parse(url), !fallback.assets.isEmpty {
                    return fallback
                }
                throw error
            }
        }

        // 3) 未匹配平台 → 聚合 API / 通用 HTML 解析
        if let result = try? await GenericParser().parse(url), !result.assets.isEmpty {
            return result
        }

        throw ParseError.unsupported(MediaPlatform.detect(from: url).displayName)
    }
}
