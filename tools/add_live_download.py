import sys, os
sys.stdout.reconfigure(encoding='utf-8')
root = sys.argv[1]
p = os.path.join(root, 'Sources', 'Core', 'MediaDownloader.swift')
t = open(p, encoding='utf-8').read()

marker = """    func download(_ asset: MediaAsset,
                  progress: ((Double) -> Void)? = nil) async throws -> URL {"""

live = """    /// 实况照片：主图和配套 MOV 一起下。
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

        async let photoTask = fetch(asset.remoteURL,
                                    headers: asset.headers,
                                    filename: photoName,
                                    progress: { p in progress?(p * 0.6) })
        async let videoTask = fetch(videoRemote,
                                    headers: asset.headers,
                                    filename: videoName,
                                    progress: { p in progress?(0.6 + p * 0.4) })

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

"""

if 'downloadLivePhoto' in t:
    print('  已存在，跳过')
else:
    if marker not in t:
        print('  X 未找到插入点')
    else:
        t = t.replace(marker, live + marker, 1)
        open(p, 'w', encoding='utf-8', newline='').write(t)
        print('  已插入 downloadLivePhoto')
        print('  出现 %d 次' % t.count('downloadLivePhoto'))
