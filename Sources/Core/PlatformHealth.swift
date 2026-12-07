import Foundation

enum HealthStatus: String, Codable {
    case ok
    case warning
    case critical

    var label: String {
        switch self {
        case .ok: return "正常"
        case .warning: return "不稳定"
        case .critical: return "可能已改版"
        }
    }
}

/// 某个平台的累计表现。
///
/// 只统计「解析结果」，不碰下载。
/// 关键区分还是那四类 —— 内容不存在（business）不该算平台坏了，
/// 只有 `changed`（结构对不上）才是真的需要报警的信号。
struct PlatformStat: Codable, Identifiable {
    var id: String { platform }
    let platform: String
    var success: Int = 0
    var business: Int = 0
    var risk: Int = 0
    var changed: Int = 0
    var network: Int = 0
    /// 连续几次「结构对不上」。成功一次就清零。
    var consecutiveChanged: Int = 0
    /// 连续几次风控
    var consecutiveRisk: Int = 0
    var lastUpdated: Date = Date()

    var total: Int { success + business + risk + changed + network }

    /// 只把「平台侧」的失败计入分母：内容不存在不是平台的锅
    var platformAttempts: Int { success + risk + changed + network }

    var successRate: Double {
        let d = platformAttempts
        guard d > 0 else { return 1 }
        return Double(success) / Double(d)
    }

    /// 判定顺序很重要：
    ///   连续改版   → critical（结构对不上，只能去改规则）
    ///   连续风控   → warning（等一会儿就好，不是坏了）
    ///   成功率偏低 → warning（可能是规则粗糙，也可能是网络）
    /// 之前把「成功率低」排在风控前面，结果连续被限流也会亮红灯，
    /// 这是错的 —— 限流会自己好，改版不会。
    var status: HealthStatus {
        if consecutiveChanged >= 3 { return .critical }
        if changed >= 3 && successRate < 0.3 { return .critical }
        if consecutiveRisk >= 5 { return .warning }
        if platformAttempts >= 5 && successRate < 0.7 { return .warning }
        return .ok
    }

    var advice: String? {
        switch status {
        case .ok:
            return nil
        case .warning:
            if consecutiveRisk >= 5 {
                return "最近连续被风控，先停一会儿再试"
            }
            return "成功率偏低（\(Int(successRate * 100))%），可以试试聚合接口兜底"
        case .critical:
            if consecutiveChanged >= 3 {
                return "连续 3 次返回结构对不上，接口多半改版了 —— 去「解析规则」更新路径"
            }
            return "改版次数偏多且成功率跌破 30%，建议检查规则或改用聚合接口"
        }
    }
}

@MainActor
final class PlatformHealthStore: ObservableObject {

    static let shared = PlatformHealthStore()

    @Published private(set) var stats: [String: PlatformStat] = [:]

    private let fileURL: URL

    private init() {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = base.appendingPathComponent("platform-health.json")
        load()
    }

    enum Result {
        case success
        case business
        case risk
        case changed
        case network
    }

    func record(platform: String, result: Result) {
        var stat = stats[platform] ?? PlatformStat(platform: platform)

        switch result {
        case .success:
            stat.success += 1
            stat.consecutiveChanged = 0
            stat.consecutiveRisk = 0
        case .business:
            // 内容问题：不计入连续失败，也不影响成功率的分母
            stat.business += 1
        case .risk:
            stat.risk += 1
            stat.consecutiveRisk += 1
            stat.consecutiveChanged = 0
        case .changed:
            stat.changed += 1
            stat.consecutiveChanged += 1
            stat.consecutiveRisk = 0
        case .network:
            stat.network += 1
        }

        stat.lastUpdated = Date()
        stats[platform] = stat
        persist()
    }

    func record(platform: String, error: ParseError) {
        switch error {
        case .notFound: record(platform: platform, result: .business)
        case .blocked: record(platform: platform, result: .risk)
        case .upstreamChanged: record(platform: platform, result: .changed)
        case .network: record(platform: platform, result: .network)
        case .invalidLink, .unsupported: break
        }
    }

    func status(for platform: String) -> HealthStatus {
        stats[platform]?.status ?? .ok
    }

    /// 有问题的平台，按严重程度排序
    var problemPlatforms: [PlatformStat] {
        stats.values
            .filter { $0.status != .ok }
            .sorted { lhs, rhs in
                if lhs.status == rhs.status { return lhs.successRate < rhs.successRate }
                return lhs.status == .critical
            }
    }

    var sortedAll: [PlatformStat] {
        stats.values.sorted { $0.platform < $1.platform }
    }

    func reset() {
        stats.removeAll()
        persist()
    }

    func reset(platform: String) {
        stats.removeValue(forKey: platform)
        persist()
    }

    // MARK: 落盘

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let list = try? decoder.decode([PlatformStat].self, from: data) else { return }
        var map: [String: PlatformStat] = [:]
        for s in list { map[s.platform] = s }
        stats = map
    }

    private func persist() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(Array(stats.values)) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
