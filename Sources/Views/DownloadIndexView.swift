import SwiftUI

/// 已下载索引：同一作品第二次保存时会先问一句，避免相册里两份。
struct DownloadIndexView: View {

    @ObservedObject private var index = DownloadIndex.shared
    @State private var showClear = false

    private var sizeText: String {
        ByteCountFormatter.string(fromByteCount: index.totalBytes, countStyle: .file)
    }

    var body: some View {
        List {
            if index.entries.isEmpty {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "tray")
                            .font(.system(size: 34, weight: .light))
                            .foregroundStyle(Theme.indigo.opacity(0.6))
                        Text("还没有下载记录")
                            .font(.headline)
                        Text("保存成功后会自动记一笔，下次遇到同一作品会先问你一句")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                }
            } else {
                Section {
                    ForEach(index.entries) { entry in
                        row(entry)
                    }
                } header: {
                    Text("\(index.count) 条 · \(sizeText)")
                } footer: {
                    Text("用「域名 + 路径」匹配，忽略直链里的时效参数。所以同一个作品换个时间再解析也能认出来。")
                }

                Section {
                    Button(role: .destructive) {
                        showClear = true
                    } label: {
                        Label("清空索引", systemImage: "trash")
                    }
                } footer: {
                    Text("只删索引，不动相册里已经保存的内容。")
                }
            }
        }
        .navigationTitle("已下载")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("清空下载索引？", isPresented: $showClear, titleVisibility: .visible) {
            Button("清空", role: .destructive) {
                index.clear()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("清空后再遇到这些作品就不会提示「已经存过了」。")
        }
    }

    private func row(_ entry: DownloadedEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(entry.title)
                .font(.subheadline.weight(.medium))
                .lineLimit(2)

            HStack(spacing: 6) {
                Text(entry.platform)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.indigo)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Theme.indigo.opacity(0.12), in: RoundedRectangle(cornerRadius: 3))

                if entry.sizeBytes > 0 {
                    Text(ByteCountFormatter.string(fromByteCount: entry.sizeBytes, countStyle: .file))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Text(entry.downloadedAt, style: .date)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Text(entry.fileName)
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(.vertical, 3)
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                index.remove(entry)
            } label: {
                Label("移除", systemImage: "trash")
            }
        }
    }
}
