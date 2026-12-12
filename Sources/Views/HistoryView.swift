import SwiftUI
import UIKit

struct HistoryView: View {

    @EnvironmentObject private var state: AppState

    /// 清空时先让列表整体卸载，再清数据。
    /// 直接清的话 SwiftUI 要一次性销毁最多 200 个 row（每个带两组 swipeActions），
    /// 用户点完会明显愣一下。
    @State private var isClearing = false
    @State private var showClearConfirm = false

    var body: some View {
        NavigationStack {
            // ZStack 是稳定容器。
            // 之前这里直接挂 Group，而 confirmationDialog 修饰到 Group 上时
            // 会附着在"当前那个分支"；点确认后分支从 List 切成空状态，
            // 对话框宿主被销毁，回调有时来不及跑 —— 表现就是「点了清空没反应」。
            ZStack {
                Group {
                    if state.history.records.isEmpty || isClearing {
                        emptyState
                    } else {
                        List {
                            ForEach(state.history.records) { record in
                                HistoryRow(record: record)
                                    .listRowInsets(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
                                    .listRowSeparator(.hidden)
                                    .listRowBackground(Color.clear)
                                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                        Button(role: .destructive) {
                                            state.history.delete(record)
                                        } label: {
                                            Label("删除", systemImage: "trash")
                                        }
                                    }
                                    .swipeActions(edge: .leading) {
                                        Button {
                                            state.input = record.sourceURL.absoluteString
                                            state.selectedTab = 0
                                            Task { await state.parse() }
                                        } label: {
                                            Label("打开", systemImage: "arrow.up.right.square")
                                        }
                                        .tint(Theme.indigo)
                                    }
                            }
                        }
                        .listStyle(.plain)
                        .background(Color(uiColor: .systemGroupedBackground))
                    }
                }
            }
            .navigationTitle("历史记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !state.history.records.isEmpty {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("清空") { showClearConfirm = true }
                            .foregroundStyle(.red)
                            .disabled(isClearing)
                    }
                }
            }
            .alert("清空全部历史记录？", isPresented: $showClearConfirm) {
                Button("清空 \(state.history.records.count) 条记录", role: .destructive) {
                    clearNow()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("只删本地记录，相册里已经保存的文件不受影响。")
            }
        }
    }

    /// 两拍清空：这一帧先把列表换成空状态，下一拍再真正删数据。
    /// 这样 SwiftUI 卸载 List 和清空数组不在同一帧里抢时间。
    private func clearNow() {
        // isClearing 只是防连点的节流阀，不能让它卡住就永远清不掉 ——
        // 真出现过「按钮点了没反应」，所以这里给一条无条件放行的路
        if isClearing {
            state.history.clear()
            return
        }

        isClearing = true                      // 第一拍：界面切到空状态，List 整体卸载
        DispatchQueue.main.async {
            state.history.clear()              // 第二拍：这时候已经没有 row 要 diff 了
            isClearing = false
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(Theme.soft)
                    .frame(width: 88, height: 88)
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(Theme.indigo.opacity(0.7))
            }
            Text("还没有解析记录")
                .font(.headline)
            Text("回到「解析」页，粘贴一条分享链接试试")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
    }
}

struct HistoryRow: View {

    let record: ParseResult
    @EnvironmentObject private var state: AppState

    /// 在 init 里算一次就好。
    /// 原来写成计算属性，body 每次重算都要把 allCases 遍历一遍 ——
    /// 两百行一起刷新时这点开销会叠起来。
    private let platform: MediaPlatform

    init(record: ParseResult) {
        self.record = record
        self.platform = MediaPlatform.allCases.first { $0.displayName == record.platform } ?? .unknown
    }

    var body: some View {
        Button {
            state.input = record.sourceURL.absoluteString
            state.selectedTab = 0
            Task { await state.parse() }
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Theme.platformColor(platform).opacity(0.13))
                        .frame(width: 44, height: 44)
                    Image(systemName: platform.symbolName)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Theme.platformColor(platform))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(record.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text(record.platform)
                        Text("·")
                        Text(record.summary)
                        Text("·")
                        Text(record.createdAt, style: .date)
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .background(.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color(uiColor: .separator).opacity(0.35), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
    }
}
