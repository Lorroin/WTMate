import Foundation
import Combine

// MARK: - 规则模型

/// 一条平台规则。
/// 只描述「怎么找」，不描述「怎么调接口」——流程仍由 RuleBasedParser 统一跑，
/// 这样加新平台只需要改 JSON，不用碰 Swift。
struct PlatformRule: Codable, Identifiable {
    var id: String
    var name: String
    /// 完整域名后缀，例如 douyin.com
    var hosts: [String]
    /// 短链域名，需要先展开
    var shortHosts: [String]
    /// 从链接里抽作品 ID 的正则（第一个捕获组）
    var idPatterns: [String]
    /// "iphone" / 自定义 UA 串
    var userAgent: String?
    var referer: String?
    /// 候选页面，{id} 会被替换
    var pages: [String]
    /// 页面里的 JSON 标记，按顺序尝试
    var markers: [String]
    /// 视频地址的 JSON 路径，* 表示任意键或数组展开
    var videoPaths: [String]
    /// 图片数组的 JSON 路径
    var imagePaths: [String]
    /// 字符串替换规则 [[旧, 新], ...]
    var strip: [[String]]
    var enabled: Bool
    var note: String?
}

struct RuleDocument: Codable {
    var version: Int
    var updatedAt: String
    var rules: [PlatformRule]
}

// MARK: - 规则库

final class RulesStore: ObservableObject {

    static let shared = RulesStore()

    @Published private(set) var rules: [PlatformRule] = []
    @Published private(set) var source: String = "内置"
    @Published private(set) var updatedAt: String = "-"

    private let overrideURL: URL = {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("rules-override.json")
    }()

    private init() {
        reload()
    }

    // MARK: 读取

    private func builtinDocument() -> RuleDocument {
        guard let url = Bundle.main.url(forResource: "parsers", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let doc = try? JSONDecoder().decode(RuleDocument.self, from: data) else {
            return RuleDocument(version: 1, updatedAt: "-", rules: [])
        }
        return doc
    }

    /// 当前生效的完整规则（override 优先，没有则用内置）
    func currentDocument() -> RuleDocument {
        if let data = try? Data(contentsOf: overrideURL),
           let doc = try? JSONDecoder().decode(RuleDocument.self, from: data) {
            return doc
        }
        return builtinDocument()
    }

    var hasOverride: Bool {
        FileManager.default.fileExists(atPath: overrideURL.path)
    }

    func reload() {
        if hasOverride,
           let data = try? Data(contentsOf: overrideURL),
           let doc = try? JSONDecoder().decode(RuleDocument.self, from: data) {
            rules = doc.rules.filter { $0.enabled }
            source = "自定义"
            updatedAt = doc.updatedAt
            return
        }
        let doc = builtinDocument()
        rules = doc.rules.filter { $0.enabled }
        source = "内置"
        updatedAt = doc.updatedAt
    }

    // MARK: 写入

    private func persist(_ doc: RuleDocument) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(doc)
        try data.write(to: overrideURL, options: .atomic)
        reload()
    }

    private func stamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: Date())
    }

    enum ImportMode {
        case merge     // 同名 id 覆盖，其余保留
        case replace   // 整份替换
    }

    /// 导入一份规则。返回导入后生效的条数
    @discardableResult
    func importRules(_ doc: RuleDocument, mode: ImportMode) throws -> Int {
        guard !doc.rules.isEmpty else {
            throw ParseError.notFound("规则文件里没有任何条目")
        }

        var next: RuleDocument
        switch mode {
        case .replace:
            next = doc
        case .merge:
            var base = currentDocument()
            var index = Dictionary(uniqueKeysWithValues: base.rules.enumerated().map { ($1.id, $0) })
            for rule in doc.rules {
                if let i = index[rule.id] {
                    base.rules[i] = rule
                } else {
                    index[rule.id] = base.rules.count
                    base.rules.append(rule)
                }
            }
            base.version = max(base.version, doc.version)
            next = base
        }

        next.updatedAt = stamp()
        try persist(next)
        return next.rules.filter { $0.enabled }.count
    }

    /// 从原始 JSON 文本导入
    @discardableResult
    func importJSON(_ text: String, mode: ImportMode) throws -> Int {
        let trimmed = text.trimmed
        guard !trimmed.isEmpty else { throw ParseError.notFound("内容是空的") }
        guard let data = trimmed.data(using: .utf8) else { throw ParseError.notFound("文本编码异常") }

        // 允许两种写法：完整 {version, rules:[...]} 或者只给一个规则数组 [...]
        if let doc = try? JSONDecoder().decode(RuleDocument.self, from: data) {
            return try importRules(doc, mode: mode)
        }
        if let list = try? JSONDecoder().decode([PlatformRule].self, from: data) {
            return try importRules(RuleDocument(version: 1, updatedAt: stamp(), rules: list), mode: mode)
        }
        if let single = try? JSONDecoder().decode(PlatformRule.self, from: data) {
            return try importRules(RuleDocument(version: 1, updatedAt: stamp(), rules: [single]), mode: mode)
        }

        throw ParseError.notFound("解析不了这段 JSON。需要 {version, rules:[...]}、规则数组，或单条规则对象")
    }

    /// 删除一条规则（写进 override，内置那份不动）
    func removeRule(id: String) throws {
        var doc = currentDocument()
        doc.rules.removeAll { $0.id == id }
        doc.updatedAt = stamp()
        try persist(doc)
    }

    /// 从远端拉一份规则覆盖
    func refresh(from urlString: String) async throws {
        guard let url = URL(string: urlString.trimmed), url.scheme?.hasPrefix("http") == true else {
            throw ParseError.invalidLink
        }
        let resp = try await HTTPClient.shared.get(url, headers: ["Accept": "application/json"])
        _ = try importJSON(resp.text, mode: .replace)
    }

    func restoreBuiltin() {
        try? FileManager.default.removeItem(at: overrideURL)
        reload()
    }

    func match(_ url: URL) -> PlatformRule? {
        guard let host = url.host?.lowercased() else { return nil }
        return rules.first { rule in
            rule.hosts.contains { host == $0 || host.hasSuffix("." + $0) }
        }
    }
}

// MARK: - 路径求值

enum RulePath {

    /// 按点分路径取值，`*` 展开字典所有 value 或数组所有元素
    static func values(_ path: String, in root: Any) -> [Any] {
        var current: [Any] = [root]
        for seg in path.split(separator: ".").map(String.init) {
            var next: [Any] = []
            for node in current {
                if seg == "*" {
                    if let dict = node as? [String: Any] {
                        next.append(contentsOf: dict.values)
                    } else if let arr = node as? [Any] {
                        next.append(contentsOf: arr)
                    }
                } else if let idx = Int(seg) {
                    if let arr = node as? [Any], idx >= 0, idx < arr.count {
                        next.append(arr[idx])
                    }
                } else if let dict = node as? [String: Any], let v = dict[seg] {
                    next.append(v)
                }
            }
            current = next
            if current.isEmpty { break }
        }
        return current
    }

    /// 从路径结果里收集所有 URL。
    /// 注意：这里不复用 URLHunter 的「像不像媒体」过滤 —— 路径是规则作者明确指定的，
    /// 指向什么就是什么，短域名（t.cn、b23.tv）也不该被长度阈值误杀。
    static func urls(_ path: String, in root: Any) -> [String] {
        var out: [String] = []
        for node in values(path, in: root) {
            collect(node, into: &out)
        }
        return URLHunter.dedupe(out)
    }

    private static func collect(_ node: Any, into out: inout [String]) {
        if let s = node as? String {
            if s.hasPrefix("http") { out.append(s) }
            return
        }
        if let arr = node as? [Any] {
            for v in arr { collect(v, into: &out) }
            return
        }
        if let dict = node as? [String: Any] {
            // 常见字段优先，避免把封面也当成正片
            let preferred = ["url_list", "urlList", "masterUrl", "baseUrl", "base_url",
                             "main_url", "srcNoMark", "stream_url", "stream_url_hd", "url", "playUrl"]
            let before = out.count
            for key in preferred {
                if let v = dict[key] { collect(v, into: &out) }
            }
            if out.count == before {
                for (_, v) in dict { collect(v, into: &out) }
            }
        }
    }
}

// MARK: - 规则驱动的解析器

final class RuleBasedParser: MediaParser {

    let platform: MediaPlatform = .unknown
    let displayName: String

    private let rule: PlatformRule

    init(rule: PlatformRule) {
        self.rule = rule
        self.displayName = rule.name
    }

    func canHandle(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        let all = rule.hosts + rule.shortHosts
        return all.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    func parse(_ url: URL) async throws -> ParseResult {
        let client = HTTPClient.shared
        let ua = resolveUA(rule.userAgent)
        var headers: [String: String] = ["User-Agent": ua]
        if let ref = rule.referer { headers["Referer"] = ref }

        // 1) 展开短链
        var finalURL = url
        let host = url.host?.lowercased() ?? ""
        if rule.shortHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
            finalURL = (try? await client.expand(url, headers: headers)) ?? url
        }

        // 2) 抽 ID
        var workID: String?
        for p in rule.idPatterns {
            if let m = finalURL.absoluteString.firstMatch(p) ?? url.absoluteString.firstMatch(p) {
                workID = m
                break
            }
        }

        // 3) 逐个候选页尝试
        var lastPayload: String?
        var lastStatus: Int?
        var lastOutcome: FetchOutcome?
        let detected = MediaPlatform.detect(from: url)

        for template in rule.pages {
            let link = template.replacingOccurrences(of: "{id}", with: workID ?? "")
            guard let pageURL = URL(string: link) else { continue }

            guard let resp = try? await client.get(pageURL, headers: headers) else { continue }
            lastStatus = resp.statusCode
            lastPayload = resp.text

            // 先判性质：内容没了 / 被风控 / 结构变了，三者的处理方式完全不同
            let outcome = ResponseClassifier.classify(status: resp.statusCode,
                                                      contentType: resp.contentType,
                                                      body: resp.data,
                                                      platform: detected)
            if case .ok = outcome {
                // 正常，继续解析
            } else {
                lastOutcome = outcome
                continue
            }

            var candidates: [(String, Any)] = []
            for marker in rule.markers {
                if let obj = JSONExtractor.parseObject(after: marker, in: resp.text) {
                    candidates.append((marker, obj))
                }
            }
            // 页面本身可能就是 JSON
            if let obj = resp.json() {
                candidates.append(("raw", obj))
            }

            for (_, root) in candidates {
                var videoURLs: [String] = []
                for path in rule.videoPaths {
                    videoURLs.append(contentsOf: RulePath.urls(path, in: root))
                }
                var imageURLs: [String] = []
                for path in rule.imagePaths {
                    imageURLs.append(contentsOf: RulePath.urls(path, in: root))
                }

                // 兜底：整份 JSON 递归采集
                if videoURLs.isEmpty {
                    var harvested: [String] = []
                    URLHunter.harvest(root, into: &harvested)
                    videoURLs = URLHunter.dedupe(harvested)
                }

                guard !videoURLs.isEmpty || !imageURLs.isEmpty else { continue }

                let title = extractTitle(from: resp.text) ?? (rule.name + "作品")
                var assets: [MediaAsset] = []

                for (idx, raw) in imageURLs.enumerated() {
                    let cleaned = applyStrip(raw)
                    guard let u = URL(string: cleaned) else { continue }
                    assets.append(MediaAsset(kind: .image,
                                             remoteURL: u,
                                             coverURL: u,
                                             title: "\(title)_\(idx + 1)",
                                             platform: rule.name,
                                             fileExtension: ParseHelpers.fileExtension(for: u),
                                             headers: headers))
                }

                for (idx, raw) in videoURLs.enumerated() {
                    let cleaned = applyStrip(raw)
                    guard let u = URL(string: cleaned) else { continue }
                    // 图片链接混进来时跳过
                    let ext = u.pathExtension.lowercased()
                    if ["jpg", "jpeg", "png", "webp", "heic", "gif"].contains(ext) { continue }
                    assets.insert(MediaAsset(kind: .video,
                                             remoteURL: u,
                                             title: title,
                                             platform: rule.name,
                                             fileExtension: "mp4",
                                             headers: headers,
                                             note: rule.note ?? ""), at: idx)
                }

                if !assets.isEmpty {
                    return ParseResult(platform: rule.name, title: title, sourceURL: url, assets: assets)
                }
            }
        }

        FailureRecorder.record(platform: rule.name,
                               url: url,
                               stage: "rule-engine",
                               status: lastStatus,
                               message: "规则 \(rule.id) 未命中任何地址（\(lastOutcome?.rule ?? "no-match")）",
                               payload: lastPayload)

        // 有明确判定就按判定说，别一律报「未命中」
        if let lastOutcome, let err = ResponseClassifier.toParseError(lastOutcome, platform: detected) {
            throw err
        }

        throw ParseError.upstreamChanged("\(rule.name)：规则 \(rule.id) 未命中任何地址。可在「设置 → 解析规则」里调整路径")
    }

    // MARK: 工具

    private func resolveUA(_ raw: String?) -> String {
        guard let raw else { return UA.iphone }
        switch raw.lowercased() {
        case "iphone": return UA.iphone
        case "android": return UA.android
        case "douyin": return UA.douyinApp
        case "kuaishou": return UA.kuaishouApp
        case "xhs", "xiaohongshu": return UA.xhsApp
        default: return raw
        }
    }

    private func applyStrip(_ s: String) -> String {
        var out = s.replacingOccurrences(of: "\\u002F", with: "/")
            .replacingOccurrences(of: "\\/", with: "/")
            .htmlDecoded
        for pair in rule.strip where pair.count == 2 {
            out = out.replacingOccurrences(of: pair[0], with: pair[1])
        }
        return out
    }

    private func extractTitle(from html: String) -> String? {
        if let t = html.firstMatch(#"<meta[^>]+property=["']og:title["'][^>]+content=["']([^"']{1,120})["']"#) {
            return t.htmlDecoded.trimmed
        }
        if let t = html.firstMatch(#"<title>([^<]{1,120})</title>"#) {
            let s = t.htmlDecoded.trimmed
            return s.isEmpty ? nil : s
        }
        return ParseHelpers.pageTitle(html)
    }
}
