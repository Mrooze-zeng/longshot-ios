import SwiftUI
import PhotosUI

struct HomeView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var showControlGuide = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    heroCaptureCard

                    if appState.sessionState.status == .pendingStitch && appState.sessionState.frameCount > 0 {
                        pendingSessionCard
                    }

                    quickActionGrid

                    controlCenterTipRow

                    if !appState.history.isEmpty {
                        recentPreviewSection
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("长截屏")
            .overlay {
                if appState.isProcessing {
                    processingOverlay
                }
            }
            .onChange(of: selectedPhotoItems) { _, newItems in
                guard !newItems.isEmpty else { return }
                Task {
                    await appState.loadPhotosForReorder(newItems)
                    selectedPhotoItems = []
                }
            }
            .sheet(isPresented: $showControlGuide) {
                ControlGuideSheetView()
            }
        }
    }

    private var heroCaptureCard: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if appState.sessionState.status == .recording {
                        Circle()
                            .fill(.red)
                            .frame(width: 8, height: 8)
                    }
                    Text(captureTitle)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.white)
                }

                Text(captureSubtitle)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.86))
                    .lineLimit(2)
            }

            Spacer(minLength: 8)

            ZStack {
                RoundedRectangle(cornerRadius: 18)
                    .fill(.white.opacity(0.22))
                    .frame(width: 64, height: 64)
                BroadcastPickerView(
                    preferredExtension: AppConstants.broadcastExtensionBundleID,
                    triggerCount: appState.broadcastPickerTriggerCount
                )
                .frame(width: 52, height: 52)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 22)
        .background(
            LinearGradient(
                colors: colorScheme == .dark
                    ? [Color(red: 0.20, green: 0.30, blue: 0.72), Color(red: 0.19, green: 0.17, blue: 0.48)]
                    : [Color.accentColor, Color.indigo],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 22)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22)
                .stroke(.white.opacity(colorScheme == .dark ? 0.14 : 0.0), lineWidth: 1)
        )
    }

    private var captureTitle: String {
        guard appState.sessionState.status == .recording else {
            return String(localized: "滚动长截屏")
        }
        if appState.sessionState.frameCount >= CaptureSessionState.maxFrameCount {
            return String(localized: "正在录制 · 已达采集上限（\(CaptureSessionState.maxFrameCount) 帧）")
        }
        return String(localized: "正在录制 · \(appState.sessionState.frameCount) 帧")
    }

    private var captureSubtitle: String {
        if appState.sessionState.status == .recording,
           appState.sessionState.frameCount >= CaptureSessionState.maxFrameCount {
            return String(localized: "已达采集上限，请停止录制并返回应用拼接。")
        }
        return String(localized: "点击右侧圆钮开启录屏，切到目标页面缓慢滑动")
    }

    private var pendingSessionCard: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("待合成录屏")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
                Text("已采集 \(appState.sessionState.frameCount) 帧")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button("丢弃", role: .destructive) {
                appState.discardPendingSession()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                Task { await appState.stitchPendingSessionIfAvailable() }
            } label: {
                Text("立即合成")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.orange.opacity(0.35), lineWidth: 1)
        )
    }

    private var quickActionGrid: some View {
        PhotosPicker(
            selection: $selectedPhotoItems,
            maxSelectionCount: 30,
            matching: .images,
            photoLibrary: .shared()
        ) {
            ImportPhotosTile()
        }
        .buttonStyle(.plain)
    }

    private var controlCenterTipRow: some View {
        Button {
            showControlGuide = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "switch.2")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(Color.indigo, in: RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 1) {
                    Text("下拉控制中心一键长截屏")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    Text("查看添加步骤")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    private var recentPreviewSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("最近生成")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("全部") {
                    appState.selectedTab = .history
                }
                .font(.caption.weight(.medium))
            }
            .padding(.horizontal, 4)

            VStack(spacing: 0) {
                ForEach(Array(appState.history.prefix(3).enumerated()), id: \.element.id) { idx, record in
                    HStack(spacing: 10) {
                        Button {
                            appState.openHistoryRecord(record)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "photo.fill")
                                    .font(.body)
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 36, height: 36)
                                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))

                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(record.width) × \(record.height)")
                                        .font(.subheadline.monospacedDigit().weight(.medium))
                                        .foregroundStyle(.primary)
                                    Text("\(record.frameCount) 帧 · \(record.format.rawValue.uppercased())")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button(role: .destructive) {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.easeInOut(duration: 0.22)) {
                                appState.deleteRecord(record)
                            }
                        } label: {
                            Image(systemName: "trash")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(width: 32, height: 32)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("删除")
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    if idx < min(3, appState.history.count) - 1 {
                        Divider().padding(.leading, 62)
                    }
                }
            }
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private var processingOverlay: some View {
        ZStack {
            Color.black.opacity(0.28).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.large)
                Text(appState.statusMessage ?? "正在处理…")
                    .font(.subheadline.weight(.medium))
            }
            .padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
    }

}

private struct ImportPhotosTile: View {
    nonisolated init() {}

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.blue)
                .frame(width: 40, height: 40)
                .background(Color.blue.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 2) {
                Text("相册多图导入")
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text("选择多张截图后，可在预览页直接拖动排序")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct ControlGuideSheetView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    compactStep(1, title: "下拉打开控制中心", detail: "从屏幕右上角向下轻扫")
                    compactStep(2, title: "长按「屏幕录制」", detail: "打开录屏应用选择列表")
                    compactStep(3, title: "选择「长截屏录屏」", detail: "点击「开始共享」即可开录")
                } footer: {
                    Text("停止录屏后会弹出完成通知，点按即可自动合成长图。")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("控制中心设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func compactStep(_ number: Int, title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            Text("\(number)")
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Color.accentColor, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
