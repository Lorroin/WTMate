import SwiftUI
import UIKit
import Combine

/// 只有一个职责：把后台 URLSession 的事件交回给下载器
final class AppDelegate: NSObject, UIApplicationDelegate {

    func application(_ application: UIApplication,
                     handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == "com.lcs.wtmate.background-download" else {
            completionHandler()
            return
        }
        ProgressDownloader.shared.attachBackgroundCompletion(completionHandler)
    }
}

@main
struct WTMateApp: App {

    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var state = AppState()

    init() {
        // 上次没续完的分片超过一天就没人会再来要了，启动时清一次
        ChunkStore.purgeExpired()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(state)
                .onOpenURL { url in
                    // 支持 wtmate://parse?url=xxx 从快捷指令直接调起
                    if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
                       let link = comps.queryItems?.first(where: { $0.name == "url" })?.value,
                       !link.isEmpty {
                        state.input = link
                        Task { await state.parse() }
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                    Task { await state.consumeSharedLinks() }
                }
                .task {
                    await state.consumeSharedLinks()
                }
        }
    }
}

enum Theme {
    static let indigo = Color(red: 0.36, green: 0.30, blue: 0.92)
    static let violet = Color(red: 0.58, green: 0.31, blue: 0.95)
    static let pink = Color(red: 0.95, green: 0.35, blue: 0.62)

    static let brand = LinearGradient(
        colors: [indigo, violet, pink],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let soft = LinearGradient(
        colors: [indigo.opacity(0.12), pink.opacity(0.10)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static func platformColor(_ p: MediaPlatform) -> Color {
        switch p {
        case .douyin: return Color(red: 0.14, green: 0.14, blue: 0.18)
        case .kuaishou: return Color(red: 0.98, green: 0.42, blue: 0.13)
        case .xiaohongshu: return Color(red: 0.94, green: 0.20, blue: 0.28)
        case .bilibili: return Color(red: 0.30, green: 0.72, blue: 0.93)
        case .weibo: return Color(red: 0.90, green: 0.28, blue: 0.18)
        case .pipix: return Color(red: 0.20, green: 0.62, blue: 0.52)
        case .xigua: return Color(red: 0.95, green: 0.30, blue: 0.30)
        case .unknown: return Color.gray
        }
    }
}
