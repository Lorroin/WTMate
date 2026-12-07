import Foundation

/// 媒体类型
enum MediaKind: String, Codable, Hashable {
    case video
    case image
    case audio

    var label: String {
        switch self {
        case .video: return "视频"
        case .image: return "图片"
        case .audio: return "音频"
        }
    }

    var symbolName: String {
        switch self {
        case .video: return "play.rectangle.fill"
        case .image: return "photo.fill"
        case .audio: return "music.note"
        }
    }
}

/// 一条可下载的媒体资源
struct MediaAsset: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var kind: MediaKind = .video
    /// 主资源地址（视频/图片）
    var remoteURL: URL
    /// DASH 分离音频（B 站高清流），不为空时下载后自动合并
    var audioURL: URL?
    var coverURL: URL?
    var title: String = ""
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
        }
    }

    /// 安全的落盘文件名（不含路径分隔符与非法字符）
    var safeFileName: String {
        var base = title.isEmpty ? platform + "-" + id.uuidString.prefix(8) : title
        let illegal = CharacterSet(charactersIn: "\\/:*?\"<>|\n\r\t")
        base = base.components(separatedBy: illegal).joined(separator: "_")
        base = base.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.count > 60 { base = String(base.prefix(60)) }
        if base.isEmpty { base = "media-" + id.uuidString.prefix(8) }
        let short = String(id.uuidString.prefix(6))
        return "\(base)_\(short).\(effectiveExtension)"
    }
}

/// 一次解析的完整结果
struct ParseResult: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var platform: String
    var title: String
    var sourceURL: URL
    var assets: [MediaAsset]
    var createdAt: Date = Date()

    var videoCount: Int { assets.filter { $0.kind == .video }.count }
    var imageCount: Int { assets.filter { $0.kind == .image }.count }

    var summary: String {
        var parts: [String] = []
        if videoCount > 0 { parts.append("\(videoCount) 个视频") }
        if imageCount > 0 { parts.append("\(imageCount) 张图片") }
        return parts.isEmpty ? "无资源" : parts.joined(separator: " · ")
    }
}

/// 解析错误
enum ParseError: LocalizedError {
    case invalidLink
    case unsupported(String)
    case notFound(String)
    case network(String)
    case blocked(String)

    var errorDescription: String? {
        switch self {
        case .invalidLink:
            return "没有识别到有效链接，请把分享文案整段粘贴进来"
        case .unsupported(let s):
            return "暂不支持的平台：\(s)"
        case .notFound(let s):
            return s
        case .network(let s):
            return "网络请求失败：\(s)"
        case .blocked(let s):
            return "被平台风控拦截：\(s)"
        }
    }
}
