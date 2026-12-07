import Foundation

// MARK: - User-Agent 常量

enum UA {
    static let iphone = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"
    static let ipad = "Mozilla/5.0 (iPad; CPU OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"
    static let android = "Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Mobile Safari/537.36"
    static let mac = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36"
    /// 抖音 App 内嵌 WebView
    static let douyinApp = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 Aweme/28.6.0"
    /// 小红书 App 内嵌 WebView
    static let xhsApp = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 XiaoHongShu/8.32.0"
    /// 快手 App 内嵌 WebView
    static let kuaishouApp = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 Kwai/11.8.20"
}

// MARK: - 响应封装

struct HTTPResponse {
    let data: Data
    let finalURL: URL
    let statusCode: Int
    let headerFields: [String: String]

    var text: String {
        if let s = String(data: data, encoding: .utf8) { return s }
        if let s = String(data: data, encoding: .unicode) { return s }
        return String(decoding: data, as: UTF8.self)
    }

    var isOK: Bool { (200...399).contains(statusCode) }

    func json() -> Any? {
        try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    func jsonObject() -> [String: Any]? {
        json() as? [String: Any]
    }

    var contentType: String { headerFields["Content-Type"] ?? headerFields["content-type"] ?? "" }
}

// MARK: - 客户端

final class HTTPClient: @unchecked Sendable {

    static let shared = HTTPClient()

    private let session: URLSession

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 90
        cfg.httpCookieStorage = HTTPCookieStorage.shared
        cfg.httpCookieAcceptPolicy = .always
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpMaximumConnectionsPerHost = 8
        cfg.waitsForConnectivity = true
        cfg.httpAdditionalHeaders = [
            "Accept-Language": "zh-CN,zh-Hans;q=0.9,en;q=0.8",
            "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8"
        ]
        session = URLSession(configuration: cfg)
    }

    // MARK: 基础请求

    func request(_ url: URL,
                 method: String = "GET",
                 headers: [String: String] = [:],
                 body: Data? = nil,
                 timeout: TimeInterval = 20) async throws -> HTTPResponse {

        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        req.httpBody = body

        // 页面/接口请求前先过令牌桶：同一域名突发 3 个，之后每 2 秒补 1 个。
        // 只限这里的解析请求，媒体下载不走这条路径。
        if let host = url.host {
            await RateLimiter.shared.acquire(host: host)
        }

        // 关键：绝对不要手动设置 Accept-Encoding。
        // 一旦手动设置，URLSession 会关闭自动解压，gzip/br 响应会原样返回二进制，
        // 导致所有 JSON 接口解析失败。交给系统自己协商与解压。
        for (k, v) in headers where !k.eq("Accept-Encoding") {
            req.setValue(v, forHTTPHeaderField: k)
        }

        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                throw ParseError.network("非 HTTP 响应")
            }
            var fields: [String: String] = [:]
            for (k, v) in http.allHeaderFields {
                fields[String(describing: k)] = String(describing: v)
            }
            return HTTPResponse(data: data,
                                finalURL: http.url ?? url,
                                statusCode: http.statusCode,
                                headerFields: fields)
        } catch let e as ParseError {
            throw e
        } catch let e as URLError {
            throw ParseError.network(e.localizedDescription)
        } catch {
            throw ParseError.network(error.localizedDescription)
        }
    }

    // MARK: 便捷方法

    func get(_ url: URL,
             headers: [String: String] = [:],
             referer: String? = nil,
             mobile: Bool = true,
             timeout: TimeInterval = 20) async throws -> HTTPResponse {
        var h = headers
        if h["User-Agent"] == nil { h["User-Agent"] = mobile ? UA.iphone : UA.mac }
        if let referer, h["Referer"] == nil { h["Referer"] = referer }
        return try await request(url, headers: h, timeout: timeout)
    }

    func get(_ urlString: String,
             headers: [String: String] = [:],
             referer: String? = nil) async throws -> HTTPResponse {
        guard let url = URL(string: urlString) else { throw ParseError.invalidLink }
        return try await get(url, headers: headers, referer: referer)
    }

    func getJSON(_ urlString: String,
                 headers: [String: String] = [:],
                 referer: String? = nil) async throws -> [String: Any] {
        let resp = try await get(urlString, headers: headers, referer: referer)
        guard let obj = resp.jsonObject() else {
            let snippet = resp.text.prefix(120).replacingOccurrences(of: "\n", with: " ")
            throw ParseError.notFound("接口返回的不是 JSON（HTTP \(resp.statusCode)）：\(snippet)")
        }
        return obj
    }

    func postJSON(_ urlString: String,
                  payload: [String: Any],
                  headers: [String: String] = [:],
                  referer: String? = nil) async throws -> [String: Any] {
        guard let url = URL(string: urlString) else { throw ParseError.invalidLink }
        var h = headers
        h["Content-Type"] = "application/json"
        if h["User-Agent"] == nil { h["User-Agent"] = UA.iphone }
        if let referer, h["Referer"] == nil { h["Referer"] = referer }
        let body = try JSONSerialization.data(withJSONObject: payload, options: [])
        let resp = try await request(url, method: "POST", headers: h, body: body)
        guard let obj = resp.jsonObject() else {
            throw ParseError.notFound("接口返回的不是 JSON（HTTP \(resp.statusCode)）")
        }
        return obj
    }

    // MARK: 短链展开

    /// 跟随 302 拿到最终地址。depth 防止重定向环。
    func expand(_ url: URL,
                headers: [String: String] = [:],
                mobile: Bool = true,
                depth: Int = 0) async throws -> URL {
        guard depth < 6 else { return url }

        var h = headers
        if h["User-Agent"] == nil { h["User-Agent"] = mobile ? UA.iphone : UA.mac }

        var req = URLRequest(url: url, timeoutInterval: 20)
        for (k, v) in h where !k.eq("Accept-Encoding") {
            req.setValue(v, forHTTPHeaderField: k)
        }

        let (_, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, let final = http.url, final != url {
            return final
        }
        if let http = resp as? HTTPURLResponse,
           (300...399).contains(http.statusCode),
           let loc = http.value(forHTTPHeaderField: "Location"),
           let next = URL(string: loc, relativeTo: url) {
            return try await expand(next.absoluteURL, headers: headers, mobile: mobile, depth: depth + 1)
        }
        return resp.url ?? url
    }

    /// 预热 Cookie（小红书/抖音首次访问需要）
    func warmUp(_ urlString: String) async {
        _ = try? await get(urlString, headers: ["User-Agent": UA.iphone])
    }
}

// MARK: - 小工具

extension String {
    func eq(_ other: String) -> Bool {
        compare(other, options: .caseInsensitive) == .orderedSame
    }
}
