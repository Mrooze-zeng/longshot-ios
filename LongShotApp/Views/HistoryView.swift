import SwiftUI
import UIKit

struct HistoryView: View {
    @Environment(AppState.self) private var appState
    @State private var formatFilter: OutputFormat?
    @State private var showClearConfirm = false

    private var filteredHistory: [LongShotRecord] {
        guard let formatFilter else { return appState.history }
        return appState.history.filter { $0.format == formatFilter }
    }

    var body: some View {
        NavigationStack {
            Group {
                if appState.history.isEmpty {
                    ContentUnavailableView(
                        "暂无长截图记录",
                        systemImage: "photo.stack",
                        description: Text("录屏长截屏完成后会自动保存；相册多图在点击「保存相册」后会保存在这里。")
                    )
                } else {
                    List {
                        Section {
                            Picker("格式筛选", selection: $formatFilter) {
                                Text("全部").tag(OutputFormat?.none)
                                ForEach(OutputFormat.allCases) { fmt in
                                    Text(fmt.rawValue.uppercased()).tag(OutputFormat?.some(fmt))
                                }
                            }
                            .pickerStyle(.segmented)
                            .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                        }

                        Section {
                            ForEach(filteredHistory) { record in
                                HStack(spacing: 12) {
                                    Button {
                                        appState.openHistoryRecord(record)
                                    } label: {
                                        HistoryRowContent(record: record)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    let url = AppGroupStore.shared.outputURL(for: record.fileName)
                                    ShareLink(item: url) {
                                        Image(systemName: "square.and.arrow.up")
                                            .foregroundStyle(.secondary)
                                            .frame(width: 36, height: 36)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.borderless)
                                }
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) {
                                        appState.deleteRecord(record)
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                            }
                        } footer: {
                            let totalText = ByteCountFormatter.string(
                                fromByteCount: appState.totalHistoryBytes,
                                countStyle: .file
                            )
                            Text("共 \(appState.history.count) 条记录，占用存储 \(totalText)。")
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("历史记录")
            .toolbar {
                if !appState.history.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(role: .destructive) {
                            showClearConfirm = true
                        } label: {
                            Label("清空", systemImage: "trash")
                        }
                    }
                }
            }
            .confirmationDialog("确定清空全部历史长截图？", isPresented: $showClearConfirm, titleVisibility: .visible) {
                Button("清空全部", role: .destructive) {
                    appState.clearAllHistory()
                }
                Button("取消", role: .cancel) {}
            }
            .refreshable {
                appState.refreshSessionState()
            }
        }
    }
}

private struct HistoryRowContent: View {
    let record: LongShotRecord
    @State private var thumbnail: UIImage?

    var body: some View {
        HStack(spacing: 12) {
            thumbnailView
                .frame(width: 52, height: 76)
                .background(Color(.tertiarySystemFill))
                .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 4) {
                Text("\(record.width) × \(record.height) px")
                    .font(.subheadline.weight(.semibold))
                Text("\(record.frameCount) 帧 · \(record.format.rawValue.uppercased()) · \(formattedSize)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(record.createdAt, style: .relative)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .task(id: record.fileName) {
            if let hit = ThumbnailCache.shared.cachedImage(for: record.fileName) {
                thumbnail = hit
                return
            }
            let url = AppGroupStore.shared.outputURL(for: record.fileName)
            thumbnail = await ThumbnailCache.shared.loadThumbnail(at: url, maxPixelSize: 220)
        }
    }

    @ViewBuilder
    private var thumbnailView: some View {
        if let thumbnail {
            Image(uiImage: thumbnail)
                .resizable()
                .scaledToFill()
        } else {
            Image(systemName: "photo")
                .foregroundStyle(.secondary)
        }
    }

    private var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: record.fileSizeBytes, countStyle: .file)
    }
}
