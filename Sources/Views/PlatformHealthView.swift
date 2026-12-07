import SwiftUI

/// 平台健康：把「内容不存在」和「平台坏了」分开统计。
/// 连续 3 次结构对不上就标红，提示去更新规则。
struct PlatformHealthView: View {

    @ObservedObject private var store = PlatformHealthStore.shared
    @State private var showResetAll = false

    var body: some View {
        List {
            if store.stats.isEmpty {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 34, weight: .light))
                            .foregroundStyle(Theme.indigo.opacity(0.6))
                        Text("还没有数据")
                            .font(.headline)
                        Text("每解析一次就会记一笔，这里能看到各平台的成功率")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                }
            } else {
                Section {
                    ForEach(store.sortedAll) { stat in
                        row(stat)
                    }
                } header: {
                    Text("各平台表现")
                } footer: {
                    Text("成功率只统计「平台侧」的尝试：作品不存在属于内容问题，不计入分母。")
                }

                Section {
                    Button(role: .destructive) {
                        showResetAll = true
                    } label: {
                        Label("重置全部统计", systemImage: "arrow.counterclockwise")
                    }
                }
            }
        }
        .navigationTitle("平台状态")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("重置全部统计？", isPresented: $showResetAll, titleVisibility: .visible) {
            Button("重置", role: .destructive) {
                store.reset()
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func row(_ stat: PlatformStat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(color(for: stat.status))
                    .frame(width: 8, height: 8)
                Text(stat.platform)
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text(stat.status.label)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(color(for: stat.status))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(color(for: stat.status).opacity(0.12), in: Capsule())
            }

            HStack(spacing: 10) {
                metric("成功", stat.success, .green)
                if stat.business > 0 { metric("内容", stat.business, .secondary) }
                if stat.risk > 0 { metric("风控", stat.risk, .orange) }
                if stat.changed > 0 { metric("改版", stat.changed, .red) }
                if stat.network > 0 { metric("网络", stat.network, .blue) }
            }

            if stat.platformAttempts > 0 {
                Text(String(format: "成功率 %.0f%%（%d/%d）",
                            stat.successRate * 100,
                            stat.success,
                            stat.platformAttempts))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if let advice = stat.advice {
                Text(advice)
                    .font(.caption2)
                    .foregroundStyle(stat.status == .critical ? .red : .orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                store.reset(platform: stat.platform)
            } label: {
                Label("重置", systemImage: "arrow.counterclockwise")
            }
        }
    }

    private func metric(_ label: String, _ value: Int, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Text(label)
                .foregroundStyle(.secondary)
            Text("\(value)")
                .foregroundStyle(color)
                .fontWeight(.semibold)
        }
        .font(.caption2)
    }

    private func color(for status: HealthStatus) -> Color {
        switch status {
        case .ok: return .green
        case .warning: return .orange
        case .critical: return .red
        }
    }
}
