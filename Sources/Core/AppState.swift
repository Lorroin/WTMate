import Foundation
import SwiftUI
import UIKit

struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    var text: String
    var isError: Bool = false
}

@MainActor
final class AppState: ObservableObject {

    @Published var input: String = ""
    @Published var isParsing = false
    @Published var stage: String = ""
    @Published var result: ParseResult?
    @Published var errorMessage: String?
    @Published var errorSuggestion: String?
    @Published var toast: ToastMessage?
    @Published var detectedPlatform: MediaPlatform = .unknown

    @Published var savingIDs: Set<UUID> = []
    @Published var savedIDs: Set<UUID> = []
    @Published var selectedIDs: Set<UUID> = []
    @Published var downloadProgress: [UUID: Double] = [:]
    @Published var batchProgress: (done: Int, total: Int)? = nil
    @Published var selectedTab: Int = 0
    @Published var previewAsset: MediaAsset?
    @Published var duplicateAsset: MediaAsset?
    @Published var duplicateInfo: String = ""
    @Published var showDuplicateAlert: Bool = false

    /// 元组不满足 Equatable，不能直接 `!= nil` 判断，这里包一层
    var isBatchSaving: Bool {
        batchProgress.map { _ in true } ?? false
    }

    /// 当前要保存的条目：有勾选就存勾选的，没勾选就全部
    var assetsToSave: [MediaAsset] {
        guard let result else { return [] }
        if selectedIDs.isEmpty { return result.assets }
        return result.assets.filter { selectedIDs.contains($0.id) }
    }

    func toggleSelection(_ id: UUID) {
        if selectedIDs.contains(id) { selectedIDs.remove(id) } else { selectedIDs.insert(id) }
    }

    func selectAll() {
        guard let result else { return }
        selectedIDs = Set(result.assets.map(\.id))
    }

    func clearSelection() {
        selectedIDs.removeAll()
    }

    var isAllSelected: Bool {
        guard let result, !result.assets.isEmpty else { return false }
        return selectedIDs.count == result.assets.count
    }

    let history = HistoryStore()
    let settings = AppSettings.shared

    // MARK: - 解析

    func parse() async {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            showToast("先粘贴一条分享链接", error: true)
            return
        }
        guard !isParsing else { return }

        isParsing = true
        errorMessage = nil
        result = nil
        savedIDs.removeAll()
        selectedIDs.removeAll()
        downloadProgress.removeAll()
        stage = "识别平台…"

        defer {
            isParsing = false
            stage = ""
        }

        if let url = LinkExtractor.looseExtract(from: text) {
            detectedPlatform = MediaPlatform.detect(from: url)
        }

        stage = "请求原站接口…"
        do {
            let parsed = try await ParserRegistry.shared.parse(text: text)
            stage = "整理资源…"
            result = parsed
            // 默认全选：保持「一键全存」的老习惯，用户想挑再取消
            selectedIDs = Set(parsed.assets.map(\.id))
            history.add(parsed)
            PlatformHealthStore.shared.record(platform: parsed.platform, result: .success)

            if settings.autoSave {
                await saveSelected()
            }
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            errorMessage = message
            errorSuggestion = (error as? ParseError)?.suggestion

            // 记一次平台表现：只有「结构对不上」才是改版信号，内容不存在不算
            if let pe = error as? ParseError, detectedPlatform != .unknown {
                PlatformHealthStore.shared.record(platform: detectedPlatform.displayName, error: pe)
            }

            // 失败现场留档，方便事后定位是哪个平台改了结构
            if let url = LinkExtractor.looseExtract(from: text) {
                FailureRecorder.record(platform: MediaPlatform.detect(from: url).displayName,
                                       url: url,
                                       stage: (error as? ParseError)?.kind ?? "registry",
                                       message: message,
                                       payload: nil)
            }
        }
    }

    // MARK: - 保存

    func save(_ asset: MediaAsset, force: Bool = false) async {
        guard !savingIDs.contains(asset.id) else { return }

        // 下载前先看索引：命中就弹二次确认，别默默往相册里塞第二份
        if !force, let existing = DownloadIndex.shared.match(asset.remoteURL) {
            duplicateAsset = asset
            let fmt = DateFormatter()
            fmt.dateFormat = "M月d日 HH:mm"
            duplicateInfo = "\(existing.platform) · \(existing.title)\n下载于 \(fmt.string(from: existing.downloadedAt))"
            showDuplicateAlert = true
            return
        }

        savingIDs.insert(asset.id)
        downloadProgress[asset.id] = 0
        defer {
            savingIDs.remove(asset.id)
            downloadProgress.removeValue(forKey: asset.id)
        }

        do {
            try await SaveService.save(asset: asset) { [weak self] p in
                guard let self else { return }
                // 下载器在后台线程回调，回到主线程更新 UI
                Task { @MainActor in
                    self.downloadProgress[asset.id] = min(0.99, p)
                }
            }
            savedIDs.insert(asset.id)
            showToast(asset.kind == .audio ? "已导出到「文件 → WTMate → Downloads」" : "已保存到相册（原画质）")
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            showToast(message, error: true)
        }
    }

    func saveSelected() async {
        let picked = assetsToSave
        guard !picked.isEmpty else {
            showToast("没有勾选任何条目", error: true)
            return
        }
        guard !isBatchSaving else { return }

        // 批量时跳过已经存过的，避免相册里堆重复文件
        var skipped = 0
        var list: [MediaAsset] = []
        for asset in picked {
            if DownloadIndex.shared.match(asset.remoteURL) != nil {
                skipped += 1
            } else {
                list.append(asset)
            }
        }

        guard !list.isEmpty else {
            showToast("这 \(skipped) 项之前都保存过了")
            return
        }

        batchProgress = (0, list.count)

        var failed = 0
        var done = 0
        var firstError: String?
        let maxConcurrent = 3       // 并发保存：既快又不至于把 CDN 打出限流

        await withTaskGroup(of: (UUID, String?).self) { group in
            var iterator = list.makeIterator()

            for _ in 0..<maxConcurrent {
                guard let asset = iterator.next() else { break }
                group.addTask { (asset.id, await Self.saveOne(asset)) }
            }

            while let (id, error) = await group.next() {
                done += 1
                batchProgress = (done, list.count)

                if let error {
                    failed += 1
                    if firstError == nil { firstError = error }
                } else {
                    savedIDs.insert(id)
                }

                if let asset = iterator.next() {
                    group.addTask { (asset.id, await Self.saveOne(asset)) }
                }
            }
        }

        batchProgress = nil

        var parts: [String] = []
        if failed == 0 {
            parts.append("已保存 \(list.count) 项（原画质）")
        } else if failed == list.count {
            showToast(firstError ?? "全部保存失败", error: true)
            return
        } else {
            parts.append("保存 \(list.count - failed)/\(list.count)")
        }
        if skipped > 0 { parts.append("跳过 \(skipped) 项已下载") }
        showToast(parts.joined(separator: "，"), error: failed > 0)
    }

    /// 单个保存，返回 nil 表示成功
    private static func saveOne(_ asset: MediaAsset) async -> String? {
        do {
            try await SaveService.save(asset: asset)
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: - 分享扩展

    /// 先读 App Group；无签名安装时 App Group 可能不生效，退回剪贴板通道
    func consumeSharedLinks() async {
        if isParsing { return }

        let links = AppGroup.drainShareLinks()
        if let first = links.first, !first.isEmpty {
            input = first
            await parse()
            return
        }

        // 剪贴板兜底：只在内容变化且是受支持平台的链接时自动接管
        let pb = UIPasteboard.general
        let lastChange = UserDefaults.standard.integer(forKey: "last_pasteboard_change")
        guard pb.changeCount != lastChange else { return }
        UserDefaults.standard.set(pb.changeCount, forKey: "last_pasteboard_change")

        guard let text = pb.string, text.contains("http"),
              let url = LinkExtractor.looseExtract(from: text),
              MediaPlatform.detect(from: url) != .unknown else { return }

        // 同一条链接已经有结果了就不要重跑一遍
        if let existing = result, existing.sourceURL == url { return }

        input = text
        await parse()
    }

    // MARK: - Toast

    func showToast(_ text: String, error: Bool = false) {
        let t = ToastMessage(text: text, isError: error)
        toast = t
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if toast?.id == t.id { toast = nil }
        }
    }

    // MARK: - 清空

    func reset() {
        result = nil
        errorMessage = nil
        errorSuggestion = nil
        savedIDs.removeAll()
        selectedIDs.removeAll()
        downloadProgress.removeAll()
        previewAsset = nil
        input = ""
        detectedPlatform = .unknown
    }
}
