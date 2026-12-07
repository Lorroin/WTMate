import Foundation

/// 一次上游请求的判定结果。
///
/// 核心区分是「平台答了」和「平台没答」：
///   business  —— 答了，但内容是删除/私密/不存在。**不是风控**，不该让用户等
///   risk      —— 答了，但拒绝了我们（验证码、签名失效、频控）
///   network   —— 根本没答（DNS/TLS/超时/网关）
///   changed   —— 答了，但结构对不上（多半是平台改版）
///
/// 抖音对不存在的帖子会返回 HTTP 200 + status_code 0 + 空载荷，
/// 单看空载荷和风控长得一模一样 —— 这就是为什么要按顺序过规则链，
/// 而不是看单一特征。
enum FetchOutcome: Equatable {
    case ok
    case business(String)
    case risk(String)
    case network(String)
    case changed(String)

    var rule: String {
        switch self {
        case .ok: return "default.ok"
        case .business(let r): return r
        case .risk(let r): return r
        case .network(let r): return r
        case .changed(let r): return r
        }
    }
}

enum ResponseClassifier {

    /// 验证码 / 人机校验页面的特征词
    private static let challengeMarkers = [
        "captcha", "verify_center", "slide_verify", "secsdk",
        "security-verification", "verify-bar", "验证码"
    ]

    /// 签名被拒的特征词
    private static let signatureMarkers = [
        "uifid not found", "signature not found", "sign invalid",
        "sign expired", "signature invalid", "invalid signature"
    ]

    /// 把这些路径当成「业务侧」：内容没了，不是风控
    private static func isBusinessMessage(_ body: String) -> Bool {
        let lower = body.lowercased()
        return lower.contains("not found")
            || lower.contains("deleted")
            || lower.contains("private")
            || lower.contains("不存在")
            || lower.contains("已删除")
            || lower.contains("仅自己可见")
    }

    static func classify(status: Int,
                         contentType: String,
                         body: Data,
                         platform: MediaPlatform) -> FetchOutcome {

        // ── ① 网关类状态码：根本没到平台
        if [407, 408, 502, 503, 504].contains(status) || (520...524).contains(status) {
            return .network("http.network_status")
        }

        let text = String(decoding: body.prefix(8192), as: UTF8.self)
        let lower = text.lowercased()
        let type = contentType.lowercased()
        let isJSON = type.contains("json") || lower.hasPrefix("{") || lower.hasPrefix("[")

        // ── ② 验证码 / 人机校验 → 风控
        if challengeMarkers.contains(where: { lower.contains($0) }) {
            return .risk("body.challenge_marker")
        }

        // ── ③ 签名被拒 → 风控，但规则名会指向「签名」而不是「身份」
        if signatureMarkers.contains(where: { lower.contains($0) }) {
            return .risk("signature.refused")
        }

        // ── ④ 平台自己的信封优先于 HTTP 状态码
        // 只解析 1 MB 以内的 body：抖音的分享页 HTML 动辄几 MB，
        // 每判一次都整体 JSONSerialization 会把解析线程拖住。
        if isJSON, body.count <= 1_048_576,
           let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
            // 风控信封
            for key in ["status_code", "statusCode", "code"] {
                if let code = obj[key] as? Int {
                    if code == 10000 || code == 10001 {
                        return .risk("envelope.risk_code")
                    }
                    // 业务错误码：内容层面
                    if [2, 2053, 10201, 10204, 100002, 10211, 10212].contains(code) {
                        return .business("envelope.business_code")
                    }
                    if code != 0 {
                        // 非零且不认识 → 按业务错误处理，别误判成风控
                        if isBusinessMessage(text) {
                            return .business("envelope.business_message")
                        }
                    }
                }
            }

            // 200 但载荷为空、什么都没解释 → 风控的特征
            if status / 100 == 2 {
                let payloadKeys = ["item_list", "aweme_list", "aweme_detail", "data", "note_detail_map"]
                let hasPayload = payloadKeys.contains { key in
                    guard let v = obj[key] else { return false }
                    if let arr = v as? [Any] { return !arr.isEmpty }
                    if let d = v as? [String: Any] { return !d.isEmpty }
                    return !(v is NSNull)
                }
                if !hasPayload && obj.count <= 3 {
                    return .risk("payload.bare_envelope")
                }
            }
        }

        // ── ⑤ 2xx 但返回的是 HTML，说明被塞了验证页或改版了
        if status / 100 == 2 && !isJSON && type.contains("html") && body.count > 2048 {
            return .changed("body.html_instead_of_json")
        }

        // ── ⑥ 风控类状态码
        if [401, 403, 405, 412, 429, 444].contains(status) {
            return .risk("http.risk_status")
        }

        // ── ⑦ 业务类状态码
        if [400, 404, 410, 451].contains(status) {
            return .business("http.business_status")
        }

        // ── ⑧ 2xx 空 body
        if status / 100 == 2 && body.isEmpty {
            return .risk("body.empty")
        }

        // ── ⑨ 5xx
        if status >= 500 {
            return .network("http.server_error")
        }

        // ── ⑩ 其它 4xx
        if status >= 400 {
            return .business("http.client_error")
        }

        return .ok
    }

    /// 把判定结果翻译成 ParseError
    static func toParseError(_ outcome: FetchOutcome, platform: MediaPlatform) -> ParseError? {
        switch outcome {
        case .ok:
            return nil
        case .business(let rule):
            return .notFound("\(platform.displayName)：作品不存在或已删除（\(rule)）")
        case .risk(let rule):
            return .blocked("\(platform.displayName) 拒绝了本次请求（\(rule)）")
        case .network(let rule):
            return .network("连接 \(platform.displayName) 失败（\(rule)）")
        case .changed(let rule):
            return .upstreamChanged("\(platform.displayName) 返回的结构对不上（\(rule)）")
        }
    }
}
