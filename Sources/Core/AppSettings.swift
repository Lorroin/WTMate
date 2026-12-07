import Foundation

/// 全局设置（UserDefaults 持久化）
final class AppSettings: ObservableObject {

    static let shared = AppSettings()

    private enum Key {
        static let endpoint = "parse_api_endpoint"
        static let autoSave = "auto_save_after_parse"
    }

    /// 聚合解析接口，配了就会在平台接口失败时兜底
    @Published var endpoint: String {
        didSet { UserDefaults.standard.set(endpoint, forKey: Key.endpoint) }
    }

    /// 解析完自动保存全部资源
    @Published var autoSave: Bool {
        didSet { UserDefaults.standard.set(autoSave, forKey: Key.autoSave) }
    }

    private init() {
        let d = UserDefaults.standard
        endpoint = d.string(forKey: Key.endpoint) ?? ""
        autoSave = d.bool(forKey: Key.autoSave)
    }
}
