import SwiftUI
import AVKit

/// 解析完直接看，不用先存到相册再判断是不是要的那条。
struct AssetPreviewView: View {

    let asset: MediaAsset
    @Environment(\.dismiss) private var dismiss

    @State private var player: AVPlayer?
    @State private var failed = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                if asset.kind == .image || asset.kind == .livePhoto {
                    imageBody
                } else if asset.kind == .audio {
                    audioBody
                } else {
                    videoBody
                }
            }
            .navigationTitle(asset.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(.white)
                }
            }
            .toolbarBackground(.black, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
        }
        .onAppear(perform: setup)
        .onDisappear {
            player?.pause()
            player = nil
        }
        // 用 SwiftUI 的 publisher 而不是 addObserver：
        // addObserver 手动注册后必须 remove，否则每开一次预览就多一个监听器，
        // 而且闭包捕获 View 会让它无法释放。
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime)) { note in
            guard let item = note.object as? AVPlayerItem,
                  let current = player?.currentItem,
                  item === current else { return }
            failed = true
        }
    }

    // MARK: 视频

    private var videoBody: some View {
        Group {
            if failed {
                VStack(spacing: 12) {
                    Image(systemName: "play.slash")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(.white.opacity(0.6))
                    Text("直链无法预览")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text("链接可能已过期，或 CDN 拒绝了带 Referer 的播放请求。直接点保存通常仍能成功。")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.6))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }
            } else if let player {
                VideoPlayer(player: player)
                    .ignoresSafeArea()
                    .onAppear { player.play() }
            } else {
                ProgressView()
                    .tint(.white)
                    // .task 在视图消失时会自动取消，不会像 asyncAfter 那样
                    // 在页面已经关掉之后还去改状态
                    .task {
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        if player == nil, !Task.isCancelled {
                            failed = true
                        }
                    }
            }
        }
    }

    // MARK: 图片

    private var imageBody: some View {
        Group {
            if let cover = asset.coverURL ?? Optional(asset.remoteURL) {
                AsyncImage(url: cover) { phase in
                    switch phase {
                    case .success(let img):
                        img.resizable().aspectRatio(contentMode: .fit)
                    case .failure:
                        placeholder("图片加载失败")
                    default:
                        ProgressView().tint(.white)
                    }
                }
            } else {
                placeholder("没有可预览的图片")
            }
        }
    }

    // MARK: 音频

    private var audioBody: some View {
        VStack(spacing: 14) {
            Image(systemName: "music.note")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.white.opacity(0.8))
            Text(asset.title)
                .font(.headline)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Text("音频不提供预览，保存后可在「文件 → WTMate → Downloads」中找到")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
    }

    private func placeholder(_ text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "photo")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.white.opacity(0.5))
            Text(text)
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.6))
        }
    }

    // MARK: 初始化播放器

    private func setup() {
        guard asset.kind == .video, player == nil else { return }

        // 关键：抖音/B 站的视频流要带 Referer，AVURLAsset 默认不带。
        // AVURLAssetHTTPHeaderFieldsKey 是私有 key，但公开可用且是唯一办法。
        let options: [String: Any] = ["AVURLAssetHTTPHeaderFieldsKey": asset.headers]
        let avAsset = AVURLAsset(url: asset.remoteURL, options: options)
        let item = AVPlayerItem(asset: avAsset)
        let p = AVPlayer(playerItem: item)
        p.actionAtItemEnd = .pause
        player = p
    }
}
