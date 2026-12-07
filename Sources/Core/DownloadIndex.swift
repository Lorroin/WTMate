import Foundation

/// 一条下载记录。
///
/// key 用 `host + path` 而不是完整 URL —— 抖音/B 站的直链带 `expire`、`deadline`
/// 这类时效参数，每次解析都不同，拿整条 URL 做 key 永远命不中。
/// path 里的 `video_id` / 文件路径是稳定的，够用了。
struct DownloadedEntry: Codable, Identifiable, Hashable {
    var id: String { key }
    let key: String
    let platform: String
    let title: String
    let fileName: String
    let sizeBytes: Int64
    let downloadedAt: Date
}

@MainActor
final class DownloadIndex: ObservableObject {

    static let shared = DownloadIndex()

    @Published private(set) var entries: [DownloadedEntry] = []

    private let fileURL: URL
    private let maxEntries = 500

    private init() {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = base.appendingPathComponent("download-index.json")
        load()
    }

    // MARK: key

    /// 去掉 query 和 fragment，只留 host + path
    nonisolated static func key(for url: URL) -> String {
        let host = url.host?.lowercased() ?? ""
        return host + url.path
    }

    // MARK: 查询

    func match(_ url: URL) -> DownloadedEntry? {
        let k = Self.key(for: url)
        return entries.first { $0.key == k }
    }

    var count: Int { entries.count }

    var totalBytes: Int64 {
        entries.reduce(0) { $0 + $1.sizeBytes }
    }

    // MARK: 写入

    /// 保存成功后调用。fileURL 用于取大小和文件名。
    func record(asset: MediaAsset, fileURL local: URL) {
        let k = Self.key(for: asset.remoteURL)
        let size = (try? FileManager.default.attributesOfItem(atPath: local.path)[.size] as? NSNumber)?.int64Value ?? 0

        let entry = DownloadedEntry(key: k,
                                    platform: asset.platform,
                                    title: asset.title,
                                    fileName: local.lastPathComponent,
                                    sizeBytes: size,
                                    downloadedAt: Date())

        entries.removeAll { $0.key == k }
        entries.insert(entry, at: 0)

        if entries.count > maxEntries {
            entries = Array(entries.prefix(maxEntries))
        }
        persist()
    }

    func remove(_ entry: DownloadedEntry) {
        entries.removeAll { $0.key == entry.key }
        persist()
    }

    func clear() {
        entries.removeAll()
        persist()
    }

    // MARK: 落盘

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let list = try? decoder.decode([DownloadedEntry].self, from: data) else { return }
        entries = list
    }

    private func persist() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(entries) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
