import Foundation

/// 带进度回调的下载器。
///
/// 为什么单独写一个：`URLSession.download(for:)` 这个 async API 拿不到 task 对象，
/// 也就订阅不到 `didWriteData`，大文件下载时界面只能干转圈。
/// 这里自己持有 session + delegate，用 taskIdentifier 把进度回调和 continuation 对上。
final class ProgressDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {

    static let shared = ProgressDownloader()

    private struct Pending {
        let dest: URL
        let progress: ((Double) -> Void)?
        let completion: (Result<URL, Error>) -> Void
    }

    private var session: URLSession!
    private var pending: [Int: Pending] = [:]
    private var contentTypes: [Int: String] = [:]
    private let lock = NSLock()
    /// App 被系统从后台唤起时拿到的回调，全部任务结束后要调一次
    private var backgroundCompletion: (() -> Void)?

    private static let sessionIdentifier = "com.lcs.wtmate.background-download"

    private override init() {
        super.init()
        let cfg = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 1800
        cfg.httpCookieStorage = HTTPCookieStorage.shared
        cfg.httpCookieAcceptPolicy = .always
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.waitsForConnectivity = true
        cfg.httpMaximumConnectionsPerHost = 8
        // 让系统在后台把事件投递回来（App 未被杀死时）
        cfg.sessionSendsLaunchEvents = true
        // 关掉 discretionary，否则系统会挑充电+WiFi 才跑
        cfg.isDiscretionary = false
        session = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
    }

    /// AppDelegate 收到 handleEventsForBackgroundURLSession 时调用
    func attachBackgroundCompletion(_ handler: @escaping () -> Void) {
        backgroundCompletion = handler
        // 访问一次 session 触发系统重连
        _ = session
    }

    // MARK: 对外

    /// 下载到指定路径，完成后回调目标 URL
    func download(_ request: URLRequest,
                  to dest: URL,
                  progress: ((Double) -> Void)? = nil) async throws -> URL {
        try await withCheckedThrowingContinuation { cont in
            let task = session.downloadTask(with: request)

            // 跳转时保留原始请求头（B 站 CDN 校验 Referer）
            lock.lock()
            pending[task.taskIdentifier] = Pending(dest: dest, progress: progress) { result in
                cont.resume(with: result)
            }
            lock.unlock()

            task.resume()
        }
    }

    // MARK: URLSessionDownloadDelegate

    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        lock.lock()
        let cb = pending[downloadTask.taskIdentifier]?.progress
        lock.unlock()
        cb?(min(1.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
    }

    /// 必须在方法返回前把临时文件搬走，否则系统会删掉
    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        lock.lock()
        let item = pending[downloadTask.taskIdentifier]
        let ct = (downloadTask.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")
        if let ct { contentTypes[downloadTask.taskIdentifier] = ct }
        lock.unlock()
        guard let item else { return }

        do {
            try? FileManager.default.removeItem(at: item.dest)
            try FileManager.default.moveItem(at: location, to: item.dest)
        } catch {
            try? FileManager.default.copyItem(at: location, to: item.dest)
        }
    }

    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    didCompleteWithError error: Error?) {
        lock.lock()
        let item = pending.removeValue(forKey: task.taskIdentifier)
        let ct = contentTypes.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
        guard let item else { return }

        if let error {
            item.completion(.failure(error))
            return
        }

        // HTTP 状态码
        if let http = task.response as? HTTPURLResponse,
           !(200...299).contains(http.statusCode) {
            try? FileManager.default.removeItem(at: item.dest)
            item.completion(.failure(DownloadError.badStatus(http.statusCode)))
            return
        }

        let size = (try? FileManager.default.attributesOfItem(atPath: item.dest.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else {
            try? FileManager.default.removeItem(at: item.dest)
            item.completion(.failure(DownloadError.emptyFile))
            return
        }

        // 按 Content-Type 校正扩展名（图床 URL 常无后缀）
        let final = Self.correctExtension(of: item.dest, contentType: ct)

        item.progress?(1.0)
        item.completion(.success(final))
    }

    /// 把 webp/jpeg/heic 等改回真实后缀，否则 PhotoKit 会拒收
    private static func correctExtension(of url: URL, contentType: String?) -> URL {
        guard let ct = contentType?.lowercased() else { return url }
        let ext: String?
        if ct.contains("image/webp") { ext = "webp" }
        else if ct.contains("image/jpeg") || ct.contains("image/jpg") { ext = "jpg" }
        else if ct.contains("image/png") { ext = "png" }
        else if ct.contains("image/heic") || ct.contains("image/heif") { ext = "heic" }
        else if ct.contains("image/gif") { ext = "gif" }
        else if ct.contains("video/mp4") { ext = "mp4" }
        else if ct.contains("video/quicktime") { ext = "mov" }
        else if ct.contains("audio/mpeg") { ext = "mp3" }
        else if ct.contains("audio/mp4") || ct.contains("audio/x-m4a") { ext = "m4a" }
        else { ext = nil }

        guard let ext, ext != url.pathExtension.lowercased() else { return url }

        let target = url.deletingPathExtension().appendingPathExtension(ext)
        do {
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: url, to: target)
            return target
        } catch {
            return url
        }
    }

    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        var req = request
        if let original = task.originalRequest?.allHTTPHeaderFields {
            for (k, v) in original where req.value(forHTTPHeaderField: k) == nil {
                if k.lowercased() == "accept-encoding" { continue }
                req.setValue(v, forHTTPHeaderField: k)
            }
        }
        completionHandler(req)
    }

    /// 后台 session 的全部事件投递完毕，必须调 completionHandler，否则系统会认为 App 卡死
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.backgroundCompletion?()
            self.backgroundCompletion = nil
        }
    }
}
