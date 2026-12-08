import Foundation
import CryptoKit

/// 分片暂存区。
///
/// 分片文件名原本是随机 UUID，断了就认不出来，只能整段重下。
/// 改成「资源指纹 + 序号」之后，同一个作品的第 3 片永远叫同一个名字，
/// 重试时能直接跳过已经下完的那些。
///
/// 「资源指纹」必须对**同一条直链的不同刷新版本**保持一致 —— 详见 `key(for:size:)`。
enum ChunkStore {

    /// 分片放 Caches 下：系统空间紧张时允许回收，本来也只是临时数据
    static var directory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("wtmate-chunks", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    /// 生成分片 key。
    ///
    /// 不能用完整 URL 做哈希 —— 抖音和 B 站的直链每次解析都带新的
    /// `expire` / `deadline` / `sig`，整条 URL 一次一个样，key 永远对不上，
    /// 断点续传等于没写。
    ///
    /// 这里改成「host + path + 稳定的 query + 文件大小」：
    ///   · 时效与签名参数全部剔除（每解析一次就变）
    ///   · 保留 video_id / bvid 这类真正标识资源的参数
    ///   · 加上 Content-Length，防止不同资源撞同一个 path
    static func key(for url: URL, size: Int64) -> String {
        var canonical = "\(url.host?.lowercased() ?? "")|\(url.path)|\(size)"

        // 这些参数每解析一次就变，是签了名的时效凭据，不能进 key
        let volatile: Set<String> = [
            "expire", "deadline", "e", "sig", "sign", "signature", "token",
            "upsig", "uparams", "trid", "gen", "os", "oi", "platform", "mid",
            "ak", "ts", "wts", "hdnts", "auth_key", "x-expires", "x-signature",
            "n", "sk", "cd", "ch", "d", "s", "x-amz-signature", "x-amz-date",
            "x-amz-credential", "x-amz-expires", "policy", "key-pair-id"
        ]

        if let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems {
            let stable = items
                .filter { !volatile.contains($0.name.lowercased()) }
                .compactMap { item -> String? in
                    guard let v = item.value, !v.isEmpty else { return nil }
                    return "\(item.name)=\(v)"
                }
                .sorted()
            if !stable.isEmpty {
                canonical += "|" + stable.joined(separator: "&")
            }
        }

        let digest = SHA256.hash(data: Data(canonical.utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static func file(key: String, index: Int) -> URL {
        directory.appendingPathComponent("\(key)-\(index).part")
    }

    /// 分片存在且大小正好是这一片应有的字节数
    static func isValid(_ url: URL, expected: Int64) -> Bool {
        guard expected > 0 else { return false }
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value else { return false }
        return size == expected
    }

    static func removeAll(key: String) {
        let dir = directory
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for f in files where f.lastPathComponent.hasPrefix(key + "-") {
            try? FileManager.default.removeItem(at: f)
        }
    }

    /// App 启动时清一次：超过 72 小时的分片基本不会再来续了，白占空间。
    /// 留三天而不是一天 —— 周末下到一半断掉，周一回来还想接着下是常事。
    static func purgeExpired(hours: Double = 72) {
        let dir = directory
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return }

        let deadline = Date().addingTimeInterval(-hours * 3600)
        var removed = 0
        for f in files {
            guard let date = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { continue }
            if date < deadline {
                try? FileManager.default.removeItem(at: f)
                removed += 1
            }
        }
        if removed > 0 { print("[ChunkStore] 清理过期分片 \(removed) 个") }
    }

    /// 当前占用的字节数（设置页展示用）
    static var totalBytes: Int64 {
        let dir = directory
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else { return 0 }
        return files.reduce(0) { sum, f in
            sum + Int64((try? f.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
    }

    static func clearAll() {
        let dir = directory
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for f in files { try? FileManager.default.removeItem(at: f) }
    }
}
