import Foundation

/// 解析失败时把现场存下来。
///
/// 平台接口改版时，光看"解析失败"四个字没法定位。这里把
/// 链接、阶段、HTTP 状态、拿到的那段 HTML/JSON 前 16KB 一起落盘，
/// 事后能直接对照是哪一层空了。
enum FailureRecorder {

    struct Sample: Codable, Identifiable {
        var id: String { fileName }
        let fileName: String
        let platform: String
        let sourceURL: String
        let stage: String
        let httpStatus: Int?
        let message: String
        let payloadPreview: String
        let createdAt: Date
    }

    private static let maxPayloadBytes = 16 * 1024

    static var directory: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("FailureSamples", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    /// 记录一次失败。payload 传分享页 HTML 或接口返回体，内部会截断。
    static func record(platform: String,
                       url: URL,
                       stage: String,
                       status: Int? = nil,
                       message: String,
                       payload: String? = nil) {
        let now = Date()
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = fmt.string(from: now)
        let safePlatform = platform.replacingOccurrences(of: "/", with: "_")
        let fileName = "\(stamp)-\(safePlatform)-\(UUID().uuidString.prefix(6)).json"

        var preview = ""
        if let payload, !payload.isEmpty {
            if payload.utf8.count <= maxPayloadBytes {
                preview = payload
            } else {
                let cut = String(payload.prefix(maxPayloadBytes / 2))
                preview = cut + "\n…(已截断，原始长度 \(payload.utf8.count) 字节)"
            }
        }

        let sample = Sample(fileName: fileName,
                            platform: platform,
                            sourceURL: url.absoluteString,
                            stage: stage,
                            httpStatus: status,
                            message: message,
                            payloadPreview: preview,
                            createdAt: now)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(sample) else { return }
        try? data.write(to: directory.appendingPathComponent(fileName), options: .atomic)
    }

    static func list() -> [Sample] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        return files
            .filter { $0.pathExtension == "json" }
            .compactMap { url -> Sample? in
                guard let data = try? Data(contentsOf: url) else { return nil }
                return try? decoder.decode(Sample.self, from: data)
            }
            .sorted { $0.createdAt > $1.createdAt }
    }

    static func delete(_ sample: Sample) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(sample.fileName))
    }

    static func clear() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for f in files { try? fm.removeItem(at: f) }
    }

    static var totalBytes: Int {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: directory,
                                                      includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        return files.reduce(0) { sum, f in
            sum + ((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    /// 把所有样本打成一个 json，方便整段复制出去
    static func exportCombined() -> URL? {
        let samples = list()
        guard !samples.isEmpty else { return nil }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(samples) else { return nil }
        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent("WTMate-failure-samples.json")
        try? data.write(to: out, options: .atomic)
        return out
    }
}
