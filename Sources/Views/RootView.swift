import SwiftUI
import UIKit

struct RootView: View {

    @EnvironmentObject private var state: AppState

    var body: some View {
        TabView(selection: $state.selectedTab) {
            HomeView()
                .tabItem {
                    Label("解析", systemImage: "arrow.down.circle.fill")
                }
                .tag(0)

            HistoryView()
                .tabItem {
                    Label("历史", systemImage: "clock.arrow.circlepath")
                }
                .tag(1)

            SettingsView()
                .tabItem {
                    Label("设置", systemImage: "gearshape.fill")
                }
                .tag(2)
        }
        .tint(Theme.indigo)
        .fullScreenCover(item: $state.previewAsset) { asset in
            AssetPreviewView(asset: asset)
        }
        .alert("需要相册权限", isPresented: $state.showPermissionAlert) {
            Button("去设置") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("WTMate 需要「添加照片」权限才能把视频写进相册。请在设置里打开后重试。")
        }
        .overlay(alignment: .top) {
            if let toast = state.toast {
                ToastView(message: toast)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(9)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: state.toast)
    }
}

// MARK: - Toast

struct ToastView: View {
    let message: ToastMessage

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: message.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(message.isError ? .orange : .green)
            Text(message.text)
                .font(.subheadline)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color(uiColor: .separator).opacity(0.6), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        .padding(.horizontal, 24)
    }
}

// MARK: - 通用组件

struct SectionCard<Content: View>: View {
    let title: String?
    let systemImage: String?
    let content: Content

    init(title: String? = nil, systemImage: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                HStack(spacing: 6) {
                    if let systemImage {
                        Image(systemName: systemImage)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.indigo)
                    }
                    Text(title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color(uiColor: .separator).opacity(0.45), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.04), radius: 10, y: 3)
    }
}

struct PlatformBadge: View {
    let platform: MediaPlatform
    var compact: Bool = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: platform.symbolName)
                .font(.caption.weight(.bold))
            if !compact {
                Text(platform.displayName)
                    .font(.caption.weight(.medium))
            }
        }
        .foregroundStyle(Theme.platformColor(platform))
        .padding(.horizontal, compact ? 8 : 11)
        .padding(.vertical, 6)
        .background(Theme.platformColor(platform).opacity(0.12), in: Capsule())
    }
}
