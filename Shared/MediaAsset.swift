import Foundation

/// 媒体类型
enum MediaKind: String, Codable, Hashable {
    case video
    case image
    case audio
    /// 实况照片：一张静态图 + 一段配套短视频。
    /// 存相册时必须两个资源配对写入，只给图就退化成普通照片。
    case livePhoto

    var label: String {
        switch self {
        case .video: return "视频"
        case .image: return "图片"
        case .audio: return "音频"
        case .livePhoto: return "实况"
        }
    }

    var symbolName: String {
        switch self {
        case .video: return "play.rectangle.fill"
        case .image: return "photo.fill"
        case .audio: return "music.note"
        case .livePhoto: return "livephoto"
        }
    }
}

/// 一条可下载的媒体资源
struct MediaAsset: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var kind: MediaKind = .video
    /// 主资源地址（视频/图片）
    var remoteURL: URL
    /// DASH 分离音频（B 站高清流），不为空时下载后自动合并
    var audioURL: URL?
    /// 实况照片的配套短视频（MOV）。
    /// 只有 kind == .livePhoto 时才有值；下载完要和主图一起交给 PhotoKit 配对。
    var pairedVideoURL: URL?
    var coverURL: URL?
    var title: String = ""
    /// 作者昵称。存进相册后靠文件名认出「这是谁发的」，过半年翻相册还有意义。
    /// 用 Optional 而不是 `String = ""`：历史记录里 200 条旧 JSON 没有这个 key，
    /// 非 optional 会让整份解码失败。
    var author: String? = nil
    var platform: String = ""
    var fileExtension: String = "mp4"
    /// 下载该资源必须携带的请求头（Referer / Cookie 等）
    var headers: [String: String] = [:]
    /// 附加说明，展示在 UI 上（画质、时长等）
    var note: String = ""

    /// 真实可用的扩展名。
    /// 很多图床的 URL 根本没有后缀（小红书 `...!nd_dft_wlteh_webp_3`），
    /// 这时按 kind 兜底，避免把图片存成 .mp4 导致相册拒收。
    var effectiveExtension: String {
        let ext = fileExtension.lowercased()
        if !ext.isEmpty && ext != "mp4" { return ext }
        switch kind {
        case .video: return "mp4"
        case .image: return "jpg"
        case .audio: return "mp3"
        case .livePhoto: return "heic"      // 主图；真实后缀仍优先看 fileExtension
        }
    }

    /// 安全的落盘文件名（不含路径分隔符与非法字符）
    ///
    /// 形如 `作者_标题_ab12cd.mp4`。带上作者是刻意的 ——
    /// 存进相册后系统只认文件名，不记来源，半年后至少知道是谁发的。
    var safeFileName: String {
        var pieces: [String] = []
        if let a = author?.trimmingCharacters(in: .whitespacesAndNewlines), !a.isEmpty {
            pieces.append(a)
        }
        if !title.isEmpty {
            pieces.append(title)
        }

        var base = pieces.isEmpty
            ? platform + "-" + id.uuidString.prefix(8)
            : pieces.joined(separator: "_")

        let illegal = CharacterSet(charactersIn: "\\/:*?\"<>|\n\r\t")
        base = base.components(separatedBy: illegal).joined(separator: "_")
        base = base.trimmingCharacters(in: .whitespacesAndNewlines)
        // 作者 + 标题可能很长，60 字符足够辨认，也不会撞文件系统限制
        if base.count > 60 { base = String(base.prefix(60)) }
        if base.isEmpty { base = "media-" + id.uuidString.prefix(8) }

        let short = String(id.uuidString.prefix(6))
        return "\(base)_\(short).\(effectiveExtension)"
    }
}

/// 一次解析的完整结果
struct ParseResult: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var platform: String
    var title: String
    /// 作者昵称。解析时填一次，AppState 会下发给每个 asset
    var author: String? = nil
    var sourceURL: URL
    var assets: [MediaAsset]
    var createdAt: Date = Date()
    /// 是否来自本地缓存（30 分钟内解析过的同一链接）
    var cached: Bool? = nil

    /// 从平台返回的 JSON 里嗅探作者昵称。
    /// 各平台字段名不统一（nickname / userName / screen_name / owner.name），
    /// 这里按优先级递归找，找不到就返回 nil，不猜。
    static func sniffAuthor(from json: Any) -> String? {
        let candidates = ["nickname", "nickName", "userName", "screen_name",
                          "authorName", "author_name", "name"]
        for key in candidates {
            guard let v = JSONExtractor.firstValue(whereKeyContains: key, in: json) as? String else { continue }
            let s = v.trimmed
            // "name" 太泛，容易抓到接口名、字段名之类，长度和内容上再筛一道
            if s.isEmpty || s.count > 40 { continue }
            if key == "name" && (s.contains("http") || s.contains("/")) { continue }
            return s
        }
        return nil
    }

    var videoCount: Int { assets.filter { $0.kind == .video }.count }

    /// 实况对用户来说就是「一张会动的图」，所以并列进图片口径一起算。
    /// 但统计文案里要单独说，不然「3 张图片」会让人以为存了 3 张静图。
    var liveCount: Int { assets.filter { $0.kind == .livePhoto }.count }
    var imageCount: Int { assets.filter { $0.kind == .image || $0.kind == .livePhoto }.count }

    var summary: String {
        var parts: [String] = []
        if videoCount > 0 { parts.append("\(videoCount) 个视频") }

        let stills = imageCount - liveCount
        if stills > 0 { parts.append("\(stills) 张图片") }
        if liveCount > 0 { parts.append("\(liveCount) 张实况") }

        return parts.isEmpty ? "无资源" : parts.joined(separator: " · ")
    }
}

/// 只说「1 条失败」没用 —— 用户要知道是哪一条、为什么，才能决定重试还是放弃。
struct BatchFailure: Identifiable, Hashable {
    let id = UUID()
    let url: String
    let reason: String
    /// 取自 ParseError.kind：business_error / risk_control / upstream_changed / network_error …
    /// 保存失败用 save_error
    let kind: String
}

// MARK: - 字符串小工具

extension Optional where Wrapped == String {
    /// 去首尾空白，空串一律当 nil。
    /// 各个 parser 抓作者名时写法千奇百怪，抽出来省得每处都写一遍。
    var nonEmptyTrimmed: String? {
        guard let self else { return nil }
        let s = self.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }
}

/// 解析错误
///
/// 分成四类而不是一类，是因为对用户来说「该怎么办」完全不同：
///   notFound        作品没了     → 换个链接
///   blocked         被风控/签名失效 → 等一会儿
///   upstreamChanged 页面结构变了  → 改规则或走聚合接口
///   network         网络没通     → 查网络
enum ParseError: LocalizedError {
    case invalidLink
    case unsupported(String)
    case notFound(String)
    case blocked(String)
    case upstreamChanged(String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .invalidLink:
            return "没有识别到有效链接，请把分享文案整段粘贴进来"
        case .unsupported(let s):
            return "暂不支持的平台：\(s)"
        case .notFound(let s):
            return s
        case .blocked(let s):
            return "被平台风控拦截：\(s)"
        case .upstreamChanged(let s):
            return "平台页面结构已变更：\(s)"
        case .network(let s):
            return "网络请求失败：\(s)"
        }
    }

    /// 给用户的下一步动作。UI 上直接显示这一句。
    var suggestion: String? {
        switch self {
        case .invalidLink:
            return "在对应 App 里点「分享 → 复制链接」，再整段粘回来"
        case .unsupported:
            return "可以在「设置 → 解析规则」里给这个站点加一条规则"
        case .notFound:
            return "换一条作品链接试试；如果是私密或已删除的作品，拿不到是正常的"
        case .blocked:
            return "等 3–5 分钟再试。频繁请求会触发风控，别连续点"
        case .upstreamChanged:
            return "在「设置 → 解析规则」里更新路径，或填一个聚合接口兜底"
        case .network:
            return "检查网络后重试；也可以先切到 Wi-Fi"
        }
    }

    /// 同一个链接马上重试有没有意义
    var isRetryable: Bool {
        switch self {
        case .network: return true
        case .blocked: return false      // 需要等冷却
        case .notFound: return false     // 内容问题，重试也一样
        case .upstreamChanged: return false
        case .invalidLink: return false
        case .unsupported: return false
        }
    }

    /// 归类名，写进失败样本和缓存日志
    var kind: String {
        switch self {
        case .invalidLink: return "invalid_link"
        case .unsupported: return "unsupported"
        case .notFound: return "business_error"
        case .blocked: return "risk_control"
        case .upstreamChanged: return "upstream_changed"
        case .network: return "network_error"
        }
    }
}
