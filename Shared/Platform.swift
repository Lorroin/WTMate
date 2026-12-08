import Foundation

/// App Group：主 App 与分享扩展之间传递分享链接
enum AppGroup {
    static let identifier = "group.com.lcs.wtmate"
    static let defaults = UserDefaults(suiteName: identifier)

    private static let pendingKey = "pending_share_links"

    /// 分享扩展写剪贴板时附带的类型标记。
    /// 主 App 靠它区分「从分享面板来的」和「用户自己复制的」——
    /// 前者该无条件解析，后者要服从"自动解析剪贴板"开关。
    static let shareMarkerType = "com.lcs.wtmate.shared"

    /// 分享扩展写入
    static func pushShareLink(_ text: String) {
        guard let defaults else { return }
        var list = defaults.stringArray(forKey: pendingKey) ?? []
        list.append(text)
        if list.count > 20 { list = Array(list.suffix(20)) }
        defaults.set(list, forKey: pendingKey)
        defaults.synchronize()
    }

    /// 主 App 取走（取完清空）
    static func drainShareLinks() -> [String] {
        guard let defaults else { return [] }
        let list = defaults.stringArray(forKey: pendingKey) ?? []
        defaults.removeObject(forKey: pendingKey)
        defaults.synchronize()
        return list
    }

    static var hasPendingShare: Bool {
        guard let defaults else { return false }
        return !(defaults.stringArray(forKey: pendingKey) ?? []).isEmpty
    }
}

/// 支持解析的平台
enum MediaPlatform: String, CaseIterable, Codable, Identifiable {
    case douyin
    case kuaishou
    case xiaohongshu
    case bilibili
    case weibo
    case pipix
    case xigua
    case unknown

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .douyin: return "抖音"
        case .kuaishou: return "快手"
        case .xiaohongshu: return "小红书"
        case .bilibili: return "哔哩哔哩"
        case .weibo: return "微博"
        case .pipix: return "皮皮虾"
        case .xigua: return "西瓜视频"
        case .unknown: return "通用"
        }
    }

    var symbolName: String {
        switch self {
        case .douyin: return "music.note.tv"
        case .kuaishou: return "bolt.circle"
        case .xiaohongshu: return "book.closed"
        case .bilibili: return "tv"
        case .weibo: return "bubble.left.and.text.bubble.right"
        case .pipix: return "shrimp"
        case .xigua: return "leaf"
        case .unknown: return "globe"
        }
    }

    /// 域名 → 平台
    static func detect(from url: URL) -> MediaPlatform {
        guard let host = url.host?.lowercased() else { return .unknown }
        let rules: [(MediaPlatform, [String])] = [
            (.douyin, ["douyin.com", "iesdouyin.com", "douyinpic.com", "douyinvod.com", "amemv.com"]),
            (.kuaishou, ["kuaishou.com", "gifshow.com", "chenzhongtech.com", "kwaicdn.com", "kwimgs.com"]),
            (.xiaohongshu, ["xiaohongshu.com", "xhslink.com", "xhscdn.com"]),
            (.bilibili, ["bilibili.com", "b23.tv", "bilivideo.com", "hdslb.com", "bili2233.cn"]),
            (.weibo, ["weibo.com", "weibo.cn", "t.cn", "weibocdn.com", "sina.com.cn"]),
            (.pipix, ["pipix.com", "pipix.net", "ppxcdn.com"]),
            (.xigua, ["ixigua.com", "bytedance.com", "pstatp.com"])
        ]
        for (platform, suffixes) in rules {
            if suffixes.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
                return platform
            }
        }
        return .unknown
    }
}
