import SwiftUI
import UIKit

/// 批量解析的失败明细。
/// 只说「1 条失败」没用 —— 用户要知道是哪一条、为什么，才能决定是重试还是放弃。
struct BatchFailureList: View {

    let failures: [BatchFailure]
    var onRetry: ((String) -> Void)?

    @State private var expanded = true
    @State private var copiedURL: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text(failures.allSatisfy { $0.kind == "save_error" } ? "\(failures.count) 条保存失败" : "\(failures.count) 条失败")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(failures.enumerated()), id: \.element.id) { index, failure in
                        row(index: index, failure: failure)
                        if index < failures.count - 1 {
                            Divider().opacity(0.35)
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.22), lineWidth: 0.5)
        )
    }

    private func row(index: Int, failure: BatchFailure) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text("#\(index + 1)")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 3))

                Text(kindLabel(failure.kind))
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(kindColor(failure.kind))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(kindColor(failure.kind).opacity(0.12), in: RoundedRectangle(cornerRadius: 3))

                Spacer()

                // 「重试这条」走的是重新解析，对保存失败没意义 —— 那条路径不该出现这个按钮
                if let onRetry, failure.kind != "save_error" {
                    Button("重试这条") {
                        onRetry(failure.url)
                    }
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Theme.indigo)
                    .buttonStyle(.plain)
                }
            }

            Text(failure.url)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .textSelection(.enabled)

            Text(failure.reason)
                .font(.caption2)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 12) {
                Button {
                    UIPasteboard.general.string = failure.url
                    copiedURL = failure.url
                    // 2 秒后复位，否则十行全是「已复制」，看不出刚点的是哪一条
                    Task {
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        if copiedURL == failure.url { copiedURL = nil }
                    }
                } label: {
                    Label(copiedURL == failure.url ? "已复制" : "复制链接",
                          systemImage: copiedURL == failure.url ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.indigo)

                Spacer()
            }
        }
    }

    private func kindLabel(_ kind: String) -> String {
        switch kind {
        case "business_error": return "内容"
        case "risk_control": return "风控"
        case "upstream_changed": return "改版"
        case "network_error": return "网络"
        case "invalid_link": return "链接"
        case "unsupported": return "不支持"
        case "save_error": return "保存"
        default: return "错误"
        }
    }

    private func kindColor(_ kind: String) -> Color {
        switch kind {
        case "business_error": return .secondary
        case "risk_control": return .orange
        case "upstream_changed": return .red
        case "network_error": return .blue
        case "invalid_link", "unsupported": return .purple
        case "save_error": return .orange
        default: return .secondary
        }
    }
}
