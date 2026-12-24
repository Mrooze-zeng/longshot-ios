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

        // 仅提取右侧约 4.5% 宽度窄条进行扫描，内存占用极小
        let stripW = min(w, max(28, Int((Double(w) * 0.045).rounded())))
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
        let maxBarW = max(24, Int((Double(w) * 0.018).rounded()))
        let minBarH = max(20, Int((Double(h) * 0.018).rounded()))
        let maxBarH = Int((Double(h) * 0.96).rounded())
        let scanStartX = max(5, stripW - Int((Double(w) * 0.034).rounded()))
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
                let padX = 3
                let padY = 4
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
            for x in scanStartX..<stripW {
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

    /// 仅生成覆盖滚动条区域的微小修补图（约数 KB），避免复制整帧大图带来的内存峰值与拷贝开销。
    /// 返回 `(patchImage, drawRectInTopLeftCoords)`，可直接叠加绘制到目标画布。
    public static func makeRemovalPatch(in image: CGImage, rect: CGRect) -> (image: CGImage, rect: CGRect)? {
        let w = image.width
        let h = image.height
        let x0 = max(1, min(w - 2, Int(floor(rect.minX))))
        let x1 = max(x0, min(w - 1, Int(ceil(rect.maxX))))
        let y0 = max(0, min(h - 1, Int(floor(rect.minY))))
        let y1 = max(y0, min(h - 1, Int(ceil(rect.maxY))))

        let sampleX0 = max(0, x0 - 2)
        let sampleX1 = min(w - 1, x1 + 2)
        let patchW = sampleX1 - sampleX0 + 1
        let patchH = y1 - y0 + 1
        guard patchW >= 3, patchH >= 1 else { return nil }

        let sampleRect = CGRect(x: sampleX0, y: y0, width: patchW, height: patchH)
        guard let subCG = image.cropping(to: sampleRect) else { return nil }

        let bytesPerRow = patchW * 4
        var buffer = [UInt8](repeating: 0, count: bytesPerRow * patchH)
        let colorSpace = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil }
            ?? CGColorSpace(name: CGColorSpace.sRGB)
            ?? CGColorSpaceCreateDeviceRGB()

        let patchCG = buffer.withUnsafeMutableBytes { raw -> CGImage? in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: patchW,
                      height: patchH,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
                  ) else {
                return nil
            }
            ctx.draw(subCG, in: CGRect(x: 0, y: 0, width: patchW, height: patchH))
            let pixels = base.assumingMemoryBound(to: UInt8.self)
            let localStart = x0 - sampleX0
            let localEnd = x1 - sampleX0
            let span = max(1, localEnd - localStart)
            let useRight = sampleX1 > x1

            for y in 0..<patchH {
                let rowOffset = y * bytesPerRow
                let lp = rowOffset
                let rp = rowOffset + (useRight ? (patchW - 1) : 0) * 4
                let lr = Double(pixels[lp]), lg = Double(pixels[lp + 1]), lb = Double(pixels[lp + 2]), la = Double(pixels[lp + 3])
                let rr = Double(pixels[rp]), rg = Double(pixels[rp + 1]), rb = Double(pixels[rp + 2]), ra = Double(pixels[rp + 3])

                for lx in localStart...localEnd {
                    let t = useRight ? Double(lx - localStart) / Double(span) : 0.0
                    let p = rowOffset + lx * 4
                    pixels[p] = UInt8(max(0, min(255, (lr * (1 - t) + rr * t).rounded())))
                    pixels[p + 1] = UInt8(max(0, min(255, (lg * (1 - t) + rg * t).rounded())))
                    pixels[p + 2] = UInt8(max(0, min(255, (lb * (1 - t) + rb * t).rounded())))
                    pixels[p + 3] = UInt8(max(0, min(255, (la * (1 - t) + ra * t).rounded())))
                }
            }
            return ctx.makeImage()
        }
        guard let patchCG else { return nil }
        return (patchCG, sampleRect)
    }

    /// 用左右相邻背景像素线性插值修复指定矩形内的滚动条，返回清理后的图像
    public static func removingIndicator(in image: CGImage, rect: CGRect) -> CGImage? {
        let w = image.width
        let h = image.height
        let x0 = max(1, min(w - 2, Int(floor(rect.minX))))
        let x1 = max(x0, min(w - 1, Int(ceil(rect.maxX))))
        let y0 = max(0, min(h - 1, Int(floor(rect.minY))))
        let y1 = max(y0, min(h - 1, Int(ceil(rect.maxY))))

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
            let leftCol = max(0, x0 - 2)
            let rightCol = min(w - 1, x1 + 2)
            let useRight = rightCol > x1 && (w - rightCol) >= 2
            let span = max(1, x1 - x0)

            for y in y0...y1 {
                let rowOffset = y * bytesPerRow
                let lp = rowOffset + leftCol * 4
                let rp = rowOffset + (useRight ? rightCol : leftCol) * 4
                let lr = Double(pixels[lp]), lg = Double(pixels[lp + 1]), lb = Double(pixels[lp + 2]), la = Double(pixels[lp + 3])
                let rr = Double(pixels[rp]), rg = Double(pixels[rp + 1]), rb = Double(pixels[rp + 2]), ra = Double(pixels[rp + 3])

                for x in x0...x1 {
                    let t = useRight ? Double(x - x0) / Double(span) : 0.0
                    let p = rowOffset + x * 4
                    pixels[p] = UInt8(max(0, min(255, (lr * (1 - t) + rr * t).rounded())))
                    pixels[p + 1] = UInt8(max(0, min(255, (lg * (1 - t) + rg * t).rounded())))
                    pixels[p + 2] = UInt8(max(0, min(255, (lb * (1 - t) + rb * t).rounded())))
                    pixels[p + 3] = UInt8(max(0, min(255, (la * (1 - t) + ra * t).rounded())))
                }
            }
            return ctx.makeImage()
        }
        return cleanedImage
    }
}
