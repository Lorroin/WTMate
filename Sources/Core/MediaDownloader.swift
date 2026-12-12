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
            switch c {
            case 403:
                return "下载被 CDN 拒绝（403）：直链通常 1–2 小时就过期，重新解析一次即可"
            case 404:
                return "下载失败（404）：资源已被删除或直链失效，重新解析一次"
            case 429:
                return "下载被限流（429）：等几十秒再点保存"
            case 500...599:
                return "源站错误（\(c)）：稍后重试"
            default:
                return "下载失败：服务器返回 HTTP \(c)"
            }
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
    /// progress 回调在 0…1 之间，分片下载时按片数推进。
    /// 实况照片：主图和配套 MOV 一起下。
    ///
    /// 两个都必须落到本地才能交给 PhotoKit 配对 —— 只下到一半就调用
    /// addResource(.pairedVideo) 会让系统把它降级成普通照片。
    func downloadLivePhoto(_ asset: MediaAsset,
                           progress: ((Double) -> Void)? = nil) async throws -> (photo: URL, video: URL) {
        guard let videoRemote = asset.pairedVideoURL else {
            throw DownloadError.writeFailed("实况照片缺少配套视频地址")
        }

        let photoName = asset.safeFileName
        let videoName = "live-" + asset.id.uuidString.prefix(8) + ".mov"

        // 进度只由视频那一路驱动。
        // 图和视频是并发下的，两边都调 progress 会让进度条来回跳
        // （图到 30%、视频到 80%，又跳回 35%），看起来像卡住了。
        // 图片通常就几 MB，先给一个 0.3 的台阶即可。
        progress?(0.3)

        async let photoTask = fetch(asset.remoteURL,
                                    headers: asset.headers,
                                    filename: photoName,
                                    progress: nil)
        async let videoTask = fetch(videoRemote,
                                    headers: asset.headers,
                                    filename: videoName,
                                    progress: { p in progress?(0.3 + p * 0.7) })

        let photoLocal: URL
        do {
            photoLocal = try await photoTask
        } catch {
            if let leftover = try? await videoTask {
                try? FileManager.default.removeItem(at: leftover)
            }
            throw error
        }

        let videoLocal: URL
        do {
            videoLocal = try await videoTask
        } catch {
            try? FileManager.default.removeItem(at: photoLocal)
            throw error
        }

        progress?(1.0)
        return (photoLocal, videoLocal)
    }

    func download(_ asset: MediaAsset,
                  progress: ((Double) -> Void)? = nil) async throws -> URL {
        if let audioRemote = asset.audioURL {
            // 视频为主，进度先按视频算，合并阶段固定停在 0.95
            async let videoTask = fetch(asset.remoteURL,
                                        headers: asset.headers,
                                        filename: asset.safeFileName,
                                        progress: { p in progress?(p * 0.9) })
            async let audioTask = fetch(audioRemote,
                                        headers: asset.headers,
                                        filename: "audio-\(asset.id.uuidString.prefix(8)).m4a",
                                        progress: nil)

            // 分开 await，谁先失败就先把已经落盘的另一个删掉。
            // 直接 `try await (videoTask, audioTask)` 的话，视频失败时
            // 音频已经写进 Downloads 却没人管，白白占空间。
            let videoLocal: URL
            do {
                videoLocal = try await videoTask
            } catch {
                // 等音频那一路收尾，拿到结果后立刻清掉
                if let leftover = try? await audioTask {
                    try? FileManager.default.removeItem(at: leftover)
                }
                throw error
            }

            let audioLocal: URL
            do {
                audioLocal = try await audioTask
            } catch {
                try? FileManager.default.removeItem(at: videoLocal)
                throw error
            }

            let output = downloadsDirectory.appendingPathComponent("mux-" + asset.safeFileName)
            do {
                progress?(0.95)
                try await AudioVideoMerger.merge(video: videoLocal, audio: audioLocal, to: output)
                try? FileManager.default.removeItem(at: videoLocal)
                try? FileManager.default.removeItem(at: audioLocal)
                progress?(1.0)
                return output
            } catch {
                // 合并失败时保留两个源文件，让用户至少不丢数据
                throw DownloadError.mergeFailed(
                    "\(error.localizedDescription)。原始文件已保留：\(videoLocal.lastPathComponent) / \(audioLocal.lastPathComponent)"
                )
            }
        }

        return try await fetch(asset.remoteURL,
                               headers: asset.headers,
                               filename: asset.safeFileName,
                               progress: progress)
    }

    // MARK: 单文件下载

    private func fetch(_ url: URL,
                       headers: [String: String],
                       filename: String,
                       progress: ((Double) -> Void)? = nil) async throws -> URL {
        let dest = uniqueDestination(for: filename)

        // 探测：支持 Range 且体积够大就走分片并发
        if let probe = await probe(url, headers: headers),
           probe.supportsRange,
           probe.size >= Config.chunkThreshold,
           probe.size <= Config.maxChunkedSize {
            do {
                try await downloadChunked(url, headers: headers, size: probe.size, to: dest, progress: progress)
                return dest
            } catch {
                // 分片失败 → 清掉半成品目标文件，退回单连接重下。
                // 已完成的分片故意不删：它们靠大小校验判定有效性，
                // 下次下同一资源能直接复用；坏片则会被判无效重下，
                // 残留的垃圾由 ChunkStore.purge 在启动时清掉（48 小时过期 + 1GB 上限）。
                try? FileManager.default.removeItem(at: dest)
            }
        }

        return try await downloadSingle(url, headers: headers, to: dest, progress: progress)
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
    private func downloadSingle(_ url: URL,
                                headers: [String: String],
                                to dest: URL,
                                progress: ((Double) -> Void)? = nil) async throws -> URL {
        var req = URLRequest(url: url)
        req.setValue(UA.iphone, forHTTPHeaderField: "User-Agent")
        for (k, v) in headers where !k.eq("Accept-Encoding") {
            req.setValue(v, forHTTPHeaderField: k)
        }

        // 走带进度的下载器；它内部已经处理了跨域 302 的请求头保留
        do {
            return try await ProgressDownloader.shared.download(req, to: dest, progress: progress)
        } catch let e as DownloadError {
            // 403/429 属于直链时效问题，重试一次通常没用，直接报给用户
            switch e {
            case .badStatus(let code) where code == 403 || code == 429 || code == 404:
                throw e
            default:
                break
            }
            // 其它错误重试一次（网络抖动）
            try? FileManager.default.removeItem(at: dest)
            return try await ProgressDownloader.shared.download(req, to: dest, progress: progress)
        } catch {
            // 网络层错误，重试一次
            try? FileManager.default.removeItem(at: dest)
            return try await ProgressDownloader.shared.download(req, to: dest, progress: progress)
        }
    }

    // MARK: 分片并发下载

    private func downloadChunked(_ url: URL,
                                 headers: [String: String],
                                 size: Int64,
                                 to dest: URL,
                                 progress: ((Double) -> Void)? = nil) async throws {
        var count = Int(size / Config.minChunkSize)
        count = min(max(count, 2), Config.maxChunks)
        let chunk = size / Int64(count)

        let storeKey = ChunkStore.key(for: url, size: size)

        // 先看哪些片已经在磁盘上，只下缺的
        var ready: [Int: URL] = [:]
        var pending: [(index: Int, start: Int64, end: Int64)] = []

        for i in 0..<count {
            let start = Int64(i) * chunk
            let end = (i == count - 1) ? (size - 1) : (start + chunk - 1)
            let expected = end - start + 1
            let target = ChunkStore.file(key: storeKey, index: i)

            if ChunkStore.isValid(target, expected: expected) {
                ready[i] = target
            } else {
                pending.append((i, start, end))
            }
        }

        let resumed = ready.count
        if resumed > 0 {
            // 已完成的那部分直接计入进度，用户看到的是「从 60% 继续」
            progress?(Double(resumed) / Double(count) * 0.9)
        }

        if !pending.isEmpty {
            try await withThrowingTaskGroup(of: (Int, URL).self) { group in
                for item in pending {
                    group.addTask { [self] in
                        let target = ChunkStore.file(key: storeKey, index: item.index)
                        let file = try await downloadRange(url,
                                                           headers: headers,
                                                           start: item.start,
                                                           end: item.end,
                                                           destination: target)
                        return (item.index, file)
                    }
                }

                do {
                    for try await (index, file) in group {
                        ready[index] = file
                        progress?(Double(ready.count) / Double(count) * 0.9)
                    }
                } catch {
                    // 失败的分片留着，下次还能续；只清掉这一轮新下坏的文件由上层负责
                    throw error
                }
            }
        }

        guard ready.count == count else {
            throw DownloadError.writeFailed("分片不全（\(ready.count)/\(count)）")
        }

        let ordered = (0..<count).compactMap { ready[$0] }

        try? FileManager.default.removeItem(at: dest)
        guard FileManager.default.createFile(atPath: dest.path, contents: nil) else {
            throw DownloadError.writeFailed("无法创建目标文件")
        }

        let out = try FileHandle(forWritingTo: dest)
        do {
            for f in ordered {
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

        // 拼接成功才清分片。失败的话留着，下次接着续
        ChunkStore.removeAll(key: storeKey)
        progress?(1.0)

        let written = (try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard written == size else {
            try? FileManager.default.removeItem(at: dest)
            throw DownloadError.writeFailed("分片拼接不完整：\(written)/\(size)")
        }
    }

    private func downloadRange(_ url: URL,
                               headers: [String: String],
                               start: Int64,
                               end: Int64,
                               destination: URL) async throws -> URL {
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

        // 直接落到最终分片位置，中途失败也留下已下好的数据
        try? FileManager.default.removeItem(at: destination)
        do {
            try FileManager.default.moveItem(at: tmp, to: destination)
        } catch {
            try? FileManager.default.copyItem(at: tmp, to: destination)
        }
        return destination
    }

    // MARK: 落盘

    private func uniqueDestination(for filename: String) -> URL {
        var dest = downloadsDirectory.appendingPathComponent(filename)
        guard FileManager.default.fileExists(atPath: dest.path) else { return dest }

        let base = (filename as NSString).deletingPathExtension
        let ext = (filename as NSString).pathExtension
        var i = 1
        while FileManager.default.fileExists(atPath: dest.path) {
            // 没扩展名时不要拼出 "name-1." 这种结尾带点的怪名字
            let name = ext.isEmpty ? "\(base)-\(i)" : "\(base)-\(i).\(ext)"
            dest = downloadsDirectory.appendingPathComponent(name)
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
        // 分片和成品占的是同一份空间预算。
        // 只清 Downloads 的话，用户点完「清空」以为释放了，Caches 里其实还压着一堆 .part
        ChunkStore.clearAll()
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

        // 导出本身没有超时机制，卡住就会一直挂在这里，
        // 调用方（保存按钮）永远停在「保存中」。用看门狗兜底。
        let watchdog = Task {
            try? await Task.sleep(nanoseconds: 120_000_000_000)   // 2 分钟
            if export.status == .exporting || export.status == .waiting {
                export.cancelExport()
            }
        }
        defer { watchdog.cancel() }

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            export.exportAsynchronously {
                cont.resume()
            }
        }

        if export.status == .cancelled {
            try? FileManager.default.removeItem(at: output)
            throw DownloadError.mergeFailed("合并超时（超过 2 分钟），已中断。可以重试一次")
        }

        guard export.status == .completed else {
            let reason = export.error?.localizedDescription ?? "导出中断（状态 \(export.status.rawValue)）"
            try? FileManager.default.removeItem(at: output)
            throw DownloadError.mergeFailed(reason)
        }
    }
}
