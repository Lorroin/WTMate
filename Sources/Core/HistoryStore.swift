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
        guard let list = try? decoder.decode([ParseResult].self, from: data) else { return }
        records = list
    }

    private func persist() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(records) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
