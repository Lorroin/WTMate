import SwiftUI
import UIKit

struct HomeView: View {

    @EnvironmentObject private var state: AppState
    @FocusState private var inputFocused: Bool

    private var canParse: Bool {
        !state.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !state.isParsing
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    heroCard
                    inputCard
                    actionRow
                    platformStrip

                    if state.isParsing { parsingCard }
                    if let error = state.errorMessage { errorCard(error) }
                    if let result = state.result { ResultSection(result: result) }

                    footer
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 40)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("无痕下载")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        state.reset()
                        inputFocused = false
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                    }
                    .disabled(state.input.isEmpty && state.result == nil)
                }
                ToolbarItem(placement: .keyboard) {
                    HStack {
                        Spacer()
                        Button("完成") { inputFocused = false }
                    }
                }
            }
        }
    }

    // MARK: - 顶部品牌卡

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(.white.opacity(0.18))
                        .frame(width: 44, height: 44)
                    Image(systemName: "arrow.down.to.line.compact")
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("原画质 · 无水印")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                    Text("粘贴分享链接，一键存到相册")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.82))
                }
                Spacer()
            }

            HStack(spacing: 8) {
                metricPill(icon: "video.fill", text: "视频 / 图集 / 音频")
                metricPill(icon: "bolt.fill", text: "7 大平台")
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.brand, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: Theme.indigo.opacity(0.28), radius: 16, y: 8)
    }

    private func metricPill(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 9, weight: .bold))
            Text(text).font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(.white.opacity(0.95))
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(.white.opacity(0.16), in: Capsule())
    }

    // MARK: - 输入卡

    private var inputCard: some View {
        SectionCard(title: "分享链接", systemImage: "link") {
            ZStack(alignment: .topLeading) {
                if state.input.isEmpty {
                    Text("粘贴抖音 / 快手 / 小红书 / B站 / 微博 / 皮皮虾 / 西瓜视频的分享文案…")
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                        .padding(.top, 8)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
                TextField("", text: $state.input, axis: .vertical)
                    .font(.subheadline)
                    .lineLimit(3...7)
                    .focused($inputFocused)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    // 给 UI 测试一个稳定锚点：SwiftUI 的 TextField(axis:) 在
                    // 无障碍树里是 textFields，靠 index 定位很容易错
                    .accessibilityIdentifier("home-input")
            }
            .frame(minHeight: 68, alignment: .topLeading)

            Divider().opacity(0.5)

            HStack(spacing: 10) {
                PasteButton(payloadType: String.self) { strings in
                    if let s = strings.first, !s.isEmpty {
                        state.input = s
                    }
                }
                .labelStyle(.titleAndIcon)
                .tint(Theme.indigo)

                Spacer()

                if !state.input.isEmpty {
                    Button {
                        state.input = ""
                        state.errorMessage = nil
                    } label: {
                        Label("清空", systemImage: "xmark.circle.fill")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }

                if state.detectedPlatform != .unknown {
                    PlatformBadge(platform: state.detectedPlatform)
                }
            }
        }
    }

    // MARK: - 主按钮

    private var actionRow: some View {
        Button {
            inputFocused = false
            Task { await state.parse() }
        } label: {
            HStack(spacing: 9) {
                if state.isParsing {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                } else {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 15, weight: .bold))
                }
                Text(state.isParsing ? (state.stage.isEmpty ? "解析中…" : state.stage) : "开始解析")
                    .font(.headline)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(canParse ? AnyShapeStyle(Theme.brand) : AnyShapeStyle(Color.gray.opacity(0.35)))
            }
        }
        .buttonStyle(.plain)
        .disabled(!canParse)
        .animation(.easeInOut(duration: 0.2), value: canParse)
    }

    // MARK: - 平台条

    private var platformStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(MediaPlatform.allCases.filter { $0 != .unknown }) { p in
                    HStack(spacing: 5) {
                        Image(systemName: p.symbolName)
                            .font(.system(size: 10, weight: .bold))
                        Text(p.displayName)
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(Theme.platformColor(p))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Theme.platformColor(p).opacity(0.10), in: Capsule())
                }
            }
            .padding(.horizontal, 2)
        }
    }

    // MARK: - 状态卡

    private var parsingCard: some View {
        HStack(spacing: 12) {
            ProgressView().controlSize(.regular)
            VStack(alignment: .leading, spacing: 2) {
                Text(state.stage.isEmpty ? "解析中…" : state.stage)
                    .font(.subheadline.weight(.medium))
                Text("正在读取原站接口，请稍候")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(16)
        .background(Theme.soft, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func errorCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text("解析失败")
                    .font(.subheadline.weight(.semibold))
                Spacer()
            }
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let suggestion = state.errorSuggestion {
                Divider().opacity(0.5)
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "arrow.turn.down.right")
                        .font(.caption2)
                        .foregroundStyle(Theme.indigo)
                    Text(suggestion)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !state.batchFailures.isEmpty {
                BatchFailureList(failures: state.batchFailures) { url in
                    Task { await state.retryBatchItem(url) }
                }
            }

            Button {
                Task { await state.parse() }
            } label: {
                Label("重试", systemImage: "arrow.clockwise")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .controlSize(.small)
            .padding(.top, 2)

            if GenericParser.endpoint == nil {
                Divider().opacity(0.5)
                HStack(spacing: 6) {
                    Image(systemName: "lightbulb.fill")
                        .font(.caption2)
                        .foregroundStyle(.yellow)
                    Text("平台接口经常改版。可在「设置」里填入一个聚合解析接口地址作为兜底。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.25), lineWidth: 0.5)
        )
    }

    private var footer: some View {
        VStack(spacing: 6) {
            Text("解析成功后可逐条保存，也可以一键全存")
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Text("下载的文件同时保留在「文件 → 我的 iPhone → WTMate → Downloads」")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 6)
    }
}
