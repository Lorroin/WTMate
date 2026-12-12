import SwiftUI
import UIKit

struct SettingsView: View {

    @EnvironmentObject private var state: AppState
    @ObservedObject private var settings = AppSettings.shared

    @State private var storageText: String = "计算中…"
    @State private var showClearConfirm = false
    @State private var showHelp = false
    @State private var showBatchTip = false
    @State private var ruleCount: Int = 0
    @State private var sampleCount: Int = 0

    var body: some View {
        NavigationStack {
            Form {
                endpointSection
                behaviorSection
                toolsSection
                storageSection
                platformSection
                helpSection
                aboutSection
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                refreshStorage()
                ruleCount = RulesStore.shared.rules.count
                sampleCount = FailureRecorder.list().count
            }
            .confirmationDialog("清空已下载的临时文件？", isPresented: $showClearConfirm, titleVisibility: .visible) {
                Button("清空", role: .destructive) {
                    MediaDownloader.shared.clearDownloads()
                    refreshStorage()
                    state.showToast("已清空下载目录")
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("只删除 App 沙盒内的文件，相册里已保存的内容不受影响。")
            }
        }
    }

    // MARK: - 规则与调试

    private var toolsSection: some View {
        Section {
            NavigationLink {
                RulesView()
            } label: {
                HStack {
                    Label("解析规则", systemImage: "list.bullet.rectangle")
                    Spacer()
                    Text("\(ruleCount) 条")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            NavigationLink {
                FailureSamplesView()
            } label: {
                HStack {
                    Label("失败样本", systemImage: "exclamationmark.bubble")
                    Spacer()
                    Text("\(sampleCount) 条")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("规则与调试")
        } footer: {
            Text("平台接口改版时，改规则 JSON 就能修，不用发新版；失败样本里存着当时的页面片段，能直接看出是哪一层空了。")
        }
    }

    // MARK: - 兜底接口

    private var endpointSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                TextField("https://your-api.com/parse?url={url}", text: $settings.endpoint)
                    .font(.system(.footnote, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)

                if !settings.endpoint.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(.green)
                        Text("已启用兜底接口")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("聚合解析接口（可选）")
        } footer: {
            Text("原站接口改版导致解析失败时，会把这个地址当作兜底。支持 `{url}` 占位符，例如 `https://api.xxx.com/parse?url={url}`；不写占位符时会自动追加 `?url=`。留空则只用内置解析器。")
        }
    }

    // MARK: - 行为

    private var behaviorSection: some View {
        Section {
            Toggle(isOn: $settings.autoSave) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("解析后自动保存")
                    Text("一次存完整个作品的所有资源")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .tint(Theme.indigo)

            Toggle(isOn: $settings.autoParseClipboard) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("自动解析剪贴板")
                    Text("复制链接后切回 App 自动开始解析。关掉之后，从分享面板进来的链接仍然会解析。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .tint(Theme.indigo)

            Toggle(isOn: $settings.deleteAfterSave) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("保存后清理本地副本")
                    Text("写进相册后删掉 Downloads 里的文件，避免长期占空间。音频不删，因为要靠「文件」导出去。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .tint(Theme.indigo)
        } header: {
            Text("行为")
        }
    }

    // MARK: - 存储

    private var storageSection: some View {
        Section {
            HStack {
                Text("已用空间")
                Spacer()
                Text(storageText)
                    .foregroundStyle(.secondary)
                    .font(.system(.subheadline, design: .monospaced))
            }
            Button(role: .destructive) {
                showClearConfirm = true
            } label: {
                Text("清空下载目录")
            }
            Button {
                state.history.clear()
                state.showToast("已清空历史记录")
            } label: {
                Text("清空解析历史（\(state.history.records.count) 条）")
            }

            Button {
                ParseCache.shared.clear()
                state.showToast("已清空解析缓存")
            } label: {
                Text("清空解析缓存（\(ParseCache.shared.count) 条）")
            }
        } header: {
            Text("存储")
        } footer: {
            Text("下载的文件会同时保留在「文件 → 我的 iPhone → WTMate → Downloads」，可在系统文件 App 里导出或转移到电脑。")
        }
    }

    // MARK: - 平台

    private var platformSection: some View {
        Section {
            ForEach(MediaPlatform.allCases.filter { $0 != .unknown }) { p in
                HStack(spacing: 10) {
                    Image(systemName: p.symbolName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.platformColor(p))
                        .frame(width: 22)
                    Text(p.displayName)
                        .font(.subheadline)
                    Spacer()
                    Text(capability(for: p))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("支持的平台")
        } footer: {
            Text("B 站高清采用 DASH 分离流，下载后会在本机自动合并音轨；720P 及以下直接取已合并的 mp4。")
        }
    }

    private func capability(for p: MediaPlatform) -> String {
        switch p {
        case .douyin: return "视频 / 图集 / BGM"
        case .kuaishou: return "视频 / 图集"
        case .xiaohongshu: return "视频 / 图文"
        case .bilibili: return "视频 / 分P"
        case .weibo: return "视频"
        case .pipix: return "视频 / 图集"
        case .xigua: return "视频"
        case .unknown: return ""
        }
    }

    // MARK: - 帮助

    private var helpSection: some View {
        Section {
            Button {
                showHelp = true
            } label: {
                Label("怎么从 App 里直接分享过来", systemImage: "questionmark.circle")
            }
            .sheet(isPresented: $showHelp) {
                HelpSheet()
            }

            // 原来这里链到 https://www.icloud.com/shortcuts ——
            // 那是快捷指令库首页，不是可导入的指令，点了只会提示「导入失败」。
            // 批量解析本来就在 App 里，直接把用法说清楚比甩个外链有用。
            Button {
                showBatchTip = true
            } label: {
                Label("怎么一次贴多条链接", systemImage: "list.bullet.rectangle")
            }
            .alert("批量解析", isPresented: $showBatchTip) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text("把多条分享链接一次性粘进输入框，每行一条。点「解析」会逐条处理、按资源地址自动去重，最后合并成一个结果。哪条失败会单独列出来，可以单条重试。\n\n在抖音等 App 里点「分享 → 无痕下载」也能直接跳过来。")
            }
        } header: {
            Text("使用提示")
        }
    }

    // MARK: - 关于

    private var aboutSection: some View {
        Section {
            HStack {
                Text("版本")
                Spacer()
                Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Text("Bundle ID")
                Spacer()
                Text(Bundle.main.bundleIdentifier ?? "-")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("关于")
        } footer: {
            Text("本工具只读取公开分享链接里已存在的媒体地址，不解析私密、付费或需要登录的内容。请自行确认下载内容的授权情况。")
        }
    }

    private func refreshStorage() {
        let bytes = MediaDownloader.shared.downloadsSizeBytes
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.countStyle = .file
        storageText = formatter.string(fromByteCount: Int64(bytes))

        // 分片单独算一份：它们藏在 Caches 里，用户平时看不到，但确实占空间
        let chunks = ChunkStore.totalBytes
        if chunks > 0 {
            storageText += "（另有分片缓存 " + formatter.string(fromByteCount: chunks) + "）"
        }
    }
}

// MARK: - 帮助页

struct HelpSheet: View {

    @Environment(\.dismiss) private var dismiss

    private let steps: [(String, String)] = [
        ("在抖音里点「分享 → 复制链接」", "快手、小红书、B站、微博都是同样的操作"),
        ("回到本 App，点输入框下方的「粘贴」", "整段分享文案都可以，会自动抽出链接"),
        ("点「开始解析」", "视频、图集、BGM 会一起列出来"),
        ("点右侧下载按钮，或「全部保存」", "视频和图片直接进相册，音频留在文件 App"),
        ("（推荐）在分享面板里直接选本 App", "开启「分享扩展」后，从抖音分享时能直接跳转过来")
    ]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(steps.enumerated()), id: \.offset) { pair in
                        HStack(alignment: .top, spacing: 12) {
                            Text("\(pair.offset + 1)")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 22, height: 22)
                                .background(Theme.indigo, in: Circle())
                            VStack(alignment: .leading, spacing: 3) {
                                Text(pair.element.0)
                                    .font(.subheadline.weight(.medium))
                                Text(pair.element.1)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                Section {
                    Text("开启分享扩展：设置 → 通用 → 键盘与输入 → 分享面板，或者在分享菜单里滑到底点「更多」把「无痕下载」打开。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("使用说明")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
