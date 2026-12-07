import SwiftUI

/// 解析规则：内置 JSON + 可选远端覆盖。
/// 加新平台或改取数路径不用发新版，改这里就行。
struct RulesView: View {

    @ObservedObject private var store = RulesStore.shared

    @State private var remoteURL = ""
    @State private var busy = false
    @State private var tip: String?
    @State private var tipIsError = false

    var body: some View {
        List {
            Section {
                HStack {
                    Text("当前规则来源")
                    Spacer()
                    Text(store.source)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Text("规则数量")
                    Spacer()
                    Text("\(store.rules.count)")
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Text("更新时间")
                    Spacer()
                    Text(store.updatedAt)
                        .foregroundStyle(.secondary)
                }
                if let tip {
                    Text(tip)
                        .font(.caption)
                        .foregroundStyle(tipIsError ? .red : .secondary)
                }
            } header: {
                Text("状态")
            }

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
                }
            } header: {
                Text("已启用规则")
            } footer: {
                Text("规则只描述「去哪找」，请求流程由内置引擎统一执行。内置解析器失败时会自动换这套路径再试一次。")
            }

            Section {
                TextField("https://example.com/rules.json", text: $remoteURL)
                    .font(.system(.footnote, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)

                Button {
                    Task { await refresh() }
                } label: {
                    HStack {
                        if busy { ProgressView().controlSize(.small) }
                        Text(busy ? "拉取中…" : "从远端更新")
                    }
                }
                .disabled(busy || remoteURL.trimmed.isEmpty)

                Button("恢复内置规则", role: .destructive) {
                    store.restoreBuiltin()
                    tip = "已恢复内置规则"
                    tipIsError = false
                }
            } header: {
                Text("远端更新")
            } footer: {
                Text("返回格式：{\"version\":1,\"updatedAt\":\"2026-12-07\",\"rules\":[{...}]}。拉取成功后覆盖内置，存在 Documents/rules-override.json。")
            }
        }
        .navigationTitle("解析规则")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func refresh() async {
        busy = true
        defer { busy = false }
        do {
            try await store.refresh(from: remoteURL)
            tip = "已更新，当前 \(store.rules.count) 条规则"
            tipIsError = false
        } catch {
            tip = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            tipIsError = true
        }
    }
}
