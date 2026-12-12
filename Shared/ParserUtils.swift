import Foundation

// MARK: - 正则

/// 正则编译缓存。
/// 解析一个分享页会触发几十到上百次 firstMatch，每次 `try? NSRegularExpression(...)`
/// 都是一次真实的编译开销（几十微秒到毫秒级），缓存后只剩一次。
enum RegexCache {
    private static let cache = NSCache<NSString, NSRegularExpression>()

    static func get(_ pattern: String, _ options: NSRegularExpression.Options) -> NSRegularExpression? {
        let key = "\(options.rawValue)|\(pattern)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        cache.setObject(re, forKey: key)
        return re
    }
}

extension String {

    /// 返回第一个匹配（默认取第 1 个捕获组；无捕获组时返回整段）
    func firstMatch(_ pattern: String, group: Int = 1, options: NSRegularExpression.Options = [.caseInsensitive, .dotMatchesLineSeparators]) -> String? {
        guard let re = RegexCache.get(pattern, options) else { return nil }
        let ns = self as NSString
        guard let m = re.firstMatch(in: self, options: [], range: NSRange(location: 0, length: ns.length)) else { return nil }
        let idx = (m.numberOfRanges > group) ? group : 0
        guard m.range.location != NSNotFound, idx < m.numberOfRanges else { return nil }
        let r = m.range(at: idx)
        guard r.location != NSNotFound else { return nil }
        return ns.substring(with: r)
    }

    /// 返回全部匹配（默认取第 1 个捕获组）
    func allMatches(_ pattern: String, group: Int = 1, options: NSRegularExpression.Options = [.caseInsensitive, .dotMatchesLineSeparators]) -> [String] {
        guard let re = RegexCache.get(pattern, options) else { return [] }
        let ns = self as NSString
        let all = re.matches(in: self, options: [], range: NSRange(location: 0, length: ns.length))
        return all.compactMap { m in
            let idx = (m.numberOfRanges > group) ? group : 0
            guard idx < m.numberOfRanges else { return nil }
            let r = m.range(at: idx)
            guard r.location != NSNotFound else { return nil }
            return ns.substring(with: r)
        }
    }

    func containsMatch(_ pattern: String) -> Bool {
        firstMatch(pattern) != nil
    }

    /// 去掉 HTML 实体与多余空白
    var htmlDecoded: String {
        var s = self
        let map: [String: String] = [
            "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"",
            "&#39;": "'", "&apos;": "'", "&nbsp;": " ", "&#x27;": "'"
        ]
        for (k, v) in map { s = s.replacingOccurrences(of: k, with: v) }
        // 数字实体
        if let re = try? NSRegularExpression(pattern: "&#(x?)([0-9a-fA-F]+);", options: []) {
            let ns = s as NSString
            var result = ""
            var last = 0
            for m in re.matches(in: s, options: [], range: NSRange(location: 0, length: ns.length)) {
                result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let isHex = ns.substring(with: m.range(at: 1)) == "x"
                let digits = ns.substring(with: m.range(at: 2))
                let code = UInt32(digits, radix: isHex ? 16 : 10) ?? 32
                if let scalar = Unicode.Scalar(code) { result.append(Character(scalar)) }
                last = m.range.location + m.range.length
            }
            result += ns.substring(from: last)
            s = result
        }
        return s
    }

    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

// MARK: - 链接提取

enum LinkExtractor {

    private static let urlPattern = #"https?://[A-Za-z0-9\-._~:/?#\[\]@!$&'()*+,;=%]+"#

    /// 从任意分享文案中抽出所有 http(s) 链接
    static func extractAll(from text: String) -> [URL] {
        text.allMatches(urlPattern, group: 0).compactMap { raw in
            let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?)]}\"'、，。；！？）】"))
            return URL(string: cleaned)
        }
    }

    /// 取第一个链接，同时把「已展开的」纯域名也识别出来
    static func extractFirst(from text: String) -> URL? {
        extractAll(from: text).first
    }

    /// 文本里直接是一个纯域名（没带 scheme）的兜底
    static func looseExtract(from text: String) -> URL? {
        if let u = extractFirst(from: text) { return u }
        let hostPattern = #"(?:[A-Za-z0-9-]+\.)+(?:com|cn|net|tv|me|link|co)(?:/[^\s]*)?"#
        if let host = text.firstMatch(hostPattern, group: 0) {
            return URL(string: "https://" + host.trimmed)
        }
        return nil
    }
}

// MARK: - JSON 抽取

enum JSONExtractor {

    /// 从 marker 之后抓取第一个完整的 JSON 对象（按字符串感知的括号配平）
    static func object(after marker: String, in text: String) -> String? {
        guard let r = text.range(of: marker) else { return nil }
        var depth = 0
        var started = false
        var inString = false
        var escaped = false
        var start: String.Index?
        var i = r.upperBound
        while i < text.endIndex {
            let c = text[i]
            if inString {
                if escaped { escaped = false }
                else if c == "\\" { escaped = true }
                else if c == "\"" { inString = false }
            } else {
                if c == "\"" { inString = true }
                else if c == "{" {
                    depth += 1
                    if !started { started = true; start = i }
                } else if c == "}" {
                    depth -= 1
                    if started && depth == 0, let s = start {
                        return String(text[s...i])
                    }
                }
            }
            i = text.index(after: i)
        }
        return nil
    }

    /// 把 JS 对象字面量里常见的非法片段修正成可解析 JSON。
    /// 只替换「值位置」上的 undefined / NaN，不碰字符串内容。
    static func sanitize(_ raw: String) -> String {
        var s = raw
        if let re = try? NSRegularExpression(pattern: #"(?<=[:,\[])\s*(undefined|NaN)"#, options: []) {
            let ns = s as NSString
            s = re.stringByReplacingMatches(in: s,
                                            options: [],
                                            range: NSRange(location: 0, length: ns.length),
                                            withTemplate: "null")
        }
        return s
    }

    static func parseObject(after marker: String, in text: String) -> [String: Any]? {
        guard let raw = object(after: marker, in: text) else { return nil }
        return parseObject(raw)
    }

    static func parseObject(_ raw: String) -> [String: Any]? {
        for c in [raw, sanitize(raw)] {
            guard let d = c.data(using: .utf8) else { continue }
            if let obj = try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed]) as? [String: Any] {
                return obj
            }
        }
        return nil
    }

    // MARK: 按路径取值

    /// 安全地按 key 链取值：dig(json, ["loaderData", "video_(id)/page", "videoInfoRes", "item_list"])
    static func dig(_ any: Any?, _ path: [String]) -> Any? {
        var cur: Any? = any
        for key in path {
            if let dict = cur as? [String: Any] {
                cur = dict[key]
            } else if let arr = cur as? [Any], let idx = Int(key), idx < arr.count {
                cur = arr[idx]
            } else {
                return nil
            }
        }
        return cur
    }

    /// 在字典里按「key 名的 key」模糊查找第一个命中的子节点（用于结构不稳定的接口）
    static func firstValue(whereKeyContains needle: String, in any: Any, depth: Int = 0) -> Any? {
        guard depth < 12 else { return nil }
        if let dict = any as? [String: Any] {
            for (k, v) in dict {
                if k.lowercased().contains(needle.lowercased()) { return v }
            }
            for (_, v) in dict {
                if let found = firstValue(whereKeyContains: needle, in: v, depth: depth + 1) { return found }
            }
        } else if let arr = any as? [Any] {
            for v in arr {
                if let found = firstValue(whereKeyContains: needle, in: v, depth: depth + 1) { return found }
            }
        }
        return nil
    }

    /// 从任意值里取出第一个字符串数组里的第一项
    static func firstURLString(_ value: Any?) -> String? {
        if let s = value as? String, s.hasPrefix("http") { return s }
        if let arr = value as? [String], let s = arr.first, s.hasPrefix("http") { return s }
        if let arr = value as? [Any] {
            for item in arr {
                if let s = item as? String, s.hasPrefix("http") { return s }
                if let dict = item as? [String: Any] {
                    for key in ["url", "url_list", "src", "masterUrl", "baseUrl", "main_url", "srcNoMark"] {
                        if let s = firstURLString(dict[key]) { return s }
                    }
                }
            }
        }
        if let dict = value as? [String: Any] {
            for key in ["url_list", "urlList", "url", "src", "masterUrl", "backupUrls", "baseUrl", "main_url", "srcNoMark"] {
                if let s = firstURLString(dict[key]) { return s }
            }
        }
        return nil
    }
}

// MARK: - 媒体 URL 采集器

/// 递归遍历任意 JSON，把「像媒体文件」的 URL 全部收集出来。
/// 这是接口字段频繁改名时最有效的兜底。
enum URLHunter {

    private static let videoHints = ["douyinvod", "snssdk", "vod", "video", "mp4", "m3u8", "media", "stream", "play", "txmov", "xhscdn", "weibocdn", "kwaicdn", "gifshow", "bilivideo", "hdslb", "pstatp", "byteimg", "pipix", "ixigua"]
    private static let audioHints = ["audio", "music", "sound", "m4a", "mp3"]

    static func looksLikeMedia(_ s: String) -> Bool {
        guard s.hasPrefix("http"), s.count > 20 else { return false }
        let lower = s.lowercased()
        // 图片一律排除
        if lower.contains(".jpg") || lower.contains(".jpeg") || lower.contains(".png")
            || lower.contains(".webp") || lower.contains(".heic") || lower.contains(".gif") {
            return false
        }
        // m3u8 是播放列表不是媒体文件，下载下来只会是个文本，排除
        if lower.contains(".m3u8") { return false }
        if lower.hasSuffix(".mp4") || lower.contains(".mp4?") { return true }
        if lower.hasSuffix(".m4a") || lower.hasSuffix(".mp3") { return true }
        return videoHints.contains { lower.contains($0) }
    }

    static func looksLikeAudio(_ s: String) -> Bool {
        let lower = s.lowercased()
        return audioHints.contains { lower.contains($0) }
    }

    /// 收集媒体 URL，保持出现顺序、按 host+path 去重
    static func harvest(_ any: Any, depth: Int = 0, into out: inout [String]) {
        guard depth < 20 else { return }
        if let s = any as? String {
            if looksLikeMedia(s) { out.append(s) }
            return
        }
        if let arr = any as? [Any] {
            for v in arr { harvest(v, depth: depth + 1, into: &out) }
            return
        }
        if let dict = any as? [String: Any] {
            // 优先处理无水印语义的 key
            let preferred = dict.keys.sorted { score($0) > score($1) }
            for k in preferred {
                if let v = dict[k] {
                    harvest(v, depth: depth + 1, into: &out)
                }
            }
        }
    }

    private static func score(_ key: String) -> Int {
        let k = key.lowercased()
        var s = 0
        if k.contains("nomark") || k.contains("nowm") || k.contains("no_water") { s += 100 }
        if k.contains("origin") { s += 60 }
        if k.contains("master") || k.contains("main") { s += 50 }
        if k.contains("play") { s += 40 }
        if k.contains("hd") || k.contains("high") { s += 30 }
        if k.contains("cover") || k.contains("thumbnail") { s -= 60 }
        if k.contains("water") { s -= 100 }
        return s
    }

    /// 去重并保持顺序
    static func dedupe(_ urls: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for u in urls {
            guard let comp = URLComponents(string: u) else { continue }
            let key = (comp.host ?? "") + comp.path
            if seen.contains(key) { continue }
            seen.insert(key)
            out.append(u)
        }
        return out
    }
}

// MARK: - 其它

enum ParseHelpers {

    /// 抖音：把带水印的 playwm 地址改成无水印 play 地址
    static func stripDouyinWatermark(_ url: String) -> String {
        var s = url
        s = s.replacingOccurrences(of: "playwm", with: "play")
        s = s.replacingOccurrences(of: "/playwm/", with: "/play/")
        // 老域名统一换到无水印直链域名
        s = s.replacingOccurrences(of: "aweme.snssdk.com/aweme/v1/play/", with: "aweme.snssdk.com/aweme/v1/play/")
        return s
    }

    /// 有些接口把真实地址做了 base64（西瓜视频 main_url）
    static func decodeBase64IfNeeded(_ s: String) -> String? {
        if s.hasPrefix("http") { return s }
        var padded = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while padded.count % 4 != 0 { padded += "=" }
        guard let d = Data(base64Encoded: padded, options: .ignoreUnknownCharacters),
              let decoded = String(data: d, encoding: .utf8),
              decoded.hasPrefix("http") else { return nil }
        return decoded
    }


    /// 从图集条目里挖出"配套短视频"地址 —— 有它才是实况照片，没有就是普通图片。
    ///
    /// 各平台字段名不统一（抖音叫 video、小红书叫 live_photo），
    /// 这里按「精确键 → 常见嵌套」两级找，不做泛化扫描：
    /// 图集条目里常有封面视频、预加载片段，扫太宽会把普通图片误判成实况。
    static func pairedVideoURL(in node: [String: Any]) -> URL? {
        let scalarKeys = [
            "live_photo", "livePhoto", "live_photo_url", "livePhotoUrl",
            "video_url", "videoUrl", "video", "play_url", "playUrl"
        ]
        for key in scalarKeys {
            if let s = node[key] as? String, s.hasPrefix("http"),
               let u = URL(string: s.htmlDecoded) {
                return u
            }
        }

        // 嵌套结构：{ "video": { "url_list": [...] } } 或 { "play_addr": { "url": "..." } }
        let nestedKeys = ["video", "live_photo", "livePhoto", "play_addr", "playAddr", "play_url", "playUrl"]
        for key in nestedKeys {
            guard let d = node[key] as? [String: Any] else { continue }
            if let list = d["url_list"] as? [String], let last = list.last,
               let u = URL(string: last.htmlDecoded) {
                return u
            }
            for inner in ["url", "uri", "src", "playUrl", "play_url"] {
                if let s = d[inner] as? String, s.hasPrefix("http"),
                   let u = URL(string: s.htmlDecoded) {
                    return u
                }
            }
        }
        return nil
    }

    /// 文件名用的扩展名推断
    static func fileExtension(for url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        if ["mp4", "mov", "m4v", "m3u8", "jpg", "jpeg", "png", "webp", "heic", "gif", "mp3", "m4a"].contains(ext) {
            return ext == "jpeg" ? "jpg" : ext
        }
        return "mp4"
    }

    /// 从 HTML 里提取 <title>
    static func pageTitle(_ html: String) -> String? {
        if let t = html.firstMatch(#"<meta[^>]+property=["']og:title["'][^>]+content=["']([^"']+)["']"#) {
            return t.htmlDecoded.trimmed
        }
        if let t = html.firstMatch(#"<title>([^<]*)</title>"#) {
            return t.htmlDecoded.trimmed
        }
        return nil
    }
}
