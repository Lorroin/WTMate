import Foundation
import SwiftUI
import UIKit

/// 批量解析里单条链接的失败明细。
/// 只说「1 条失败」没用 —— 用户要知道是哪一条、为什么，才能决定重试还是放弃。
struct BatchFailure: Identifiable, Hashable {
    let id = UUID()
    let url: String
    let reason: String
    /// 取自 ParseError.kind：business_error / risk_control / upstream_changed / network_error …
    let kind: String
}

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
    @Published var showPermissionAlert: Bool = false
    @Published var savedBanner: String?
    /// 批量解析时逐条记下的失败明细，供 UI 展开
    @Published var batchFailures: [BatchFailure] = []
    @Published var toast: ToastMessage?
    @Published var detectedPlatform: MediaPlatform = .unknown

    @Published var savingIDs: Set<UUID> = []
    @Published var savedIDs: Set<UUID> = []
    @Published var selectedIDs: Set<UUID> = []
    @Published var downloadProgress: [UUID: Double] = [:]
    @Published var batchProgress: (done: Int, total: Int)? = nil
    @Published var selectedTab: Int = 0
    @Published var previewAsset: MediaAsset?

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

        // 一次贴了好几条 → 逐条解析，最后合并成一个结果
        let links = LinkExtractor.extractAll(from: text)
        if links.count > 1 {
            await parseBatch(links)
            return
        }

        isParsing = true
        errorMessage = nil
        errorSuggestion = nil
        savedBanner = nil
        batchFailures = []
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
            var parsed = try await ParserRegistry.shared.parse(text: text)
            stage = "整理资源…"

            // 把解析结果里的作者名下发到每个 asset，文件名才有「谁发的」
            if let a = parsed.author?.trimmingCharacters(in: .whitespacesAndNewlines), !a.isEmpty {
                for i in parsed.assets.indices where parsed.assets[i].author == nil {
                    parsed.assets[i].author = a
                }
            }

            result = parsed
            // 默认全选：保持「一键全存」的老习惯，用户想挑再取消
            selectedIDs = Set(parsed.assets.map(\.id))
            history.add(parsed)

            if settings.autoSave {
                await saveSelected()
            }
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            errorMessage = message
            errorSuggestion = (error as? ParseError)?.suggestion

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

    /// 批量：一次贴了多条链接时逐条解析，把资源合并到一个结果里。
    /// 失败的会单独记下 URL + 原因，结束后能一条条看是哪个出的问题。
    private func parseBatch(_ links: [URL]) async {
        isParsing = true
        errorMessage = nil
        errorSuggestion = nil
        savedBanner = nil
        batchFailures = []
        result = nil
        savedIDs.removeAll()
        selectedIDs.removeAll()
        downloadProgress.removeAll()

        var merged: [MediaAsset] = []
        var firstTitle: String?
        var firstAuthor: String?
        var failures: [BatchFailure] = []
        var seen = Set<String>()

        defer {
            isParsing = false
            stage = ""
        }

        for (i, url) in links.enumerated() {
            stage = "解析 \(i + 1)/\(links.count)…"
            do {
                let r = try await ParserRegistry.shared.parse(text: url.absoluteString)
                if firstTitle == nil { firstTitle = r.title }
                if firstAuthor == nil { firstAuthor = r.author }
                for a in r.assets {
                    var asset = a
                    if asset.author == nil { asset.author = r.author }
                    // 同一资源可能被重复贴到，按 remoteURL 去重
                    let key = asset.remoteURL.absoluteString
                    if seen.insert(key).inserted {
                        merged.append(asset)
                    }
                }
            } catch {
                let reason = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                let kind = (error as? ParseError)?.kind ?? "error"
                failures.append(BatchFailure(url: url.absoluteString, reason: reason, kind: kind))
            }
        }

        batchFailures = failures

        guard !merged.isEmpty else {
            errorMessage = "\(links.count) 条链接全部失败"
            errorSuggestion = "下面列出了每一条的原因，可以单独重试"
            return
        }

        let okCount = links.count - failures.count
        let combined = ParseResult(platform: okCount < links.count ? "批量（\(okCount)/\(links.count)）" : "批量",
                                   title: firstTitle ?? "\(merged.count) 项资源",
                                   author: firstAuthor,
                                   sourceURL: links[0],
                                   assets: merged)
        result = combined
        selectedIDs = Set(merged.map(\.id))
        history.add(combined)

        var msg = "\(links.count) 条链接，解析到 \(merged.count) 项"
        if !failures.isEmpty { msg += "，\(failures.count) 条失败" }
        showToast(msg, error: !failures.isEmpty)

        if settings.autoSave {
            await saveSelected()
        }
    }

    /// 批量里补一条：只重试失败的那一条，成功后并回现有结果
    func retryBatchItem(_ urlString: String) async {
        guard let url = URL(string: urlString), !isParsing else { return }
        guard batchFailures.contains(where: { $0.url == urlString }) else { return }

        isParsing = true
        stage = "重试中…"
        defer {
            isParsing = false
            stage = ""
        }

        do {
            let r = try await ParserRegistry.shared.parse(text: urlString)

            if var current = result {
                // 去重后并回去
                var seen = Set(current.assets.map { $0.remoteURL.absoluteString })
                for a in r.assets where seen.insert(a.remoteURL.absoluteString).inserted {
                    current.assets.append(a)
                }
                result = current
            } else {
                result = r
            }

            selectedIDs = Set((result?.assets ?? []).map(\.id))
            batchFailures.removeAll { $0.url == urlString }

            UINotificationFeedbackGenerator().notificationOccurred(.success)
            showToast("补上了 \(r.assets.count) 项")

            if settings.autoSave {
                await saveSelected()
            }
        } catch {
            let reason = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            showToast(reason, error: true)
        }
    }

    func save(_ asset: MediaAsset) async {
        guard !savingIDs.contains(asset.id) else { return }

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
            savedBanner = "已保存到相册（原画质）"
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            showToast(asset.kind == .audio ? "已导出到「文件 → WTMate → Downloads」" : "已保存到相册（原画质）")
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            if let se = error as? SaveError {
                if case .permissionDenied = se { showPermissionAlert = true }
            }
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

        let list = picked

        batchProgress = (0, list.count)

        var failed = 0
        var done = 0
        var firstError: String?
        let maxConcurrent = 3       // 并发保存：既快又不至于把 CDN 打出限流

        await withTaskGroup(of: (MediaAsset, String?).self) { group in
            var iterator = list.makeIterator()

            for _ in 0..<maxConcurrent {
                guard let asset = iterator.next() else { break }
                group.addTask { (asset, await Self.saveOne(asset)) }
            }

            while let (asset, error) = await group.next() {
                done += 1
                batchProgress = (done, list.count)

                if let error {
                    failed += 1
                    if firstError == nil { firstError = error }
                    // 保存失败也要落到明细里 —— 只说「3 条里失败 1 条」
                    // 用户根本不知道该重新点哪一条
                    batchFailures.append(BatchFailure(
                        url: asset.remoteURL.absoluteString,
                        reason: error,
                        kind: "save_error"
                    ))
                } else {
                    savedIDs.insert(asset.id)
                }

                if let asset = iterator.next() {
                    group.addTask { (asset, await Self.saveOne(asset)) }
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
        if failed < list.count {
            savedBanner = "已保存 \(list.count - failed) 项"
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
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
        savedBanner = nil
        batchFailures = []
        savedIDs.removeAll()
        selectedIDs.removeAll()
        downloadProgress.removeAll()
        previewAsset = nil
        input = ""
        detectedPlatform = .unknown
    }
}
