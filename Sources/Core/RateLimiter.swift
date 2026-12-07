import Foundation

/// 按域名的令牌桶。
///
/// 只给「解析用的 HTTP 请求」限速，**不碰媒体下载** ——
/// 下载走 ProgressDownloader 的并发分片，限速会把速度拖死。
///
/// 默认：突发 3 个，之后每 2 秒补 1 个。单条解析通常只要 1–3 个请求，
/// 感觉不到；连续粘一堆链接时才会开始排队，这正是要的。
actor RateLimiter {

    static let shared = RateLimiter()

    private struct Bucket {
        var tokens: Double
        var last: Date
    }

    private var buckets: [String: Bucket] = [:]

    private let capacity: Double = 3
    private let refillPerSecond: Double = 0.5
    /// 单次等待上限，避免极端情况下卡死
    private let maxWait: TimeInterval = 12

    func acquire(host: String) async {
        let key = host.lowercased()
        let deadline = Date().addingTimeInterval(maxWait)

        while Date() < deadline {
            let now = Date()
            var bucket = buckets[key] ?? Bucket(tokens: capacity, last: now)

            let elapsed = max(0, now.timeIntervalSince(bucket.last))
            bucket.tokens = min(capacity, bucket.tokens + elapsed * refillPerSecond)
            bucket.last = now

            if bucket.tokens >= 1 {
                bucket.tokens -= 1
                buckets[key] = bucket
                return
            }

            buckets[key] = bucket
            let wait = (1 - bucket.tokens) / refillPerSecond
            let ns = UInt64(min(wait, maxWait) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: ns)
        }
        // 超时后放行：宁可慢，也不要把请求永远卡住
    }

    func reset() {
        buckets.removeAll()
    }
}
