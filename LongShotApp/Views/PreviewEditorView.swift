import SwiftUI
import UIKit
import UniformTypeIdentifiers
import StoreKit
import PhotosUI

struct PreviewEditorView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.requestReview) private var requestReview
    @AppStorage("successfulSaveCount") private var successfulSaveCount = 0

    @State private var isSaving = false
    @State private var savedSuccess = false
    @State private var copiedSuccess = false
    @State private var toastMessage: String?
    @State private var showDeleteConfirm = false
    @State private var canvasEditState = UnifiedCanvasEditState()
    @State private var canvasMode: CanvasEditMode = .view
    @State private var isApplyingCanvasEdits = false
    @State private var originalSnapshot: (data: Data, record: LongShotRecord, persisted: Bool)?
    @State private var editHistoryStack: [(data: Data, record: LongShotRecord, persisted: Bool)] = []
    @State private var draggedItem: AppState.SelectedStitchImage?
    @State private var showReorderStrip = true
    @State private var shareURL: URL?
    @State private var appendPhotoItems: [PhotosPickerItem] = []

    private var canUndoOrRestore: Bool {
        !editHistoryStack.isEmpty || originalSnapshot != nil || canvasEditState.hasChanges
    }

    private var hasToolbarMenuItems: Bool {
        canUndoOrRestore ||
        !appState.lastSourceItems.isEmpty ||
        appState.canSplitActive ||
        (appState.activeIsPersisted && appState.activeRecord != nil)
    }

    var body: some View {
        @Bindable var state = appState

        NavigationStack {
            VStack(spacing: 0) {
                if let data = appState.activeImageData {
                    ScrollView(.vertical, showsIndicators: true) {
                        TiledLongImageView(
                            imageData: data,
                            revisionID: appState.activeRecord?.id ?? ""
                        )
                        .overlay {
                            UnifiedEditCanvasOverlay(
                                editState: $canvasEditState,
                                mode: canvasMode
                            )
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .shadow(color: .black.opacity(0.08), radius: 4, y: 1)
                        .padding(.horizontal, 10)
                        .padding(.top, 52)
                        .padding(.bottom, 12)
                    }
                    .scrollDisabled(canvasMode == .redact || (canvasMode == .crop && canvasEditState.hasCropChanges))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.systemGroupedBackground))
                    .overlay(alignment: .top) {
                        canvasModeSwitcher
                            .padding(.top, 8)
                    }
                    .overlay(alignment: .bottom) {
                        if let toast = toastMessage {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                                Text(toast)
                                    .font(.subheadline.weight(.semibold))
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(.regularMaterial, in: Capsule())
                            .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
                            .padding(.bottom, 16)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .overlay {
                        if appState.isProcessing {
                            ZStack {
                                Color.black.opacity(0.2).ignoresSafeArea()
                                ProgressView("正在重拼…")
                                    .padding(16)
                                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                            }
                        }
                    }
                } else {
                    ContentUnavailableView("无法预览图片", systemImage: "photo.badge.exclamationmark")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                // 裁剪模式下显示紧凑顶部/底部滑块，方便超长图无需滚到底也能快速裁剪
                if canvasMode == .crop {
                    inlineCropSlidersBar
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                // 仅在产生裁剪或打码修改时自动浮现极简确认条，平时不占用画面空间
                if canvasEditState.hasChanges {
                    pendingEditBar
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                // 预览页内直接手指拖动排序 & 继续添加新图的横向缩略图栏（多图导入时展示）
                if showReorderStrip && !state.lastSourceItems.isEmpty {
                    reorderFilmstrip(items: $state.lastSourceItems)
                }

                actionBar
            }
            .navigationTitle(titleText)
            .navigationBarTitleDisplayMode(.inline)
            .task(id: appState.activeRecord?.id) {
                shareURL = appState.activeShareURL()
            }
            .onChange(of: appendPhotoItems) { _, newItems in
                guard !newItems.isEmpty else { return }
                Task {
                    let addedCount = await appState.appendPhotosAndRestitch(newItems)
                    appendPhotoItems = []
                    if addedCount > 0 {
                        originalSnapshot = nil
                        editHistoryStack.removeAll()
                        canvasEditState.reset()
                        canvasMode = .view
                        shareURL = appState.activeShareURL()
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        showToast("已添加 \(addedCount) 张并重拼")
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
                if canUndoOrRestore {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            undoOrClearLatestEdit()
                        } label: {
                            Image(systemName: "arrow.uturn.backward")
                        }
                        .accessibilityLabel("撤销")
                    }
                }
                if hasToolbarMenuItems {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            if canUndoOrRestore {
                                Button {
                                    restoreOriginalImage()
                                } label: {
                                    Label("复原原图", systemImage: "arrow.counterclockwise")
                                }
                                Divider()
                            }
                            if !appState.lastSourceItems.isEmpty {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.2)) { showReorderStrip.toggle() }
                                } label: {
                                    Label(showReorderStrip ? "隐藏排序栏" : "调整图片顺序", systemImage: "arrow.up.arrow.down")
                                }
                            }
                            if appState.canSplitActive {
                                Button {
                                    Task {
                                        await appState.exportActiveAsSplitSegmentsToPhotos()
                                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                                        showToast("已分段保存至相册")
                                    }
                                } label: {
                                    Label("分段保存至相册", systemImage: "square.split.1x2")
                                }
                            }
                            if appState.activeIsPersisted && appState.activeRecord != nil {
                                if !appState.lastSourceItems.isEmpty || appState.canSplitActive {
                                    Divider()
                                }
                                Button(role: .destructive) {
                                    showDeleteConfirm = true
                                } label: {
                                    Label("删除此历史记录", systemImage: "trash")
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .accessibilityLabel("更多操作")
                    }
                }
            }
            .confirmationDialog(
                "确认删除这张长图？",
                isPresented: $showDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button("删除", role: .destructive) {
                    if let record = appState.activeRecord {
                        appState.deleteRecord(record)
                    }
                    appState.activeRecord = nil
                    appState.activeImageData = nil
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            }
        }
    }

    private func reorderFilmstrip(items: Binding<[AppState.SelectedStitchImage]>) -> some View {
        VStack(spacing: 4) {
            Divider()
            HStack {
                Text("拖动缩略图排序（松手自动重拼）")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(appState.lastSourceItems.count) 张")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(appState.lastSourceItems.enumerated()), id: \.element.id) { idx, item in
                        let isDragging = draggedItem?.id == item.id
                        ZStack(alignment: .topLeading) {
                            Image(uiImage: item.previewImage)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 52, height: 74)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(isDragging ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: isDragging ? 2 : 1)
                                )

                            Text("\(idx + 1)")
                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                .foregroundStyle(.white)
                                .frame(width: 18, height: 18)
                                .background(Color.accentColor, in: Circle())
                                .padding(3)
                        }
                        .overlay(alignment: .topTrailing) {
                            if appState.lastSourceItems.count > 1 {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        appState.lastSourceItems.removeAll { $0.id == item.id }
                                    }
                                    Task {
                                        await appState.restitchFromSourceItems()
                                        showToast("已移除并重拼")
                                    }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 16))
                                        .symbolRenderingMode(.palette)
                                        .foregroundStyle(.white, .black.opacity(0.6))
                                }
                                .padding(2)
                            }
                        }
                        .scaleEffect(isDragging ? 0.94 : 1.0)
                        .opacity(isDragging ? 0.7 : 1.0)
                        .onDrag {
                            draggedItem = item
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            return NSItemProvider(object: item.id.uuidString as NSString)
                        }
                        .onDrop(
                            of: [UTType.text],
                            delegate: PreviewStripDropDelegate(
                                targetItem: item,
                                items: items,
                                draggedItem: $draggedItem,
                                onReorderCommitted: {
                                    Task {
                                        await appState.restitchFromSourceItems()
                                        showToast("已按新顺序重拼")
                                    }
                                }
                            )
                        )
                    }

                    // 末尾继续添加新图按钮
                    PhotosPicker(
                        selection: $appendPhotoItems,
                        maxSelectionCount: max(1, 30 - appState.lastSourceItems.count),
                        matching: .images,
                        photoLibrary: .shared()
                    ) {
                        VStack(spacing: 4) {
                            Image(systemName: "plus")
                                .font(.system(size: 18, weight: .semibold))
                            Text("添加")
                                .font(.system(size: 10, weight: .medium))
                        }
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 52, height: 74)
                        .background(
                            Color.accentColor.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(
                                    Color.accentColor.opacity(0.45),
                                    style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(appState.lastSourceItems.count >= 30 || appState.isProcessing)
                    .accessibilityLabel("继续添加新图")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
        }
        .background(Color(.secondarySystemGroupedBackground))
    }

    private var actionBar: some View {
        HStack(spacing: 10) {
            Button {
                guard !isSaving else { return }
                isSaving = true
                Task {
                    if canvasEditState.hasChanges {
                        await commitCanvasEdits(showFeedback: false)
                    }
                    let ok = await appState.saveActiveToPhotos()
                    isSaving = false
                    if ok {
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
                            savedSuccess = true
                        }
                        showToast("已保存到系统相册")
                        successfulSaveCount += 1
                        if successfulSaveCount == 3 {
                            requestReview()
                        }
                        try? await Task.sleep(for: .seconds(2))
                        withAnimation(.easeInOut(duration: 0.2)) {
                            savedSuccess = false
                        }
                    } else {
                        UINotificationFeedbackGenerator().notificationOccurred(.error)
                    }
                }
            } label: {
                Group {
                    if isSaving {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                            Text("保存中…")
                        }
                    } else if savedSuccess {
                        Label("已保存", systemImage: "checkmark.circle.fill")
                    } else {
                        Label("保存相册", systemImage: "square.and.arrow.down")
                    }
                }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(savedSuccess ? .green : .accentColor)
            .controlSize(.regular)
            .disabled(isSaving)

            Button {
                Task {
                    if canvasEditState.hasChanges {
                        await commitCanvasEdits(showFeedback: false)
                    }
                    if let data = appState.activeImageData, let img = UIImage(data: data) {
                        UIPasteboard.general.image = img
                        appState.statusMessage = String(localized: "已复制长截图到剪贴板。")
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
                            copiedSuccess = true
                        }
                        showToast("已复制到剪贴板")
                        try? await Task.sleep(for: .seconds(2))
                        withAnimation(.easeInOut(duration: 0.2)) {
                            copiedSuccess = false
                        }
                    }
                }
            } label: {
                Label(
                    copiedSuccess ? "已复制" : "复制",
                    systemImage: copiedSuccess ? "checkmark.circle.fill" : "doc.on.doc"
                )
                .font(.subheadline)
            }
            .buttonStyle(.bordered)
            .tint(copiedSuccess ? .green : .primary)
            .controlSize(.regular)

            if let shareURL {
                ShareLink(item: shareURL) {
                    Label("分享", systemImage: "square.and.arrow.up")
                        .font(.subheadline)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .background(.bar)
    }

    private var canvasModeSwitcher: some View {
        HStack(spacing: 4) {
            modePill(.view, title: "浏览", icon: "hand.draw")
            modePill(.crop, title: "裁剪", icon: "crop")
            modePill(.redact, title: "打码", icon: "checkerboard.rectangle")
        }
        .padding(4)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
    }

    private func modePill(_ mode: CanvasEditMode, title: LocalizedStringKey, icon: String) -> some View {
        let isSelected = canvasMode == mode
        return Button {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.8)) {
                canvasMode = mode
            }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } label: {
            Label(title, systemImage: icon)
                .font(.caption.weight(isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(isSelected ? Color.accentColor : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var inlineCropSlidersBar: some View {
        VStack(spacing: 6) {
            HStack {
                Text("顶部裁剪")
                Slider(value: $canvasEditState.topRatio, in: 0...max(0.01, 0.85 - canvasEditState.bottomRatio), step: 0.01)
                Text("\(Int((canvasEditState.topRatio * 100).rounded()))%")
                    .monospacedDigit()
                    .frame(width: 34, alignment: .trailing)
            }
            HStack {
                Text("底部裁剪")
                Slider(value: $canvasEditState.bottomRatio, in: 0...max(0.01, 0.85 - canvasEditState.topRatio), step: 0.01)
                Text("\(Int((canvasEditState.bottomRatio * 100).rounded()))%")
                    .monospacedDigit()
                    .frame(width: 34, alignment: .trailing)
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemGroupedBackground))
        .overlay(alignment: .top) { Divider() }
    }

    private var pendingEditBar: some View {
        HStack(spacing: 10) {
            if !canvasEditState.mosaicMasks.isEmpty {
                Picker("", selection: $canvasEditState.redactStyle) {
                    Text("实心").tag(RedactStyle.solid)
                    Text("马赛克").tag(RedactStyle.mosaic)
                }
                .pickerStyle(.segmented)
                .frame(width: 112)
            } else {
                Text(pendingEditSummary)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if !canvasEditState.mosaicMasks.isEmpty {
                Button("撤销") {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        _ = canvasEditState.mosaicMasks.popLast()
                    }
                }
                .font(.caption.weight(.medium))
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Button("重置") {
                withAnimation(.easeInOut(duration: 0.2)) {
                    canvasEditState.reset()
                }
            }
            .font(.caption.weight(.medium))
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                Task { await commitCanvasEdits(showFeedback: true) }
            } label: {
                if isApplyingCanvasEdits {
                    ProgressView().controlSize(.mini).tint(.white)
                } else {
                    Text("应用")
                        .font(.caption.weight(.semibold))
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(isApplyingCanvasEdits)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemGroupedBackground))
        .overlay(alignment: .top) { Divider() }
    }

    private var pendingEditSummary: String {
        guard let record = appState.activeRecord else { return "" }
        let outW = max(1, Int((Double(record.width) * max(0.05, 1.0 - canvasEditState.leftRatio - canvasEditState.rightRatio)).rounded()))
        let outH = max(1, Int((Double(record.height) * max(0.05, 1.0 - canvasEditState.topRatio - canvasEditState.bottomRatio)).rounded()))
        if !canvasEditState.mosaicMasks.isEmpty {
            return "\(outW)×\(outH) · \(canvasEditState.mosaicMasks.count) 处打码"
        }
        return "\(outW)×\(outH) px"
    }

    private func commitCanvasEdits(showFeedback: Bool) async {
        guard canvasEditState.hasChanges,
              let data = appState.activeImageData else {
            return
        }
        isApplyingCanvasEdits = true
        let snapshot = canvasEditState
        let targetFormat = appState.activeRecord?.format ?? appState.settings.outputFormat
        let frameCount = appState.activeRecord?.frameCount ?? 1
        let quality = appState.settings.compressionQuality

        let prevData = data
        let prevRecord = appState.activeRecord
        let prevPersisted = appState.activeIsPersisted

        let result = await Task.detached(priority: .userInitiated) {
            UnifiedCanvasRenderer.apply(
                sourceData: data,
                editState: snapshot,
                outputFormat: targetFormat,
                quality: quality
            )
        }.value

        isApplyingCanvasEdits = false
        guard let result else { return }

        if let prevRecord {
            let entry = (data: prevData, record: prevRecord, persisted: prevPersisted)
            if originalSnapshot == nil {
                originalSnapshot = entry
            }
            editHistoryStack.append(entry)
            // 最多保留 5 步内存快照，防止连续多次编辑占用过多内存
            if editHistoryStack.count > 5 {
                editHistoryStack.removeFirst()
            }
        }

        let updatedRecord = LongShotRecord(
            fileName: "longshot_\(Int(Date().timeIntervalSince1970 * 1000)).\(targetFormat.fileExtension)",
            width: result.width,
            height: result.height,
            frameCount: frameCount,
            format: targetFormat,
            fileSizeBytes: Int64(result.data.count)
        )
        appState.activeImageData = result.data
        appState.activeRecord = updatedRecord
        appState.activeIsPersisted = false
        canvasEditState.reset()
        canvasMode = .view
        shareURL = appState.activeShareURL()

        if showFeedback {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            showToast(String(localized: "已应用编辑"))
        }
    }

    private func undoOrClearLatestEdit() {
        // 优先撤回当前尚未应用的打码或裁剪，再撤回已应用的编辑快照
        if canvasEditState.hasChanges {
            withAnimation(.easeInOut(duration: 0.2)) {
                if !canvasEditState.mosaicMasks.isEmpty {
                    _ = canvasEditState.mosaicMasks.popLast()
                } else {
                    canvasEditState.reset()
                }
            }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            return
        }

        guard let previous = editHistoryStack.popLast() else {
            restoreOriginalImage()
            return
        }
        appState.activeImageData = previous.data
        appState.activeRecord = previous.record
        appState.activeIsPersisted = previous.persisted
        if editHistoryStack.isEmpty {
            originalSnapshot = nil
        }
        shareURL = appState.activeShareURL()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        showToast(String(localized: "已撤销上一步"))
    }

    private func restoreOriginalImage() {
        withAnimation(.easeInOut(duration: 0.2)) {
            canvasEditState.reset()
            canvasMode = .view
        }
        if let original = originalSnapshot {
            appState.activeImageData = original.data
            appState.activeRecord = original.record
            appState.activeIsPersisted = original.persisted
            originalSnapshot = nil
            editHistoryStack.removeAll()
            shareURL = appState.activeShareURL()
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        showToast(String(localized: "已复原原图"))
    }

    private func showToast(_ message: String) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            toastMessage = message
        }
        Task {
            try? await Task.sleep(for: .seconds(2.0))
            if toastMessage == message {
                withAnimation(.easeOut(duration: 0.25)) {
                    toastMessage = nil
                }
            }
        }
    }

    private var titleText: String {
        guard let record = appState.activeRecord else { return "长图预览" }
        return "\(record.width)×\(record.height)"
    }
}

private struct PreviewStripDropDelegate: DropDelegate {
    let targetItem: AppState.SelectedStitchImage
    @Binding var items: [AppState.SelectedStitchImage]
    @Binding var draggedItem: AppState.SelectedStitchImage?
    let onReorderCommitted: () -> Void

    func dropEntered(info: DropInfo) {
        guard let dragged = draggedItem,
              dragged.id != targetItem.id,
              let fromIndex = items.firstIndex(where: { $0.id == dragged.id }),
              let toIndex = items.firstIndex(where: { $0.id == targetItem.id }) else {
            return
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
            items.move(
                fromOffsets: IndexSet(integer: fromIndex),
                toOffset: toIndex > fromIndex ? toIndex + 1 : toIndex
            )
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggedItem = nil
        onReorderCommitted()
        return true
    }
}
