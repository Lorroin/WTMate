import Foundation

/// 全局设置（UserDefaults 持久化）
final class AppSettings: ObservableObject {

    static let shared = AppSettings()

    private enum Key {
        static let endpoint = "parse_api_endpoint"
        static let autoSave = "auto_save_after_parse"
        static let deleteAfterSave = "delete_local_after_save"
    }

    /// 聚合解析接口，配了就会在平台接口失败时兜底
    @Published var endpoint: String {
        didSet { UserDefaults.standard.set(endpoint, forKey: Key.endpoint) }
    }

    /// 解析完自动保存全部资源
    @Published var autoSave: Bool {
        didSet { UserDefaults.standard.set(autoSave, forKey: Key.autoSave) }
    }

    /// 写进相册后删掉 Downloads 里的本地副本。
    /// 默认关 —— 有些人要靠「文件」App 把原片导到电脑。
    @Published var deleteAfterSave: Bool {
        didSet { UserDefaults.standard.set(deleteAfterSave, forKey: Key.deleteAfterSave) }
    }

    private init() {
        let d = UserDefaults.standard
        endpoint = d.string(forKey: Key.endpoint) ?? ""
        autoSave = d.bool(forKey: Key.autoSave)
        deleteAfterSave = d.bool(forKey: Key.deleteAfterSave)
    }
}
