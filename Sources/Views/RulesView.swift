import SwiftUI
import UniformTypeIdentifiers

/// 解析规则：内置 JSON + App 内导入。
/// 加新平台就把规则贴进来，不用改代码、不用发版。
struct RulesView: View {

    @ObservedObject private var store = RulesStore.shared

    @State private var remoteURL = ""
    @State private var pastedJSON = ""
    @State private var busy = false
    @State private var tip: String?
    @State private var tipIsError = false
    @State private var showFileImporter = false
    @State private var showTemplate = false
    @State private var showRestoreConfirm = false

    private var template: String {
        """
        {
          "id": "example",
          "name": "示例平台",
          "hosts": ["example.com"],
          "shortHosts": ["s.example.com"],
          "idPatterns": ["/video/(\\\\d{6,})"],
          "userAgent": "iphone",
          "referer": "https://example.com/",
          "pages": ["https://example.com/video/{id}"],
          "markers": ["__INITIAL_STATE__"],
          "videoPaths": ["data.video.playAddr"],
          "imagePaths": ["data.images"],
          "strip": [["\\\\u002F", "/"]],
          "enabled": true,
          "note": "随便写点备注"
        }
        """
    }

    var body: some View {
        List {
            statusSection
            rulesSection
            importSection
            remoteSection
            templateSection
        }
        .navigationTitle("解析规则")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showFileImporter,
                      allowedContentTypes: [.json, .plainText],
                      allowsMultipleSelection: false) { result in
            handleFile(result)
        }
        .confirmationDialog("恢复内置规则？", isPresented: $showRestoreConfirm, titleVisibility: .visible) {
            Button("恢复", role: .destructive) {
                store.restoreBuiltin()
                tip = "已回到内置的 \(store.rules.count) 条规则"
                tipIsError = false
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("自定义导入的规则会全部丢弃。")
        }
    }

    // MARK: 状态

    private var statusSection: some View {
        Section {
            HStack {
                Text("规则来源")
                Spacer()
                Text(store.source).foregroundStyle(.secondary)
            }
            HStack {
                Text("生效条数")
                Spacer()
                Text("\(store.rules.count)").foregroundStyle(.secondary)
            }
            HStack {
                Text("更新时间")
                Spacer()
                Text(store.updatedAt).foregroundStyle(.secondary)
            }
            if let tip {
                Text(tip)
                    .font(.caption)
                    .foregroundStyle(tipIsError ? .red : .green)
            }
        } header: {
            Text("状态")
        } footer: {
            Text("内置解析器先跑；它失败时，这里匹配到的规则会换一条取数路径再试一次。")
        }
    }

    // MARK: 规则列表

    private var rulesSection: some View {
        Section {
            ForEach(store.rules) { rule in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(rule.name)
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Text(rule.id)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    if let note = rule.note, !note.isEmpty {
                        Text(note)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Text(rule.videoPaths.first ?? "-")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                .padding(.vertical, 2)
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        do {
                            try store.removeRule(id: rule.id)
                            tip = "已移除 \(rule.name)"
                            tipIsError = false
                        } catch {
                            tip = error.localizedDescription
                            tipIsError = true
                        }
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
            }
        } header: {
            Text("已启用规则")
        }
    }

    // MARK: 导入

    private var importSection: some View {
        Section {
            TextEditor(text: $pastedJSON)
                .font(.system(size: 11, design: .monospaced))
                .frame(minHeight: 110)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .overlay(alignment: .topLeading) {
                    if pastedJSON.isEmpty {
                        Text("在这里粘贴规则 JSON…")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .padding(.top, 8)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                }

            Button {
                doImport(mode: .merge)
            } label: {
                Label("合并导入（同名覆盖）", systemImage: "plus.circle")
            }
            .disabled(pastedJSON.trimmed.isEmpty || busy)

            Button {
                doImport(mode: .replace)
            } label: {
                Label("覆盖导入（整份替换）", systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(pastedJSON.trimmed.isEmpty || busy)

            Button {
                showFileImporter = true
            } label: {
                Label("从文件导入 .json", systemImage: "doc.badge.plus")
            }

            if store.hasOverride {
                Button("恢复内置规则", role: .destructive) {
                    showRestoreConfirm = true
                }
            }
        } header: {
            Text("导入规则")
        } footer: {
            Text("接受三种写法：{version, rules:[...]}、规则数组 [...]、单条规则 {...}。导入后立刻生效，不需要重启。")
        }
    }

    // MARK: 远端

    private var remoteSection: some View {
        Section {
            TextField("https://example.com/rules.json", text: $remoteURL)
                .font(.system(.footnote, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)

            Button {
                Task { await refreshRemote() }
            } label: {
                HStack {
                    if busy { ProgressView().controlSize(.small) }
                    Text(busy ? "拉取中…" : "从 URL 拉取（整份替换）")
                }
            }
            .disabled(busy || remoteURL.trimmed.isEmpty)
        } header: {
            Text("远端更新")
        }
    }

    // MARK: 模板

    private var templateSection: some View {
        Section {
            DisclosureGroup("新平台规则模板", isExpanded: $showTemplate) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("改掉 id / name / hosts / pages / videoPaths 就能用。videoPaths 里 * 表示通配。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    Text(template)
                        .font(.system(size: 10, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(uiColor: .tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8))

                    Button {
                        pastedJSON = template
                        tip = "模板已填进上面的输入框"
                        tipIsError = false
                    } label: {
                        Label("填进输入框", systemImage: "arrow.up.doc")
                    }
                }
                .padding(.vertical, 4)
            }
        } footer: {
            Text("想让某个站点支持下载：浏览器里看一下分享页的 HTML，找到视频地址所在的 JSON 路径，填进 videoPaths 即可。")
        }
    }

    // MARK: 动作

    private func doImport(mode: RulesStore.ImportMode) {
        busy = true
        defer { busy = false }
        do {
            let count = try store.importJSON(pastedJSON, mode: mode)
            tip = "导入成功，当前 \(count) 条规则生效"
            tipIsError = false
            pastedJSON = ""
        } catch {
            tip = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            tipIsError = true
        }
    }

    private func handleFile(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            tip = error.localizedDescription
            tipIsError = true
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            do {
                let text = try String(contentsOf: url, encoding: .utf8)
                let count = try store.importJSON(text, mode: .merge)
                tip = "从 \(url.lastPathComponent) 导入成功，当前 \(count) 条"
                tipIsError = false
            } catch {
                tip = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                tipIsError = true
            }
        }
    }

    private func refreshRemote() async {
        busy = true
        defer { busy = false }
        do {
            try await store.refresh(from: remoteURL)
            tip = "远端规则已应用，当前 \(store.rules.count) 条"
            tipIsError = false
        } catch {
            tip = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            tipIsError = true
        }
    }
}
