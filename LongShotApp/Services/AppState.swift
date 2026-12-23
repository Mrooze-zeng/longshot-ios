import Foundation
import SwiftUI
import PhotosUI
import UIKit
import UserNotifications

@Observable
@MainActor
final class AppState {
    enum Tab: Hashable {
        case home
        case history
        case settings
    }

    var selectedTab: Tab = .home
    var settings: StitchSettings
    var sessionState: CaptureSessionState
    var history: [LongShotRecord]

    var isProcessing = false
    var statusMessage: String?
    var errorMessage: String?

    /// 当前预览编辑器展示的长图结果
    var activeRecord: LongShotRecord?
    var activeImageData: Data?
    var activeIsPersisted = false
    var showPreviewSheet = false

    /// 多图导入排序队列
    struct SelectedStitchImage: Identifiable, Equatable {
        let id = UUID()
        let cgImage: CGImage
        let previewImage: UIImage

        static func == (lhs: SelectedStitchImage, rhs: SelectedStitchImage) -> Bool {
            lhs.id == rhs.id
        }
    }
    var pendingReorderImages: [SelectedStitchImage] = []
    var showReorderSheet = false

    /// 供重拼使用的当前输入图片（仅内存保留最近一次操作）
    private var lastSourceImages: [CGImage] = []
    /// 供预览页内直接拖拽排序的源图队列
    var lastSourceItems: [SelectedStitchImage] = []

    /// 触发隐藏的 ReplayKit 广播选择器按钮信号计数
    var broadcastPickerTriggerCount = 0

    private let store = AppGroupStore.shared
    private var darwinRegistered = false

    init() {
        self.settings = AppGroupStore.shared.loadSettings()
        self.sessionState = AppGroupStore.shared.loadSessionState()
        self.history = AppGroupStore.shared.loadHistory()
        registerDarwinObservers()
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    deinit {
        let ptr = Unmanaged.passUnretained(self).toOpaque()
        DarwinNotifier.shared.removeObserver(observer: ptr)
    }

    // MARK: - Darwin Notifications

    private func registerDarwinObservers() {
        guard !darwinRegistered else { return }
        darwinRegistered = true
        let ptr = Unmanaged.passUnretained(self).toOpaque()

        let callback: CFNotificationCallback = { _, observer, _, _, _ in
            guard let observer else { return }
            let state = Unmanaged<AppState>.fromOpaque(observer).takeUnretainedValue()
            Task { @MainActor in
                state.refreshSessionState()
            }
        }

        DarwinNotifier.shared.addObserver(
            name: AppConstants.DarwinNotification.captureStarted,
            observer: ptr,
            callback: callback
        )
        DarwinNotifier.shared.addObserver(
            name: AppConstants.DarwinNotification.frameCaptured,
            observer: ptr,
            callback: callback
        )
        DarwinNotifier.shared.addObserver(
            name: AppConstants.DarwinNotification.captureFinished,
            observer: ptr,
            callback: callback
        )
    }

    func refreshSessionState() {
        var loaded = store.loadSessionState()
        // 若待拼接缓存文件已被删除，自动复位为 idle
        if loaded.status == .pendingStitch &&
           (loaded.frameCount == 0 || store.frameURLs(for: loaded.sessionID).isEmpty) {
            loaded = .idle
            store.saveSessionState(.idle)
        }
        sessionState = loaded
        history = store.loadHistory()
    }

    func updateSettings(_ newSettings: StitchSettings) {
        settings = newSettings
        store.saveSettings(newSettings)
    }

    // MARK: - Launch & Trigger Handling

    func handleSceneActive() {
        refreshSessionState()

        let trigger = store.consumePendingTrigger()
        switch trigger {
        case .startBroadcast:
            selectedTab = .home
            triggerBroadcastPicker()
        case .stitchRecentScreenshots:
            selectedTab = .home
            triggerBroadcastPicker()
        case .stitchPendingSession:
            selectedTab = .home
            Task { await stitchPendingSessionIfAvailable() }
        case .openHistory:
            selectedTab = .history
        case .none:
            // 如果刚从录屏返回且存在待拼接帧，自动开始拼接并打开预览编辑器
            if sessionState.status == .pendingStitch && sessionState.frameCount > 0 && !isProcessing {
                selectedTab = .home
                Task { await stitchPendingSessionIfAvailable() }
            }
        }
    }

    func handleOpenURL(_ url: URL) {
        guard url.scheme == AppConstants.URLScheme.scheme else { return }
        switch url.host {
        case "start-capture":
            selectedTab = .home
            triggerBroadcastPicker()
        case "stitch-recent":
            selectedTab = .home
            triggerBroadcastPicker()
        case "stitch-pending":
            selectedTab = .home
            Task { await stitchPendingSessionIfAvailable() }
        case "history":
            selectedTab = .history
        default:
            break
        }
    }

    func triggerBroadcastPicker() {
        selectedTab = .home
        broadcastPickerTriggerCount += 1
    }

    // MARK: - Stitching Pipelines

    func stitchPendingSessionIfAvailable() async {
        refreshSessionState()
        guard sessionState.frameCount > 0 else {
            errorMessage = String(localized: "当前没有可拼接的录屏帧。")
            return
        }

        let currentSessionID = sessionState.sessionID
        let urls = store.frameURLs(for: currentSessionID)
        guard !urls.isEmpty else {
            errorMessage = String(localized: "未找到录屏缓存帧文件，请重新录制。")
            sessionState = .idle
            store.saveSessionState(.idle)
            return
        }

        isProcessing = true
        statusMessage = String(localized: "正在智能识别重叠并拼接 \(urls.count) 帧…")
        defer { isProcessing = false }

        do {
            var images: [CGImage] = []
            for url in urls {
                if let img = UIImage(contentsOfFile: url.path)?.normalizedCGImage() {
                    images.append(img)
                }
            }
            guard !images.isEmpty else {
                throw ImageStitcherError.invalidImage
            }

            lastSourceImages = images
            lastSourceItems = []
            let output = try await runStitch(
                images: images,
                settings: settings,
                trimBroadcastTransitionFrames: true
            )
            let previewRecord = makeTransientRecord(for: output)

            if settings.autoCleanTempFrames {
                store.cleanupSession(currentSessionID)
            }
            sessionState = .idle
            store.saveSessionState(.idle)

            activeRecord = previewRecord
            activeImageData = output.data
            activeIsPersisted = false
            // 录屏合成结果自动保存到历史记录，避免误关预览丢失录屏长图
            persistActiveToHistoryIfNeeded()
            showPreviewSheet = true
            statusMessage = String(localized: "已生成长图并保存到历史记录（\(output.width)×\(output.height) px，\(output.frameCount) 帧）。")

            if settings.autoSaveToPhotos {
                try? await PhotoLibraryService.saveImageDataToPhotos(output.data, fileExtension: output.format.fileExtension)
                statusMessage = String(localized: "长图已生成并自动保存到相册与历史记录。")
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func discardPendingSession() {
        let id = sessionState.sessionID
        if id != "idle" {
            store.cleanupSession(id)
        }
        sessionState = .idle
        store.saveSessionState(.idle)
        statusMessage = String(localized: "已清空待拼接缓存。")
    }

    /// 加载所选图片后直接智能拼接并进入预览页（在预览页底部缩略图栏可直接手指拖动排序并实时重拼）
    func loadPhotosForReorder(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        isProcessing = true
        statusMessage = String(localized: "正在加载所选的 \(items.count) 张图片…")
        defer { isProcessing = false }

        do {
            var loaded: [SelectedStitchImage] = []
            for item in items {
                if let data = try await item.loadTransferable(type: Data.self),
                   let uiImage = UIImage(data: data),
                   let cg = uiImage.normalizedCGImage() {
                    let previewMaxW: CGFloat = 600
                    let aspect = uiImage.size.width > 0 ? uiImage.size.height / uiImage.size.width : 1
                    let targetSize = CGSize(width: previewMaxW, height: max(1, previewMaxW * aspect))
                    let preview = uiImage.preparingThumbnail(of: targetSize) ?? uiImage
                    loaded.append(SelectedStitchImage(cgImage: cg, previewImage: preview))
                }
            }
            guard !loaded.isEmpty else {
                throw ImageStitcherError.invalidImage
            }
            lastSourceItems = loaded
            await stitchOrderedImages(loaded.map(\.cgImage))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// 在预览页继续添加新图片，追加到源列表并立即重拼
    @discardableResult
    func appendPhotosAndRestitch(_ items: [PhotosPickerItem]) async -> Int {
        guard !items.isEmpty else { return 0 }
        isProcessing = true
        statusMessage = String(localized: "正在加载新增的 \(items.count) 张图片…")
        defer { isProcessing = false }

        do {
            var loaded: [SelectedStitchImage] = []
            for item in items {
                if let data = try await item.loadTransferable(type: Data.self),
                   let uiImage = UIImage(data: data),
                   let cg = uiImage.normalizedCGImage() {
                    let previewMaxW: CGFloat = 600
                    let aspect = uiImage.size.width > 0 ? uiImage.size.height / uiImage.size.width : 1
                    let targetSize = CGSize(width: previewMaxW, height: max(1, previewMaxW * aspect))
                    let preview = uiImage.preparingThumbnail(of: targetSize) ?? uiImage
                    loaded.append(SelectedStitchImage(cgImage: cg, previewImage: preview))
                }
            }
            guard !loaded.isEmpty else {
                throw ImageStitcherError.invalidImage
            }
            lastSourceItems.append(contentsOf: loaded)
            await restitchFromSourceItems()
            return loaded.count
        } catch {
            errorMessage = error.localizedDescription
            return 0
        }
    }

    /// 预览页内拖拽调整顺序后立即重拼并更新画布
    func restitchFromSourceItems() async {
        let images = lastSourceItems.map(\.cgImage)
        guard !images.isEmpty else { return }
        isProcessing = true
        defer { isProcessing = false }

        do {
            lastSourceImages = images
            let output = try await runStitch(images: images, settings: settings)
            let previewRecord = makeTransientRecord(for: output)
            activeRecord = previewRecord
            activeImageData = output.data
            activeIsPersisted = false
            statusMessage = String(localized: "已按新顺序重新拼接（\(output.frameCount) 帧）。")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// 按用户排序后的图片顺序执行智能拼接
    func stitchOrderedImages(_ images: [CGImage]) async {
        guard !images.isEmpty else { return }
        isProcessing = true
        statusMessage = String(localized: "正在智能识别重叠并拼接 \(images.count) 张图片…")
        defer { isProcessing = false }

        do {
            lastSourceImages = images
            let output = try await runStitch(images: images, settings: settings)
            let previewRecord = makeTransientRecord(for: output)

            activeRecord = previewRecord
            activeImageData = output.data
            activeIsPersisted = false
            pendingReorderImages = []
            showPreviewSheet = true
            statusMessage = String(localized: "拼接预览已生成（\(output.frameCount) 帧）。")

            if settings.autoSaveToPhotos {
                try? await PhotoLibraryService.saveImageDataToPhotos(output.data, fileExtension: output.format.fileExtension)
                persistActiveToHistoryIfNeeded()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    var canSplitActive: Bool {
        guard let record = activeRecord else { return false }
        return record.height > settings.splitSegmentHeightPx
    }

    func exportActiveAsSplitSegmentsToPhotos() async {
        guard let data = activeImageData, let record = activeRecord else { return }
        isProcessing = true
        statusMessage = String(localized: "正在分段导出超长截图…")
        defer { isProcessing = false }

        do {
            let segments = try await Task.detached(priority: .userInitiated) { [settings] in
                try ImageStitcher.split(
                    imageData: data,
                    maxSegmentHeightPx: settings.splitSegmentHeightPx,
                    format: record.format,
                    quality: settings.compressionQuality
                )
            }.value

            for seg in segments {
                try await PhotoLibraryService.saveImageDataToPhotos(
                    seg.data,
                    fileExtension: seg.format.fileExtension
                )
            }
            statusMessage = String(localized: "已分段保存 \(segments.count) 张清晰长图到系统相册。")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func openHistoryRecord(_ record: LongShotRecord) {
        let url = store.outputURL(for: record.fileName)
        guard let data = try? Data(contentsOf: url) else {
            errorMessage = String(localized: "文件不存在或已被移除。")
            return
        }
        lastSourceImages = []
        lastSourceItems = []
        activeRecord = record
        activeImageData = data
        activeIsPersisted = true
        showPreviewSheet = true
    }

    func deleteRecord(_ record: LongShotRecord) {
        ThumbnailCache.shared.remove(for: record.fileName)
        store.deleteRecord(record)
        history = store.loadHistory()
    }

    func clearAllHistory() {
        ThumbnailCache.shared.clear()
        store.clearAllHistory()
        history = []
        statusMessage = String(localized: "已清空全部历史记录。")
    }

    var totalHistoryBytes: Int64 {
        store.totalHistoryBytes()
    }

    @discardableResult
    func saveActiveToPhotos() async -> Bool {
        guard let data = activeImageData, let record = activeRecord else { return false }
        do {
            try await PhotoLibraryService.saveImageDataToPhotos(data, fileExtension: record.format.fileExtension)
            persistActiveToHistoryIfNeeded()
            statusMessage = String(localized: "已保存到系统相册。")
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// 供分享功能使用：若未落盘历史，则写入临时文件避免污染历史记录
    func activeShareURL() -> URL? {
        guard let data = activeImageData, let record = activeRecord else { return nil }
        if activeIsPersisted {
            return store.outputURL(for: record.fileName)
        }
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(record.fileName)
        try? data.write(to: tempURL, options: .atomic)
        return tempURL
    }

    // MARK: - Helpers

    private func makeTransientRecord(for output: StitchOutput) -> LongShotRecord {
        let fileName = "longshot_\(Int(Date().timeIntervalSince1970 * 1000)).\(output.format.fileExtension)"
        return LongShotRecord(
            fileName: fileName,
            width: output.width,
            height: output.height,
            frameCount: output.frameCount,
            format: output.format,
            fileSizeBytes: Int64(output.data.count)
        )
    }

    private func persistActiveToHistoryIfNeeded() {
        guard !activeIsPersisted,
              let record = activeRecord,
              let data = activeImageData else {
            return
        }
        let url = store.outputURL(for: record.fileName)
        guard (try? data.write(to: url, options: .atomic)) != nil else {
            return
        }
        store.appendRecord(record)
        history = store.loadHistory()
        activeIsPersisted = true
    }

    private func runStitch(
        images: [CGImage],
        settings: StitchSettings,
        trimBroadcastTransitionFrames: Bool = false
    ) async throws -> StitchOutput {
        try await Task.detached(priority: .userInitiated) {
            try ImageStitcher.stitch(
                images: images,
                settings: settings,
                trimBroadcastTransitionFrames: trimBroadcastTransitionFrames
            )
        }.value
    }

    private func persistOutput(_ output: StitchOutput) throws -> LongShotRecord {
        let fileName = "longshot_\(Int(Date().timeIntervalSince1970 * 1000)).\(output.format.fileExtension)"
        let url = store.outputURL(for: fileName)
        try output.data.write(to: url, options: .atomic)

        let record = LongShotRecord(
            fileName: fileName,
            width: output.width,
            height: output.height,
            frameCount: output.frameCount,
            format: output.format,
            fileSizeBytes: Int64(output.data.count)
        )
        store.appendRecord(record)
        history = store.loadHistory()
        return record
    }
}
