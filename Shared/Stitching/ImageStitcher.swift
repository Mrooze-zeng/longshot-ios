import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

public enum ImageStitcherError: LocalizedError {
    case emptyInput
    case invalidImage
    case contextCreationFailed
    case encodingFailed

    public var errorDescription: String? {
        switch self {
        case .emptyInput:
            String(localized: "没有可供拼接的截图。")
        case .invalidImage:
            String(localized: "无法解析其中一张截图。")
        case .contextCreationFailed:
            String(localized: "无法创建长图画布（可能超出可用内存）。")
        case .encodingFailed:
            String(localized: "编码导出长图失败。")
        }
    }
}

public struct StitchOutput: Sendable {
    public let data: Data
    public let width: Int
    public let height: Int
    public let frameCount: Int
    public let format: OutputFormat
}

public enum ImageStitcher {
    /// 将一组图片文件 URL 拼接成单张长图
    public static func stitch(
        imageURLs: [URL],
        settings: StitchSettings = .default,
        trimBroadcastTransitionFrames: Bool = false
    ) throws -> StitchOutput {
        guard !imageURLs.isEmpty else {
            throw ImageStitcherError.emptyInput
        }

        let images: [CGImage] = try imageURLs.map { url in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                throw ImageStitcherError.invalidImage
            }
            return cgImage
        }

        return try stitch(
            images: images,
            settings: settings,
            trimBroadcastTransitionFrames: trimBroadcastTransitionFrames
        )
    }

    /// 将一组 CGImage 纵向拼接成单张长图（两阶段像素级精对齐 + 最佳安全切线 + Display P3 色彩保留）
    public static func stitch(
        images: [CGImage],
        settings: StitchSettings = .default,
        trimBroadcastTransitionFrames: Bool = false
    ) throws -> StitchOutput {
        guard !images.isEmpty else {
            throw ImageStitcherError.emptyInput
        }

        // 单张图直接编码返回
        if images.count == 1 {
            let single = images[0]
            let data = try encode(single, format: settings.outputFormat, quality: settings.compressionQuality)
            return StitchOutput(
                data: data,
                width: single.width,
                height: single.height,
                frameCount: 1,
                format: settings.outputFormat
            )
        }

        // 1. 多核并行生成 160px 高清晰灰度签名（抗锯齿，用于多帧固定栏识别与粗搜）
        var workingImages = images
        var workingSignatures = makeSignaturesConcurrently(for: workingImages, targetWidth: 160)

        // 2. 录屏模式下，自动剔除首尾非滚动过渡帧（如刚启动录屏时的长截屏 App、桌面、控制中心）
        if trimBroadcastTransitionFrames && workingImages.count >= 3 {
            let trimmedRange = findMainScrollingRange(
                signatures: workingSignatures,
                topIgnoreRatio: max(0.10, settings.topIgnoreRatio),
                bottomIgnoreRatio: max(0.08, settings.bottomIgnoreRatio)
            )
            if trimmedRange.count >= 2 && trimmedRange.count < workingImages.count {
                workingImages = Array(workingImages[trimmedRange])
                workingSignatures = Array(workingSignatures[trimmedRange])
            }
        }

        // 2.5. 自动检测滚动方向：若主方向是从下向上（例如微信聊天记录/回翻页面），自动反转为从上到下顺序再拼接
        if workingImages.count >= 2 {
            var upVotes = 0
            var downVotes = 0
            let samplePairs = min(workingSignatures.count - 1, 8)
            for i in 0..<samplePairs {
                guard let a = workingSignatures[i], let b = workingSignatures[i + 1] else { continue }
                if let signedShift = OverlapDetector.estimateSignedShift(
                    previous: a,
                    next: b,
                    topIgnoreRatio: max(0.10, settings.topIgnoreRatio),
                    bottomIgnoreRatio: max(0.08, settings.bottomIgnoreRatio)
                ) {
                    if signedShift > 0 { downVotes += 1 }
                    else if signedShift < 0 { upVotes += 1 }
                }
            }
            if upVotes > downVotes {
                workingImages.reverse()
                workingSignatures.reverse()
            }
        }

        // 3. 多帧共识识别固定顶栏/底栏（容忍状态栏时间跳动、录屏红点与偶发废帧）
        var effectiveTopRatio = settings.topIgnoreRatio
        var effectiveBottomRatio = settings.bottomIgnoreRatio
        if settings.autoDetectFixedChrome {
            let validSigs = workingSignatures.compactMap { $0 }
            if validSigs.count >= 2 {
                let detected = OverlapDetector.detectFixedChrome(signatures: validSigs)
                if detected.topRatio > 0.01 {
                    effectiveTopRatio = min(0.24, max(settings.topIgnoreRatio, detected.topRatio))
                }
                if detected.bottomRatio > 0.01 {
                    effectiveBottomRatio = min(0.18, max(settings.bottomIgnoreRatio, detected.bottomRatio))
                }
            }
        }

        let targetWidth = workingImages[0].width
        struct Placement {
            let image: CGImage
            var sourceCropTop: Int
            var sourceCropBottom: Int
            var destY: Int
            var destHeight: Int
            let scale: Double
        }

        var placements: [Placement] = []

        let bottomCropFirst = Int((Double(workingImages[0].height) * effectiveBottomRatio).rounded())
        let firstKeptHeight = max(1, workingImages[0].height - bottomCropFirst)
        placements.append(
            Placement(
                image: workingImages[0],
                sourceCropTop: 0,
                sourceCropBottom: bottomCropFirst,
                destY: 0,
                destHeight: firstKeptHeight,
                scale: 1.0
            )
        )

        var currentSignature = workingSignatures[0]
        var currentStrip = OverlapDetector.makeVerticalStrip(from: workingImages[0])
        var totalHeight = firstKeptHeight
        var usedFrames = 1

        // 4. 逐帧使用「多条带共识位移检测 + 强鲁棒重复帧剔除」
        for idx in 1..<workingImages.count {
            let nextImg = workingImages[idx]
            let nextBottomIgnore = Int((Double(nextImg.height) * effectiveBottomRatio).rounded())

            var isDuplicate = false
            var matchedShift = false
            var seamPrevY = 0
            var seamNextY = Int((Double(nextImg.height) * effectiveTopRatio).rounded())

            let nextSig = workingSignatures[idx]
            let nextStrip = OverlapDetector.makeVerticalStrip(from: nextImg)

            if let prevSig = currentSignature,
               let nextSig = nextSig {
                if let prevStrip = currentStrip,
                   let nextStrip = nextStrip,
                   prevStrip.width == nextStrip.width {
                    let shift = OverlapDetector.detectContentShiftExact(
                        previousSig: prevSig,
                        nextSig: nextSig,
                        previousStrip: prevStrip,
                        nextStrip: nextStrip,
                        topIgnoreRatio: effectiveTopRatio,
                        bottomIgnoreRatio: effectiveBottomRatio
                    )
                    isDuplicate = shift.isDuplicate
                    matchedShift = shift.isMatched
                    seamPrevY = shift.seamPrevY
                    seamNextY = shift.seamNextY
                } else {
                    let overlap = OverlapDetector.detectVerticalOverlap(
                        previous: prevSig,
                        next: nextSig,
                        topIgnoreRatio: effectiveTopRatio,
                        bottomIgnoreRatio: effectiveBottomRatio
                    )
                    isDuplicate = overlap.isDuplicate
                    if overlap.overlapPixels > 0 {
                        matchedShift = true
                        seamPrevY = max(1, (placements.last?.image.height ?? 1) - Int((Double(placements.last?.image.height ?? 1) * effectiveBottomRatio).rounded()))
                        seamNextY = min(nextImg.height - 1, Int((Double(nextImg.height) * effectiveTopRatio).rounded()) + overlap.overlapPixels)
                    }
                }

                if !isDuplicate {
                    currentSignature = nextSig
                    currentStrip = nextStrip
                }
            }

            if isDuplicate {
                continue
            }

            let scale = Double(targetWidth) / Double(nextImg.width)

            // 使用内容位移直接对齐接缝（自动免疫导航栏折叠/展开、局部动画与悬浮按钮）
            if matchedShift, !placements.isEmpty {
                let lastIdx = placements.count - 1
                let prevItem = placements[lastIdx]
                if prevItem.image.width == nextImg.width && prevItem.scale == 1.0 {
                    let clampedSeamPrevY = max(prevItem.sourceCropTop + 1, min(prevItem.image.height, seamPrevY))
                    let newPrevBottomCrop = prevItem.image.height - clampedSeamPrevY
                    let newPrevDestH = max(1, clampedSeamPrevY - prevItem.sourceCropTop)
                    totalHeight += (newPrevDestH - prevItem.destHeight)
                    placements[lastIdx].sourceCropBottom = newPrevBottomCrop
                    placements[lastIdx].destHeight = newPrevDestH
                }
            }

            let cropTop = min(nextImg.height - 1, max(0, seamNextY))
            let cropBottom = min(nextImg.height - cropTop - 1, nextBottomIgnore)
            let keptSourceH = max(1, nextImg.height - cropTop - cropBottom)
            let scaledDestH = max(1, Int((Double(keptSourceH) * scale).rounded()))

            if totalHeight + scaledDestH > settings.maxOutputHeightPx {
                break
            }

            placements.append(
                Placement(
                    image: nextImg,
                    sourceCropTop: cropTop,
                    sourceCropBottom: cropBottom,
                    destY: totalHeight,
                    destHeight: scaledDestH,
                    scale: scale
                )
            )
            totalHeight += scaledDestH
            usedFrames += 1
        }

        // 5. 恢复实际最后一帧的完整底边（防止末尾存在重复帧导致最后一张图的底栏/底部内容被裁掉）
        if !placements.isEmpty {
            let lastIdx = placements.count - 1
            let restoredBottom = placements[lastIdx].sourceCropBottom
            if restoredBottom > 0 {
                let extraDestH = Int((Double(restoredBottom) * placements[lastIdx].scale).rounded())
                if totalHeight + extraDestH <= settings.maxOutputHeightPx {
                    placements[lastIdx].sourceCropBottom = 0
                    placements[lastIdx].destHeight += extraDestH
                    totalHeight += extraDestH
                }
            }
        }

        // 6. 创建高保真画布（保留源图广色域；若因色彩空间异常或超大分辨率导致内存不足，自动降级色彩空间并等比缩放重试）
        let maxSafePixels = 48_000_000 // ~192 MB RGBA8888 上限，避免 iOS 单块连续内存分配失败
        let baseScale: Double
        if targetWidth * totalHeight > maxSafePixels {
            baseScale = (Double(maxSafePixels) / Double(max(1, targetWidth * totalHeight))).squareRoot()
        } else {
            baseScale = 1.0
        }

        let safeColorSpaces: [CGColorSpace] = {
            var list: [CGColorSpace] = []
            if let srcCS = workingImages[0].colorSpace,
               srcCS.model == .rgb,
               srcCS.supportsOutput,
               srcCS.name != CGColorSpace.extendedSRGB,
               srcCS.name != CGColorSpace.extendedLinearSRGB,
               srcCS.name != CGColorSpace.extendedDisplayP3,
               srcCS.name != CGColorSpace.extendedLinearDisplayP3 {
                list.append(srcCS)
            }
            if let p3 = CGColorSpace(name: CGColorSpace.displayP3) {
                list.append(p3)
            }
            if let srgb = CGColorSpace(name: CGColorSpace.sRGB) {
                list.append(srgb)
            }
            list.append(CGColorSpaceCreateDeviceRGB())
            return list
        }()

        let (context, canvasWidth, canvasHeight, canvasScale) = try createCanvasContext(
            targetWidth: targetWidth,
            totalHeight: totalHeight,
            baseScale: baseScale,
            colorSpaces: safeColorSpaces
        )

        context.interpolationQuality = .high
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: canvasWidth, height: canvasHeight))

        // CoreGraphics 原点在左下角，destY 转换为 bottom-left 坐标，逐帧释放临时裁剪缓存
        for item in placements {
            autoreleasepool {
                let cropRect = CGRect(
                    x: 0,
                    y: item.sourceCropTop,
                    width: item.image.width,
                    height: max(1, item.image.height - item.sourceCropTop - item.sourceCropBottom)
                )
                guard let cropped = item.image.cropping(to: cropRect) else { return }

                let drawY = Double(totalHeight - item.destY - item.destHeight) * canvasScale
                let drawH = Double(item.destHeight) * canvasScale
                context.draw(
                    cropped,
                    in: CGRect(x: 0, y: drawY, width: Double(canvasWidth), height: max(1, drawH))
                )

                // 完全移除每一帧右侧检测到的所有垂直滚动条，仅生成微小修补块避免复制整帧大图
                let indicatorRects = ScrollbarCleaner.detectIndicatorRects(in: cropped)
                if !indicatorRects.isEmpty {
                    let scaleX = Double(canvasWidth) / Double(max(1, cropped.width))
                    let scaleY = max(1, drawH) / Double(max(1, cropped.height))
                    for indicatorRect in indicatorRects {
                        if let patch = ScrollbarCleaner.makeRemovalPatch(in: cropped, rect: indicatorRect) {
                            let patchX = patch.rect.minX * scaleX
                            let patchW = patch.rect.width * scaleX
                            let patchH = patch.rect.height * scaleY
                            let patchY = drawY + Double(cropped.height - Int(patch.rect.maxY)) * scaleY
                            context.draw(patch.image, in: CGRect(x: patchX, y: patchY, width: patchW, height: patchH))
                        }
                    }
                }
            }
        }

        guard let stitched = context.makeImage() else {
            throw ImageStitcherError.contextCreationFailed
        }

        let data = try encode(
            stitched,
            format: settings.outputFormat,
            quality: settings.compressionQuality
        )

        return StitchOutput(
            data: data,
            width: stitched.width,
            height: stitched.height,
            frameCount: usedFrames,
            format: settings.outputFormat
        )
    }

    /// 分批并行生成灰度签名：每批最多 4 帧独立计算并写入各自索引位置，
    /// 缩短录屏拼接的预处理耗时，同时限制高分辨率源图并发解码造成的内存峰值。
    private static func makeSignaturesConcurrently(
        for images: [CGImage],
        targetWidth: Int
    ) -> [OverlapDetector.GrayscaleSignature?] {
        var results = [OverlapDetector.GrayscaleSignature?](repeating: nil, count: images.count)
        guard !images.isEmpty else { return results }
        let batchSize = 4
        var batchStart = 0
        while batchStart < images.count {
            let batchEnd = min(images.count, batchStart + batchSize)
            let startIndex = batchStart
            results.withUnsafeMutableBufferPointer { buffer in
                guard let base = buffer.baseAddress else { return }
                DispatchQueue.concurrentPerform(iterations: batchEnd - batchStart) { offset in
                    let index = startIndex + offset
                    autoreleasepool {
                        base[index] = OverlapDetector.makeSignature(from: images[index], targetWidth: targetWidth)
                    }
                }
            }
            batchStart = batchEnd
        }
        return results
    }

    private static func createCanvasContext(
        targetWidth: Int,
        totalHeight: Int,
        baseScale: Double,
        colorSpaces: [CGColorSpace]
    ) throws -> (CGContext, Int, Int, Double) {
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let retryFactors: [Double] = [1.0, 0.85, 0.70, 0.55, 0.40]

        for factor in retryFactors {
            let scale = min(1.0, baseScale * factor)
            let w = max(1, Int((Double(targetWidth) * scale).rounded()))
            let h = max(1, Int((Double(totalHeight) * scale).rounded()))

            for cs in colorSpaces {
                if let ctx = CGContext(
                    data: nil,
                    width: w,
                    height: h,
                    bitsPerComponent: 8,
                    bytesPerRow: 0,
                    space: cs,
                    bitmapInfo: bitmapInfo
                ) {
                    return (ctx, w, h, scale)
                }
            }
        }
        throw ImageStitcherError.contextCreationFailed
    }

    /// 在录屏序列中找出最长的连续可重叠滚动区间，自动剔除首尾切换 App / 控制中心的废帧
    private static func findMainScrollingRange(
        signatures: [OverlapDetector.GrayscaleSignature?],
        topIgnoreRatio: Double,
        bottomIgnoreRatio: Double
    ) -> ClosedRange<Int> {
        let n = signatures.count
        guard n >= 3 else { return 0...(n - 1) }

        var connected = [Bool](repeating: false, count: n - 1)
        for i in 0..<(n - 1) {
            guard let a = signatures[i], let b = signatures[i + 1] else { continue }
            let diff = OverlapDetector.contentDifference(
                between: a,
                and: b,
                topIgnoreRatio: topIgnoreRatio,
                bottomIgnoreRatio: bottomIgnoreRatio
            )
            let sameRows = OverlapDetector.staticRowFraction(
                between: a,
                and: b,
                topIgnoreRatio: topIgnoreRatio,
                bottomIgnoreRatio: bottomIgnoreRatio
            )
            if diff < 0.015 || sameRows >= 0.72 {
                connected[i] = true
            } else if OverlapDetector.estimateSignedShift(
                previous: a,
                next: b,
                topIgnoreRatio: topIgnoreRatio,
                bottomIgnoreRatio: bottomIgnoreRatio
            ) != nil {
                connected[i] = true
            }
        }

        var bestStart = 0
        var bestEnd = 0
        var curStart = 0
        for i in 0..<(n - 1) {
            if connected[i] {
                let curEnd = i + 1
                if (curEnd - curStart) > (bestEnd - bestStart) {
                    bestStart = curStart
                    bestEnd = curEnd
                }
            } else {
                curStart = i + 1
            }
        }

        if bestEnd > bestStart {
            return bestStart...bestEnd
        }
        return 0...(n - 1)
    }

    /// 将单张超长图按指定最大高度均匀分段裁剪，避免在聊天软件/社交平台发送时被严重压缩模糊
    public static func split(
        imageData: Data,
        maxSegmentHeightPx: Int,
        format: OutputFormat,
        quality: Double
    ) throws -> [StitchOutput] {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ImageStitcherError.invalidImage
        }
        return try split(
            image: cgImage,
            maxSegmentHeightPx: maxSegmentHeightPx,
            format: format,
            quality: quality
        )
    }

    public static func split(
        image: CGImage,
        maxSegmentHeightPx: Int,
        format: OutputFormat,
        quality: Double
    ) throws -> [StitchOutput] {
        let safeMaxH = max(500, maxSegmentHeightPx)
        guard image.height > safeMaxH else {
            let encoded = try encode(image, format: format, quality: quality)
            return [
                StitchOutput(
                    data: encoded,
                    width: image.width,
                    height: image.height,
                    frameCount: 1,
                    format: format
                )
            ]
        }

        var segments: [StitchOutput] = []
        var offsetY = 0
        while offsetY < image.height {
            let remaining = image.height - offsetY
            let segH = min(safeMaxH, remaining)
            let rect = CGRect(x: 0, y: offsetY, width: image.width, height: segH)
            guard let cropped = image.cropping(to: rect) else {
                throw ImageStitcherError.contextCreationFailed
            }
            let encoded = try encode(cropped, format: format, quality: quality)
            segments.append(
                StitchOutput(
                    data: encoded,
                    width: cropped.width,
                    height: cropped.height,
                    frameCount: 1,
                    format: format
                )
            )
            offsetY += segH
        }
        return segments
    }

    public static func encode(
        _ image: CGImage,
        format: OutputFormat,
        quality: Double
    ) throws -> Data {
        let data = NSMutableData()
        let utType: UTType
        switch format {
        case .png: utType = .png
        case .jpeg: utType = .jpeg
        case .heic: utType = .heic
        }

        guard let destination = CGImageDestinationCreateWithData(
            data,
            utType.identifier as CFString,
            1,
            nil
        ) else {
            throw ImageStitcherError.encodingFailed
        }

        var options: [CFString: Any] = [:]
        if format != .png {
            options[kCGImageDestinationLossyCompressionQuality] = min(1.0, max(0.3, quality))
        }
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ImageStitcherError.encodingFailed
        }
        return data as Data
    }
}
