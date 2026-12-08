import Foundation

/// 全局设置（UserDefaults 持久化）
final class AppSettings: ObservableObject {

    static let shared = AppSettings()

    private enum Key {
        static let endpoint = "parse_api_endpoint"
        static let autoSave = "auto_save_after_parse"
        static let deleteAfterSave = "delete_local_after_save"
        static let autoParseClipboard = "auto_parse_clipboard"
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

    /// 切回 App 时自动解析剪贴板里的链接。
    ///
    /// 默认开 —— 「复制链接、切回 App 就出结果」是这个工具最省事的一步。
    /// 但有些时候用户只是想把链接发给别人，这时自动跑起来会碍事，所以给个开关。
    ///
    /// 关掉只影响「用户自己复制的」内容；从分享面板进来的链接照样会解析，
    /// 因为那是明确的操作意图，靠剪贴板上的自定义标记区分。
    @Published var autoParseClipboard: Bool {
        didSet { UserDefaults.standard.set(autoParseClipboard, forKey: Key.autoParseClipboard) }
    }

    private init() {
        let d = UserDefaults.standard
        endpoint = d.string(forKey: Key.endpoint) ?? ""
        autoSave = d.bool(forKey: Key.autoSave)
        deleteAfterSave = d.bool(forKey: Key.deleteAfterSave)
        // 用 object(forKey:) 判断「有没有存过」，否则 bool 对缺失 key 返回 false，
        // 第一次装 App 时开关会是关的
        autoParseClipboard = d.object(forKey: Key.autoParseClipboard) as? Bool ?? true
    }
}
