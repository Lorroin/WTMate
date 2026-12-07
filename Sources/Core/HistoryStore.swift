import Foundation

@MainActor
final class HistoryStore: ObservableObject {

    @Published private(set) var records: [ParseResult] = []

    private let fileURL: URL
    private let maxCount = 200

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = docs.appendingPathComponent("history.json")
        load()
    }

    func add(_ result: ParseResult) {
        // 同一个作品重复解析时只保留最新一条
        records.removeAll { $0.sourceURL == result.sourceURL }
        records.insert(result, at: 0)
        if records.count > maxCount { records = Array(records.prefix(maxCount)) }
        persist()
    }

    func delete(_ result: ParseResult) {
        records.removeAll { $0.id == result.id }
        persist()
    }

    func delete(at offsets: IndexSet) {
        for i in offsets.sorted(by: >) where i < records.count {
            records.remove(at: i)
        }
        persist()
    }

    func clear() {
        records.removeAll()
        persist()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // 解不开就当没有：旧版本写下的结构对不上时不该让 App 起不来
        guard let list = try? decoder.decode([ParseResult].self, from: data) else { return }
        records = list
    }

    /// 写盘放到后台。
    /// 200 条记录、每条可能带 20 张图集，序列化加落盘能到几十毫秒 ——
    /// 放在主线程会在「解析完成」那一下明显卡一下。
    private func persist() {
        let snapshot = records
        let url = fileURL
        Self.persistQueue.async {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            guard let data = try? encoder.encode(snapshot) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    private static let persistQueue = DispatchQueue(label: "com.lcs.wtmate.history.persist",
                                                    qos: .utility)
}
