import ReplayKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import UserNotifications
import os

/// ReplayKit 录屏广播扩展。
/// 严格遵守 iOS 扩展 50MB 内存硬上限：
/// - 每帧在 autoreleasepool 内先通过 CIImage 缩放至 96px 灰度图做变化检测（丢弃帧仅占 <30KB 内存）
/// - 正确应用 `RPVideoSampleOrientationKey` 画面方向
/// - 仅将发生明显滚动的帧以高质量 JPEG (0.95) 写入 App Group 磁盘，停止后发送通知横幅并由主 App 自动精拼
final class SampleHandler: RPBroadcastSampleHandler, @unchecked Sendable {
    private let ciContext = CIContext(options: [.cacheIntermediates: false])
    private let store = AppGroupStore.shared

    private var sessionState = CaptureSessionState.idle
    private var settings = StitchSettings.default
    private var lastSignature: OverlapDetector.GrayscaleSignature?
    private var lastSaveTimestamp: TimeInterval = 0
    private var isProcessingFrame = false
    private var didReachFrameLimit = false
    private let minSaveInterval: TimeInterval = 0.18

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        settings = store.loadSettings()
        lastSignature = nil
        lastSaveTimestamp = 0
        didReachFrameLimit = false

        let now = Date()
        let sessionID = "rec_\(Int(now.timeIntervalSince1970))"
        sessionState = CaptureSessionState(
            sessionID: sessionID,
            status: .recording,
            frameCount: 0,
            droppedDuplicateCount: 0,
            startedAt: now,
            updatedAt: now
        )
        store.saveSessionState(sessionState)
        DarwinNotifier.shared.post(AppConstants.DarwinNotification.captureStarted)
    }

    override func broadcastPaused() {
        store.saveSessionState(sessionState)
    }

    override func broadcastResumed() {
        settings = store.loadSettings()
        store.saveSessionState(sessionState)
    }

    override func broadcastFinished() {
        sessionState.updatedAt = Date()
        if sessionState.frameCount > 0 {
            sessionState.status = .pendingStitch
            postFinishedNotification(frameCount: sessionState.frameCount)
        } else {
            sessionState.status = .idle
            store.cleanupSession(sessionState.sessionID)
        }
        store.saveSessionState(sessionState)
        lastSignature = nil
        DarwinNotifier.shared.post(AppConstants.DarwinNotification.captureFinished)
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video else { return }
        guard !isProcessingFrame else { return }

        let now = Date().timeIntervalSince1970
        // 内存水位保护：扩展硬上限约 50MB，剩余不足 10MB 时跳过新帧，低于 18MB 时放宽采样间隔
        let availableMemory = os_proc_available_memory()
        if availableMemory > 0 {
            if availableMemory < 10 * 1024 * 1024 && sessionState.frameCount > 0 {
                return
            }
            let adaptiveInterval: TimeInterval = availableMemory < 18 * 1024 * 1024 ? 0.45 : minSaveInterval
            if now - lastSaveTimestamp < adaptiveInterval && sessionState.frameCount > 0 {
                return
            }
        } else if now - lastSaveTimestamp < minSaveInterval && sessionState.frameCount > 0 {
            return
        }

        isProcessingFrame = true
        defer { isProcessingFrame = false }

        autoreleasepool {
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

            var ciImage = CIImage(cvPixelBuffer: pixelBuffer)
            if let orientationAttachment = CMGetAttachment(
                sampleBuffer,
                key: RPVideoSampleOrientationKey as CFString,
                attachmentModeOut: nil
            ) as? NSNumber,
               let orientation = CGImagePropertyOrientation(rawValue: orientationAttachment.uint32Value),
               orientation != .up {
                ciImage = ciImage.oriented(orientation)
            }

            let rect = ciImage.extent
            guard rect.width > 0, rect.height > 0 else { return }

            let thumbScale = min(1.0, 96.0 / rect.width)
            let thumbCI = ciImage.transformed(by: CGAffineTransform(scaleX: thumbScale, y: thumbScale))
            guard let thumbCG = ciContext.createCGImage(thumbCI, from: thumbCI.extent),
                  let rawSig = OverlapDetector.makeSignature(from: thumbCG, targetWidth: 96) else {
                return
            }

            let signature = OverlapDetector.GrayscaleSignature(
                width: rawSig.width,
                height: rawSig.height,
                originalWidth: Int(rect.width.rounded()),
                originalHeight: Int(rect.height.rounded()),
                pixels: rawSig.pixels,
                rowMeans: rawSig.rowMeans
            )

            var shouldSave = false
            if let prev = lastSignature {
                let diff = OverlapDetector.contentDifference(
                    between: prev,
                    and: signature,
                    topIgnoreRatio: settings.topIgnoreRatio,
                    bottomIgnoreRatio: settings.bottomIgnoreRatio
                )
                if diff >= settings.frameChangeThreshold {
                    shouldSave = true
                } else {
                    sessionState.droppedDuplicateCount += 1
                }
            } else {
                shouldSave = true
            }

            guard shouldSave else { return }

            guard sessionState.frameCount < CaptureSessionState.maxFrameCount else {
                if !didReachFrameLimit {
                    didReachFrameLimit = true
                    sessionState.updatedAt = Date()
                    store.saveSessionState(sessionState)
                    postFrameLimitNotification()
                }
                return
            }

            guard let cgImage = ciContext.createCGImage(ciImage, from: rect) else {
                return
            }

            let nextIndex = sessionState.frameCount + 1
            let fileName = String(format: "frame_%04d.jpg", nextIndex)
            let frameURL = store.framesDirectory(for: sessionState.sessionID)
                .appendingPathComponent(fileName)

            if writeJPEG(cgImage, to: frameURL, quality: 0.95) {
                sessionState.frameCount = nextIndex
                sessionState.updatedAt = Date()
                lastSignature = signature
                lastSaveTimestamp = now
                store.saveSessionState(sessionState)
                DarwinNotifier.shared.post(AppConstants.DarwinNotification.frameCaptured)
            }
        }
    }

    private func postFinishedNotification(frameCount: Int) {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "长截屏录制完成")
        content.body = didReachFrameLimit
            ? String(localized: "已采集 \(frameCount) 帧，达到采集上限，后续画面未保存。点按返回应用拼接当前长图。")
            : String(localized: "已采集 \(frameCount) 帧，点按立即返回应用自动拼接长图。")
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        content.userInfo = ["action": "stitch-pending"]

        let request = UNNotificationRequest(
            identifier: "longshot.finished.\(sessionState.sessionID)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    private func postFrameLimitNotification() {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "长截屏已达到采集上限")
        content.body = String(localized: "已采集 \(CaptureSessionState.maxFrameCount) 帧，后续画面未保存。请停止录制并返回应用拼接当前长图。")
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "longshot.frame-limit.\(sessionState.sessionID)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    private func writeJPEG(_ image: CGImage, to url: URL, quality: Double) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return false
        }
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality
        ]
        CGImageDestinationAddImage(dest, image, options as CFDictionary)
        return CGImageDestinationFinalize(dest)
    }
}
