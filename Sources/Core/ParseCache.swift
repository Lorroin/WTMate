import Foundation

/// 解析结果缓存。
///
/// 同一个链接在 TTL 内只打一次上游：省请求、更快、也少一分被风控的机会。
/// key 用输入里的原始链接 —— 微博/抖音的短链对同一条作品是稳定的。
final class ParseCache {

    static let shared = ParseCache()

    private struct Entry {
        let result: ParseResult
        let at: Date
    }

    private var entries: [String: Entry] = [:]
    private let lock = NSLock()

    /// 30 分钟。作品内容不会变得更快，但直链会过期 ——
    /// 所以缓存命中后仍然会重新走一次下载链路拿新直链。
    private let ttl: TimeInterval = 30 * 60
    private let maxEntries = 60

    func cached(for key: String) -> ParseResult? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[key] else { return nil }
        if Date().timeIntervalSince(entry.at) > ttl {
            entries.removeValue(forKey: key)
            return nil
        }
        var result = entry.result
        result.cached = true
        return result
    }

    func store(_ result: ParseResult, for key: String) {
        lock.lock()
        defer { lock.unlock() }

        if entries.count >= maxEntries {
            // 简单淘汰：清掉最旧的一半
            let sorted = entries.sorted { $0.value.at < $1.value.at }
            for (k, _) in sorted.prefix(maxEntries / 2) {
                entries.removeValue(forKey: k)
            }
        }
        var value = result
        value.cached = false
        entries[key] = Entry(result: value, at: Date())
    }

    func clear() {
        lock.lock()
        entries.removeAll()
        lock.unlock()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count
    }
}
