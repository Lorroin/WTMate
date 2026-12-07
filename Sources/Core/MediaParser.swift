import Foundation

/// 单个平台的解析器
protocol MediaParser: AnyObject, Sendable {
    var platform: MediaPlatform { get }
    /// 展示名。规则引擎驱动的解析器没有固定枚举，自己返回名字。
    var displayName: String { get }
    /// 解析一条分享链接
    func parse(_ url: URL) async throws -> ParseResult
}

extension MediaParser {
    var displayName: String { platform.displayName }

    func canHandle(_ url: URL) -> Bool {
        MediaPlatform.detect(from: url) == platform
    }

    /// 给结果统一打上平台标记
    func makeResult(title: String, assets: [MediaAsset], source: URL) -> ParseResult {
        var fixed = assets
        for i in fixed.indices {
            if fixed[i].platform.isEmpty { fixed[i].platform = displayName }
            if fixed[i].title.isEmpty { fixed[i].title = title }
        }
        return ParseResult(platform: displayName,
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

        guard let url = LinkExtractor.looseExtract(from: raw) else {
            throw ParseError.invalidLink
        }

        // 0) 30 分钟内解析过同一链接就直接复用
        let cacheKey = url.absoluteString
        if let hit = ParseCache.shared.cached(for: cacheKey) {
            return hit
        }

        var primaryError: Error?
        let platform = MediaPlatform.detect(from: url)

        // 1) 内置解析器
        if let p = parser(for: url) {
            do {
                let result = try await p.parse(url)
                if !result.assets.isEmpty {
                    ParseCache.shared.store(result, for: cacheKey)
                    return result
                }
            } catch {
                primaryError = error
            }
        }

        // 2) 规则引擎：内置失败时换一条取数路径再试
        if let rule = RulesStore.shared.match(url) {
            do {
                let result = try await RuleBasedParser(rule: rule).parse(url)
                if !result.assets.isEmpty {
                    ParseCache.shared.store(result, for: cacheKey)
                    return result
                }
            } catch {
                if primaryError == nil { primaryError = error }
            }
        }

        // 3) 聚合接口
        if let result = try? await GenericParser().parse(url), !result.assets.isEmpty {
            ParseCache.shared.store(result, for: cacheKey)
            return result
        }

        if let primaryError { throw primaryError }
        throw ParseError.unsupported(platform.displayName)
    }

    /// 给冒烟测试用
    func allParsers() -> [MediaParser] { parsers }
}
