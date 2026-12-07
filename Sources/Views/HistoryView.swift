import SwiftUI
import UIKit

struct HistoryView: View {

    @EnvironmentObject private var state: AppState

    var body: some View {
        NavigationStack {
            Group {
                if state.history.records.isEmpty {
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
            .navigationTitle("历史记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !state.history.records.isEmpty {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("清空") { state.history.clear() }
                            .foregroundStyle(.red)
                    }
                }
            }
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

    private var platform: MediaPlatform {
        MediaPlatform.allCases.first { $0.displayName == record.platform } ?? .unknown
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
