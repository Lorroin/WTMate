import Foundation
import CryptoKit

/// 分片暂存区。
///
/// 分片文件名原本是随机 UUID，断了就认不出来，只能整段重下。
/// 改成「URL 哈希 + 序号」之后，同一个资源的第 3 片永远叫同一个名字，
/// 重试时能直接跳过已经下完的那些。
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

    /// URL 的 SHA256 前 8 字节，16 个 hex 字符。
    /// 同一条直链每次算出来都一样，不同资源几乎不会撞。
    static func key(for url: URL) -> String {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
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
