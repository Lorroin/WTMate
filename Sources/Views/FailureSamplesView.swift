import SwiftUI
import UIKit

/// 解析失败现场：链接、阶段、HTTP 状态、页面片段。
/// 平台改版时靠这个定位是哪一层空了。
struct FailureSamplesView: View {

    /// 包一层拿 Identifiable，避免给 URL 加 retroactive conformance
    struct SharePayload: Identifiable {
        let id = UUID()
        let url: URL
    }

    @State private var samples: [FailureRecorder.Sample] = []
    @State private var totalBytes: Int = 0
    @State private var expanded: Set<String> = []
    @State private var showClear = false
    @State private var sharePayload: SharePayload?
    @State private var copied = false

    var body: some View {
        List {
            if samples.isEmpty {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "checkmark.seal")
                            .font(.system(size: 34, weight: .light))
                            .foregroundStyle(.green.opacity(0.7))
                        Text("没有失败记录")
                            .font(.headline)
                        Text("解析失败时会自动把现场存到这里")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                }
            } else {
                Section {
                    ForEach(samples) { sample in
                        sampleRow(sample)
                    }
                } header: {
                    Text("\(samples.count) 条 · \(ByteCountFormatter.string(fromByteCount: Int64(totalBytes), countStyle: .file))")
                } footer: {
                    Text("包含分享链接和你当时拿到的页面片段（前 16KB）。导出后可以直接贴给开发者或丢进 issue。")
                }

                Section {
                    Button {
                        if let url = FailureRecorder.exportCombined() {
                            sharePayload = SharePayload(url: url)
                        }
                    } label: {
                        Label("导出全部为 JSON", systemImage: "square.and.arrow.up")
                    }

                    Button(role: .destructive) {
                        showClear = true
                    } label: {
                        Label("清空全部", systemImage: "trash")
                    }
                }
            }
        }
        .navigationTitle("失败样本")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        .confirmationDialog("清空全部失败样本？", isPresented: $showClear, titleVisibility: .visible) {
            Button("清空", role: .destructive) {
                FailureRecorder.clear()
                reload()
            }
            Button("取消", role: .cancel) {}
        }
        .sheet(item: $sharePayload) { payload in
            ShareSheet(items: [payload.url])
        }
    }

    private func sampleRow(_ sample: FailureRecorder.Sample) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(sample.platform)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Theme.indigo.opacity(0.12), in: Capsule())
                if let status = sample.httpStatus {
                    Text("HTTP \(status)")
                        .font(.caption2)
                        .foregroundStyle(status >= 400 ? .red : .secondary)
                }
                Spacer()
                Text(sample.createdAt, style: .time)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Text(sample.message)
                .font(.footnote)
                .foregroundStyle(.primary)
                .lineLimit(3)

            Text(sample.sourceURL)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            HStack(spacing: 12) {
                Button(expanded.contains(sample.id) ? "收起" : "看页面片段") {
                    if expanded.contains(sample.id) {
                        expanded.remove(sample.id)
                    } else {
                        expanded.insert(sample.id)
                    }
                }
                .font(.caption)
                .buttonStyle(.plain)
                .foregroundStyle(Theme.indigo)

                Button("复制链接") {
                    UIPasteboard.general.string = sample.sourceURL
                    copied = true
                }
                .font(.caption)
                .buttonStyle(.plain)
                .foregroundStyle(Theme.indigo)

                Spacer()

                Button(role: .destructive) {
                    FailureRecorder.delete(sample)
                    reload()
                } label: {
                    Image(systemName: "trash")
                }
                .font(.caption)
                .buttonStyle(.plain)
                .foregroundStyle(.red)
            }

            if expanded.contains(sample.id) {
                ScrollView(.horizontal) {
                    Text(sample.payloadPreview.isEmpty ? "(没有记录到页面内容)" : sample.payloadPreview)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .padding(8)
                }
                .frame(maxHeight: 200)
                .background(Color(uiColor: .tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(.vertical, 4)
    }

    private func reload() {
        samples = FailureRecorder.list()
        totalBytes = FailureRecorder.totalBytes
        copied = false
    }
}

// MARK: - 分享面板

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
