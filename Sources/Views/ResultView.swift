import SwiftUI
import UIKit

struct ResultSection: View {

    let result: ParseResult
    @EnvironmentObject private var state: AppState

    var body: some View {
        SectionCard(title: "解析结果", systemImage: "sparkles") {
            header

            VStack(spacing: 0) {
                ForEach(Array(result.assets.enumerated()), id: \.element.id) { index, asset in
                    AssetRow(asset: asset)
                    if index < result.assets.count - 1 {
                        Divider().opacity(0.4).padding(.leading, 100)
                    }
                }
            }

            if !state.batchFailures.isEmpty {
                BatchFailureList(failures: state.batchFailures) { url in
                    Task { await state.retryBatchItem(url) }
                }
                .padding(.top, 4)
            }

            saveButton

            if let banner = state.savedBanner {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                    Text(banner)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("去相册") {
                        // 非公开 scheme，能跳就跳，跳不了就安静失败
                        if let url = URL(string: "photos-redirect://") {
                            UIApplication.shared.open(url)
                        }
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.indigo)
                    .buttonStyle(.plain)
                }
                .padding(.top, 2)
            }
        }
    }

    // MARK: 头部

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                PlatformBadge(platform: MediaPlatform.allCases.first { $0.displayName == result.platform } ?? .unknown)
                Text(result.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if result.cached == true {
                    Text("缓存")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.secondary.opacity(0.12), in: Capsule())
                }
                Spacer()

                Button {
                    if state.isAllSelected {
                        state.clearSelection()
                    } else {
                        state.selectAll()
                    }
                } label: {
                    Text(state.isAllSelected ? "取消全选" : "全选")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.indigo)
                }
                .buttonStyle(.plain)
            }

            Text(result.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(.bottom, 4)
    }

    // MARK: 保存

    private var saveButton: some View {
        let count = state.assetsToSave.count
        let title: String = {
            if state.selectedIDs.isEmpty { return "全部保存（\(result.assets.count)）" }
            return "保存所选（\(count)）"
        }()

        return Button {
            Task { await state.saveSelected() }
        } label: {
            HStack(spacing: 8) {
                if let progress = state.batchProgress {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                    Text("保存中 \(progress.done)/\(progress.total)")
                        .font(.subheadline.weight(.semibold))
                } else {
                    Image(systemName: "square.and.arrow.down.on.square")
                        .font(.system(size: 14, weight: .bold))
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(Theme.brand, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(state.isBatchSaving || count == 0)
        .padding(.top, 6)
    }
}

// MARK: - 单条资源

struct AssetRow: View {

    let asset: MediaAsset
    @EnvironmentObject private var state: AppState

    private var isSaving: Bool { state.savingIDs.contains(asset.id) }
    private var isSaved: Bool { state.savedIDs.contains(asset.id) }
    private var isSelected: Bool { state.selectedIDs.contains(asset.id) }

    var body: some View {
        HStack(spacing: 10) {
            selectionCircle

            thumbnail
                .onTapGesture { state.previewAsset = asset }

            VStack(alignment: .leading, spacing: 3) {
                Text(asset.title.isEmpty ? asset.kind.label : asset.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                HStack(spacing: 5) {
                    Text(kindTag)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(platformColor)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(platformColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 3))

                    // 作者名：文件名里带着，界面上也让用户看得见是谁发的
                    if let who = asset.author.nonEmptyTrimmed {
                        Text("@\(who)")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    if !asset.note.isEmpty {
                        Text(asset.note)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 4)

            saveButton
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }

    private var platformColor: Color {
        Theme.platformColor(MediaPlatform.allCases.first { $0.displayName == asset.platform } ?? .unknown)
    }

    private var kindTag: String {
        switch asset.kind {
        case .video: return "视频"
        case .image: return "图片"
        case .audio: return "音频"
        case .livePhoto: return "实况"
        }
    }

    // MARK: 勾选

    private var selectionCircle: some View {
        Button {
            state.toggleSelection(asset.id)
        } label: {
            ZStack {
                Circle()
                    .strokeBorder(isSelected ? Theme.indigo : Color.gray.opacity(0.45), lineWidth: 1.6)
                    .frame(width: 21, height: 21)
                if isSelected {
                    Circle()
                        .fill(Theme.indigo)
                        .frame(width: 21, height: 21)
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: 缩略图

    private var thumbnail: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Theme.soft)

            if let cover = asset.coverURL {
                AsyncImage(url: cover) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().aspectRatio(contentMode: .fill)
                    default:
                        Image(systemName: asset.kind.symbolName)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Theme.indigo.opacity(0.75))
                    }
                }
            } else {
                Image(systemName: asset.kind.symbolName)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.indigo.opacity(0.75))
            }

            if asset.kind == .video {
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(.white.opacity(0.92))
                    .shadow(radius: 2)
                    .offset(x: 15, y: 15)
            }
        }
        .frame(width: 54, height: 54)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(alignment: .topLeading) {
            // 可预览提示
            Image(systemName: "eye.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.9))
                .shadow(radius: 1)
                .padding(2)
        }
    }

    // MARK: 保存按钮

    private var saveButton: some View {
        Button {
            Task { await state.save(asset) }
        } label: {
            Group {
                if isSaving {
                    progressRing
                } else if isSaved {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(.green)
                } else {
                    Image(systemName: asset.kind == .audio ? "arrow.down.doc.fill" : "arrow.down.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(Theme.indigo)
                }
            }
            .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .disabled(isSaving || isSaved)
    }

    /// 下载进度环：外圈底，内圈按 fraction 走，中间显示百分比
    private var progressRing: some View {
        let p = max(0, min(1, state.downloadProgress[asset.id] ?? 0))
        return ZStack {
            Circle()
                .stroke(Theme.indigo.opacity(0.18), lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: max(0.02, p))
                .stroke(Theme.indigo, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.15), value: p)
            Text(p > 0 ? "\(Int(p * 100))" : "…")
                .font(.system(size: 8.5, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.indigo)
        }
        .frame(width: 26, height: 26)
    }
}
