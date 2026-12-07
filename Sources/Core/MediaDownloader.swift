import Foundation
import AVFoundation
import CoreMedia

enum DownloadError: LocalizedError {
    case badStatus(Int)
    case emptyFile
    case mergeFailed(String)
    case writeFailed(String)
    case rangeUnsupported

    var errorDescription: String? {
        switch self {
        case .badStatus(let c):
            return "下载失败：服务器返回 HTTP \(c)"
        case .emptyFile:
            return "下载失败：文件为空"
        case .mergeFailed(let s):
            return "音视频合并失败：\(s)"
        case .writeFailed(let s):
            return "写入失败：\(s)"
        case .rangeUnsupported:
            return "服务器不支持分段下载"
        }
    }
}

// MARK: - 重定向时保留自定义请求头

/// URLSession 在跨域 302 时默认不会再带自定义头（Referer / Cookie）。
/// B 站、抖音的 CDN 都会校验 Referer，丢了就是 403。
/// 每个下载任务挂一个实例，把原始头补回去。
final class RedirectHeaderDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {

    private let headers: [String: String]

    init(headers: [String: String]) {
        self.headers = headers
    }

    /// 用最原始的 completionHandler 版本，而不是 async 桥接版。
    /// 桥接版在部分 iOS 版本上不会回调，completionHandler 版一定生效。
    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        var req = request
        for (k, v) in headers {
            if k.eq("Accept-Encoding") { continue }
            if req.value(forHTTPHeaderField: k) == nil {
                req.setValue(v, forHTTPHeaderField: k)
            }
        }
        completionHandler(req)
    }
}

// MARK: - 下载器

final class MediaDownloader: @unchecked Sendable {

    static let shared = MediaDownloader()

    private enum Config {
        /// 小于这个体积不分片（分片对短文件没收益，反而多花几次握手）
        static let chunkThreshold: Int64 = 6 * 1024 * 1024
        /// 最小分片体积
        static let minChunkSize: Int64 = 2 * 1024 * 1024
        /// 最多并发分片数
        static let maxChunks = 6
        /// 单个文件大小上限，超过就单连接（避免超大文件占满并发的连接数）
        static let maxChunkedSize: Int64 = 4 * 1024 * 1024 * 1024
    }

    private let session: URLSession

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 1800      // 单文件 30 分钟
        cfg.httpMaximumConnectionsPerHost = 8      // 默认 6，抬到 8 让分片真正并发
        cfg.httpCookieStorage = HTTPCookieStorage.shared
        cfg.httpCookieAcceptPolicy = .always
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.waitsForConnectivity = true
        cfg.allowsExpensiveNetworkAccess = true
        cfg.allowsConstrainedNetworkAccess = true
        // 注意：不要设 httpAdditionalHeaders 里的 Accept-Encoding
        session = URLSession(configuration: cfg)
    }

    // MARK: 目录

    var downloadsDirectory: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Downloads", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    // MARK: 对外入口

    /// 下载一条资源。带 DASH 音轨的会并行下载后用无损封装合并。
    func download(_ asset: MediaAsset) async throws -> URL {
        if let audioRemote = asset.audioURL {
            // 视频与音频并行下载
            async let videoTask = fetch(asset.remoteURL,
                                        headers: asset.headers,
                                        filename: asset.safeFileName)
            async let audioTask = fetch(audioRemote,
                                        headers: asset.headers,
                                        filename: "audio-\(asset.id.uuidString.prefix(8)).m4a")

            let (videoLocal, audioLocal) = try await (videoTask, audioTask)

            let output = downloadsDirectory.appendingPathComponent("mux-" + asset.safeFileName)
            do {
                try await AudioVideoMerger.merge(video: videoLocal, audio: audioLocal, to: output)
                try? FileManager.default.removeItem(at: videoLocal)
                try? FileManager.default.removeItem(at: audioLocal)
                return output
            } catch {
                // 合并失败时保留两个源文件，让用户至少不丢数据
                throw DownloadError.mergeFailed(
                    "\(error.localizedDescription)。原始文件已保留：\(videoLocal.lastPathComponent) / \(audioLocal.lastPathComponent)"
                )
            }
        }

        return try await fetch(asset.remoteURL, headers: asset.headers, filename: asset.safeFileName)
    }

    /// 下载纯数据（图片等），不做任何解码，原样落盘
    func fetchRaw(_ url: URL, headers: [String: String], filename: String) async throws -> URL {
        try await fetch(url, headers: headers, filename: filename)
    }

    // MARK: 单文件下载

    private func fetch(_ url: URL, headers: [String: String], filename: String) async throws -> URL {
        let dest = uniqueDestination(for: filename)

        // 探测：支持 Range 且体积够大就走分片并发
        if let probe = await probe(url, headers: headers),
           probe.supportsRange,
           probe.size >= Config.chunkThreshold,
           probe.size <= Config.maxChunkedSize {
            do {
                try await downloadChunked(url, headers: headers, size: probe.size, to: dest)
                return dest
            } catch {
                // 分片任何一步失败 → 清掉半成品，退回单连接
                try? FileManager.default.removeItem(at: dest)
            }
        }

        return try await downloadSingle(url, headers: headers, to: dest)
    }

    // MARK: 按 Content-Type 校正扩展名

    /// 很多图床 URL 没有后缀（小红书 `...!nd_dft_wlteh_webp_3`），
    /// 若把 webp 存成 .jpg/.mp4，PhotoKit 会直接拒收。这里按响应头改回真实类型。
    private static func extensionForContentType(_ contentType: String?) -> String? {
        guard let ct = contentType?.lowercased() else { return nil }
        if ct.contains("image/webp") { return "webp" }
        if ct.contains("image/jpeg") || ct.contains("image/jpg") { return "jpg" }
        if ct.contains("image/png") { return "png" }
        if ct.contains("image/heic") || ct.contains("image/heif") { return "heic" }
        if ct.contains("image/gif") { return "gif" }
        if ct.contains("video/mp4") { return "mp4" }
        if ct.contains("video/quicktime") { return "mov" }
        if ct.contains("audio/mpeg") { return "mp3" }
        if ct.contains("audio/mp4") || ct.contains("audio/x-m4a") { return "m4a" }
        return nil
    }

    // MARK: 探测体积 / Range 支持

    private struct Probe {
        let size: Int64
        let supportsRange: Bool
    }

    private func probe(_ url: URL, headers: [String: String]) async -> Probe? {
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.httpMethod = "HEAD"
        req.setValue(UA.iphone, forHTTPHeaderField: "User-Agent")
        for (k, v) in headers where !k.eq("Accept-Encoding") {
            req.setValue(v, forHTTPHeaderField: k)
        }

        guard let (_, resp) = try? await session.data(for: req, delegate: RedirectHeaderDelegate(headers: headers)),
              let http = resp as? HTTPURLResponse,
              http.statusCode == 200 else {
            return nil
        }

        var size = http.expectedContentLength
        if size <= 0, let cl = http.value(forHTTPHeaderField: "Content-Length"), let n = Int64(cl) {
            size = n
        }
        guard size > 0 else { return nil }

        let acceptRanges = (http.value(forHTTPHeaderField: "Accept-Ranges") ?? "").lowercased()
        return Probe(size: size, supportsRange: acceptRanges.contains("bytes"))
    }

    // MARK: 单连接下载

    @discardableResult
    private func downloadSingle(_ url: URL, headers: [String: String], to dest: URL) async throws -> URL {
        var req = URLRequest(url: url)
        req.setValue(UA.iphone, forHTTPHeaderField: "User-Agent")
        for (k, v) in headers where !k.eq("Accept-Encoding") {
            req.setValue(v, forHTTPHeaderField: k)
        }

        let (tmp, resp) = try await session.download(for: req,
                                                     delegate: RedirectHeaderDelegate(headers: headers))
        guard let http = resp as? HTTPURLResponse else {
            throw DownloadError.badStatus(-1)
        }
        guard (200...299).contains(http.statusCode) else {
            throw DownloadError.badStatus(http.statusCode)
        }
        return try moveInto(tmp,
                            to: dest,
                            contentType: http.value(forHTTPHeaderField: "Content-Type"))
    }

    // MARK: 分片并发下载

    private func downloadChunked(_ url: URL,
                                 headers: [String: String],
                                 size: Int64,
                                 to dest: URL) async throws {
        var count = Int(size / Config.minChunkSize)
        count = min(max(count, 2), Config.maxChunks)
        let chunk = size / Int64(count)

        let parts: [(Int, URL)] = try await withThrowingTaskGroup(of: (Int, URL).self) { group in
            for i in 0..<count {
                let start = Int64(i) * chunk
                let end = (i == count - 1) ? (size - 1) : (start + chunk - 1)
                group.addTask { [self] in
                    let file = try await downloadRange(url, headers: headers, start: start, end: end)
                    return (i, file)
                }
            }

            var acc: [(Int, URL)] = []
            do {
                for try await item in group { acc.append(item) }
            } catch {
                for (_, f) in acc { try? FileManager.default.removeItem(at: f) }
                throw error
            }
            return acc.sorted { $0.0 < $1.0 }
        }

        defer {
            for (_, f) in parts { try? FileManager.default.removeItem(at: f) }
        }

        try? FileManager.default.removeItem(at: dest)
        guard FileManager.default.createFile(atPath: dest.path, contents: nil) else {
            throw DownloadError.writeFailed("无法创建目标文件")
        }

        let out = try FileHandle(forWritingTo: dest)
        do {
            for (_, f) in parts {
                let input = try FileHandle(forReadingFrom: f)
                while true {
                    guard let data = try input.read(upToCount: 1 << 20), !data.isEmpty else { break }
                    try out.write(contentsOf: data)
                }
                try? input.close()
            }
            try out.close()
        } catch {
            try? out.close()
            try? FileManager.default.removeItem(at: dest)
            throw DownloadError.writeFailed(error.localizedDescription)
        }

        let written = (try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard written == size else {
            try? FileManager.default.removeItem(at: dest)
            throw DownloadError.writeFailed("分片拼接不完整：\(written)/\(size)")
        }
    }

    private func downloadRange(_ url: URL,
                               headers: [String: String],
                               start: Int64,
                               end: Int64) async throws -> URL {
        var req = URLRequest(url: url, timeoutInterval: 120)
        req.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
        req.setValue(UA.iphone, forHTTPHeaderField: "User-Agent")
        for (k, v) in headers where !k.eq("Accept-Encoding") {
            req.setValue(v, forHTTPHeaderField: k)
        }

        let (tmp, resp) = try await session.download(for: req,
                                                     delegate: RedirectHeaderDelegate(headers: headers))
        guard let http = resp as? HTTPURLResponse else {
            throw DownloadError.badStatus(-1)
        }
        // 206 = 分段正确；200 = 服务器忽略了 Range，把整个文件都发过来了
        guard http.statusCode == 206 else {
            try? FileManager.default.removeItem(at: tmp)
            throw DownloadError.rangeUnsupported
        }

        let part = FileManager.default.temporaryDirectory
            .appendingPathComponent("wtmate-part-\(UUID().uuidString)")
        try? FileManager.default.removeItem(at: part)
        try FileManager.default.moveItem(at: tmp, to: part)
        return part
    }

    // MARK: 落盘

    @discardableResult
    private func moveInto(_ tmp: URL, to dest: URL, contentType: String?) throws -> URL {
        var final = dest
        if let ext = Self.extensionForContentType(contentType),
           ext != dest.pathExtension.lowercased() {
            final = dest.deletingPathExtension().appendingPathExtension(ext)
        }

        try? FileManager.default.removeItem(at: final)
        do {
            try FileManager.default.moveItem(at: tmp, to: final)
        } catch {
            try FileManager.default.copyItem(at: tmp, to: final)
            try? FileManager.default.removeItem(at: tmp)
        }

        let size = (try? FileManager.default.attributesOfItem(atPath: final.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else {
            try? FileManager.default.removeItem(at: final)
            throw DownloadError.emptyFile
        }
        return final
    }

    private func uniqueDestination(for filename: String) -> URL {
        var dest = downloadsDirectory.appendingPathComponent(filename)
        guard FileManager.default.fileExists(atPath: dest.path) else { return dest }

        let base = (filename as NSString).deletingPathExtension
        let ext = (filename as NSString).pathExtension
        var i = 1
        while FileManager.default.fileExists(atPath: dest.path) {
            dest = downloadsDirectory.appendingPathComponent("\(base)-\(i).\(ext)")
            i += 1
        }
        return dest
    }

    // MARK: 清理

    func clearDownloads() {
        let fm = FileManager.default
        if let files = try? fm.contentsOfDirectory(at: downloadsDirectory, includingPropertiesForKeys: nil) {
            for f in files { try? fm.removeItem(at: f) }
        }
    }

    var downloadsSizeBytes: Int {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: downloadsDirectory,
                                                      includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        var total = 0
        for f in files {
            if let size = try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += size
            }
        }
        return total
    }
}

// MARK: - 音视频无损封装

enum AudioVideoMerger {

    /// 无损合并：只用 AVMutableComposition 把两条轨道装进一个新容器，
    /// 使用 AVAssetExportPresetPassthrough **不重新编码**，画质/码率与源文件完全一致。
    static func merge(video: URL, audio: URL, to output: URL) async throws {
        let composition = AVMutableComposition()
        let vAsset = AVURLAsset(url: video, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let aAsset = AVURLAsset(url: audio)

        let vDuration = try await vAsset.load(.duration)
        let aDuration = try await aAsset.load(.duration)

        let vTracks = try await vAsset.loadTracks(withMediaType: .video)
        guard let vTrack = vTracks.first else {
            throw DownloadError.mergeFailed("源文件没有视频轨道")
        }
        guard let compV = composition.addMutableTrack(withMediaType: .video,
                                                      preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw DownloadError.mergeFailed("无法创建视频轨道")
        }
        try compV.insertTimeRange(CMTimeRange(start: .zero, duration: vDuration), of: vTrack, at: .zero)
        if let transform = try? await vTrack.load(.preferredTransform) {
            compV.preferredTransform = transform
        }

        let aTracks = try await aAsset.loadTracks(withMediaType: .audio)
        if let aTrack = aTracks.first,
           let compA = composition.addMutableTrack(withMediaType: .audio,
                                                   preferredTrackID: kCMPersistentTrackID_Invalid) {
            let useDuration = CMTimeCompare(aDuration, vDuration) < 0 ? aDuration : vDuration
            try compA.insertTimeRange(CMTimeRange(start: .zero, duration: useDuration), of: aTrack, at: .zero)
        }

        try? FileManager.default.removeItem(at: output)

        // ★ 关键：Passthrough = 直接封装，零转码，画质与源码流一致
        guard let export = AVAssetExportSession(asset: composition,
                                                presetName: AVAssetExportPresetPassthrough) else {
            throw DownloadError.mergeFailed("无法创建导出会话")
        }
        export.outputURL = output
        export.outputFileType = .mp4
        export.shouldOptimizeForNetworkUse = true

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            export.exportAsynchronously {
                cont.resume()
            }
        }

        guard export.status == .completed else {
            let reason = export.error?.localizedDescription ?? "导出中断（状态 \(export.status.rawValue)）"
            try? FileManager.default.removeItem(at: output)
            throw DownloadError.mergeFailed(reason)
        }
    }
}
