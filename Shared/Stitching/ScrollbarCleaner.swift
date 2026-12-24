import Foundation
import CoreGraphics

/// 检测并完全消除拼接长截图右侧的 iOS 垂直滚动条。
public enum ScrollbarCleaner {
    /// 检测图像右侧边缘是否存在垂直滚动指示条，返回面积/高度最大的矩形范围
    public static func detectIndicatorRect(in image: CGImage) -> CGRect? {
        detectIndicatorRects(in: image).max(by: { $0.height < $1.height })
    }

    /// 检测图像右侧边缘所有符合 iOS 滚动指示条特征的垂直矩形（支持半透明/淡出滚动条及跨分割线容错）。
    public static func detectIndicatorRects(in image: CGImage) -> [CGRect] {
        let w = image.width
        let h = image.height
        guard w >= 120, h >= 60 else { return [] }

        // 滚动指示条只有几像素宽，只检查最右侧窄区，避免误判内容边缘。
        let stripW = min(w, max(20, Int((Double(w) * 0.03).rounded())))
        let stripX = w - stripW

        guard let stripCG = image.cropping(to: CGRect(x: stripX, y: 0, width: stripW, height: h)) else {
            return []
        }

        let bytesPerRow = stripW * 4
        var buffer = [UInt8](repeating: 0, count: bytesPerRow * h)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ok = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: stripW,
                      height: h,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else {
                return false
            }
            ctx.draw(stripCG, in: CGRect(x: 0, y: 0, width: stripW, height: h))
            return true
        }
        guard ok else { return [] }

        let minBarW = max(3, Int((Double(w) * 0.003).rounded()))
        let maxBarW = max(12, Int((Double(w) * 0.012).rounded()))
        let minBarH = max(20, Int((Double(h) * 0.018).rounded()))
        let maxBarH = Int((Double(h) * 0.96).rounded())
        let scanStartX = max(5, stripW - max(18, Int((Double(w) * 0.02).rounded())))
        let scanEndX = max(scanStartX + 1, stripW - 2)
        let threshold = 10
        let maxGapRows = 4

        var runStartY = -1
        var runLastHitY = -1
        var runGap = 0
        var runMinX = stripW
        var runMaxX = 0
        var runLastCenterX = -1
        var results: [CGRect] = []

        func finishRun() {
            guard runStartY >= 0, runLastHitY >= runStartY else {
                runStartY = -1
                runLastHitY = -1
                runGap = 0
                runMinX = stripW
                runMaxX = 0
                runLastCenterX = -1
                return
            }
            let runH = runLastHitY - runStartY + 1
            let runW = runMaxX - runMinX + 1
            if runH >= minBarH && runH <= maxBarH && runW >= minBarW && runW <= maxBarW + 4 {
                let padX = 1
                let padY = 2
                let x0 = max(stripX, stripX + runMinX - padX)
                let x1 = min(w - 1, stripX + runMaxX + padX)
                let y0 = max(0, runStartY - padY)
                let y1 = min(h - 1, runLastHitY + padY)
                results.append(CGRect(x: x0, y: y0, width: max(1, x1 - x0 + 1), height: max(1, y1 - y0 + 1)))
            }
            runStartY = -1
            runLastHitY = -1
            runGap = 0
            runMinX = stripW
            runMaxX = 0
            runLastCenterX = -1
        }

        for y in 0..<h {
            let rowOffset = y * bytesPerRow
            // 取窄条左侧背景参考色，与右侧边缘参考色结合，避免整行变色或卡片边缘误判
            var rSum = 0, gSum = 0, bSum = 0
            let refCols = min(4, scanStartX)
            for rx in 0..<refCols {
                let p = rowOffset + rx * 4
                rSum += Int(buffer[p])
                gSum += Int(buffer[p + 1])
                bSum += Int(buffer[p + 2])
            }
            let refR = rSum / max(1, refCols)
            let refG = gSum / max(1, refCols)
            let refB = bSum / max(1, refCols)

            var rowHitStart = -1
            var rowHitEnd = -1
            for x in scanStartX..<scanEndX {
                let p = rowOffset + x * 4
                let diff = (abs(Int(buffer[p]) - refR) + abs(Int(buffer[p + 1]) - refG) + abs(Int(buffer[p + 2]) - refB)) / 3
                if diff >= threshold {
                    if rowHitStart == -1 { rowHitStart = x }
                    rowHitEnd = x
                }
            }

            if rowHitStart >= 0 {
                let spanW = rowHitEnd - rowHitStart + 1
                let centerX = (rowHitStart + rowHitEnd) / 2
                let widthValid = spanW >= minBarW && spanW <= maxBarW

                // 额外检查候选色块左右相邻背景是否一致（确保是独立的窄条而非整块区域边界）
                let leftRefX = max(0, rowHitStart - 3)
                let rightRefX = min(stripW - 1, rowHitEnd + 3)
                let lp = rowOffset + leftRefX * 4
                let rp = rowOffset + rightRefX * 4
                let bgSimilar: Bool
                if rightRefX > rowHitEnd + 1 {
                    let lrDiff = (abs(Int(buffer[lp]) - Int(buffer[rp])) +
                                  abs(Int(buffer[lp + 1]) - Int(buffer[rp + 1])) +
                                  abs(Int(buffer[lp + 2]) - Int(buffer[rp + 2]))) / 3
                    bgSimilar = lrDiff <= 28
                } else {
                    bgSimilar = true
                }

                let aligned = (runLastCenterX == -1) || abs(centerX - runLastCenterX) <= 4

                if widthValid && bgSimilar && aligned {
                    if runStartY == -1 {
                        runStartY = y
                        runMinX = rowHitStart
                        runMaxX = rowHitEnd
                    } else {
                        runMinX = min(runMinX, rowHitStart)
                        runMaxX = max(runMaxX, rowHitEnd)
                    }
                    runLastHitY = y
                    runGap = 0
                    runLastCenterX = centerX
                    continue
                }
            }

            if runStartY >= 0 {
                runGap += 1
                if runGap > maxGapRows {
                    finishRun()
                }
            }
        }
        finishRun()

        return results
    }

    /// 用左右相邻背景像素线性插值修复指定矩形内的滚动条，返回清理后的图像
    public static func removingIndicator(in image: CGImage, rect: CGRect) -> CGImage? {
        removingIndicators(in: image, rects: [rect])
    }

    /// 在源帧像素上一次性修复所有检测到的滚动条，避免小补丁缩放叠加造成接缝伪影。
    public static func removingIndicators(in image: CGImage, rects: [CGRect]) -> CGImage? {
        guard !rects.isEmpty else { return image }
        let w = image.width
        let h = image.height
        guard w >= 3, h > 0 else { return image }
        let bytesPerRow = w * 4
        var buffer = [UInt8](repeating: 0, count: bytesPerRow * h)
        let colorSpace = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil }
            ?? CGColorSpace(name: CGColorSpace.sRGB)
            ?? CGColorSpaceCreateDeviceRGB()

        let cleanedImage = buffer.withUnsafeMutableBytes { raw -> CGImage? in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: w,
                      height: h,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
                  ) else {
                return nil
            }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            let pixels = base.assumingMemoryBound(to: UInt8.self)
            let validRects = rects.compactMap { rect -> (x0: Int, x1: Int, y0: Int, y1: Int)? in
                guard !rect.isNull, !rect.isEmpty else { return nil }
                let x0 = max(1, min(w - 2, Int(floor(rect.minX))))
                let x1 = max(x0, min(w - 1, Int(ceil(rect.maxX)) - 1))
                let y0 = max(0, min(h - 1, Int(floor(rect.minY))))
                let y1 = max(y0, min(h - 1, Int(ceil(rect.maxY)) - 1))
                return (x0, x1, y0, y1)
            }
            var mergedRects: [(x0: Int, x1: Int, y0: Int, y1: Int)] = []
            for rect in validRects.sorted(by: { $0.y0 < $1.y0 }) {
                if let previous = mergedRects.last,
                   rect.y0 <= previous.y1 + 1,
                   rect.x0 <= previous.x1 + 4,
                   rect.x1 >= previous.x0 - 4 {
                    mergedRects[mergedRects.count - 1] = (
                        min(previous.x0, rect.x0),
                        max(previous.x1, rect.x1),
                        previous.y0,
                        max(previous.y1, rect.y1)
                    )
                } else {
                    mergedRects.append(rect)
                }
            }

            for rect in mergedRects {
                let sampleLeftStart = max(0, rect.x0 - 3)
                let sampleLeftEnd = max(sampleLeftStart, rect.x0 - 1)
                let sampleRightStart = min(w - 1, rect.x1 + 1)
                let sampleRightEnd = min(w - 1, rect.x1 + 3)
                let hasRightSample = rect.x1 + 1 < w
                let span = max(1, rect.x1 - rect.x0)

                for y in rect.y0...rect.y1 {
                    let rowOffset = y * bytesPerRow
                    var left = [Double](repeating: 0, count: 4)
                    var leftCount = 0
                    for x in sampleLeftStart...sampleLeftEnd {
                        let p = rowOffset + x * 4
                        for channel in 0..<4 { left[channel] += Double(pixels[p + channel]) }
                        leftCount += 1
                    }
                    for channel in 0..<4 { left[channel] /= Double(leftCount) }

                    var right = left
                    if hasRightSample {
                        right = [Double](repeating: 0, count: 4)
                        var rightCount = 0
                        for x in sampleRightStart...sampleRightEnd {
                            let p = rowOffset + x * 4
                            for channel in 0..<4 { right[channel] += Double(pixels[p + channel]) }
                            rightCount += 1
                        }
                        for channel in 0..<4 { right[channel] /= Double(rightCount) }
                    }

                    for x in rect.x0...rect.x1 {
                        let t = hasRightSample ? Double(x - rect.x0) / Double(span) : 0.0
                        let p = rowOffset + x * 4
                        for channel in 0..<4 {
                            pixels[p + channel] = UInt8(max(0, min(255, (left[channel] * (1 - t) + right[channel] * t).rounded())))
                        }
                    }
                }
            }
            return ctx.makeImage()
        }
        return cleanedImage
    }
}
