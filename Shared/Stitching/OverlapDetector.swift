import Foundation
import CoreGraphics

/// 两阶段高精度垂直图像重叠检测器。
/// - 粗搜阶段：降采样灰度特征图（扩展中用 96px ~20KB 满足 50MB 内存上限；主 App 用 160px），
///   结合 MAD 与归一化互相关（NCC）筛选 Top-K 候选并排除白底/空白区误匹配。
/// - 精搜阶段：在 1:1 垂直像素分辨率的灰度条带上逐像素精细对齐，并在重叠区内自动寻找
///   差异最小且边缘能量最低的安全切线，消除文字横切与半透明栏残影。
public enum OverlapDetector {
    /// 降采样灰度特征图
    public struct GrayscaleSignature: Sendable {
        public let width: Int
        public let height: Int
        public let originalWidth: Int
        public let originalHeight: Int
        /// 扁平化灰度数组 (0...255)，按行存储（行 0 为图像顶部）
        public let pixels: [UInt8]
        /// 每行的内部区域均值特征（已忽略左右滚动条边距）
        public let rowMeans: [Float]

        public init(
            width: Int,
            height: Int,
            originalWidth: Int,
            originalHeight: Int,
            pixels: [UInt8],
            rowMeans: [Float]
        ) {
            self.width = width
            self.height = height
            self.originalWidth = originalWidth
            self.originalHeight = originalHeight
            self.pixels = pixels
            self.rowMeans = rowMeans
        }

        public var scaleY: Double {
            guard height > 0 else { return 1.0 }
            return Double(originalHeight) / Double(height)
        }
    }

    /// 垂直 1:1 像素分辨率、水平压缩的精对齐灰度条带（1290×2796 原图仅占 ~900KB）
    public struct VerticalStrip: Sendable {
        public let width: Int
        public let height: Int
        public let originalWidth: Int
        public let pixels: [UInt8]

        public init(width: Int, height: Int, originalWidth: Int, pixels: [UInt8]) {
            self.width = width
            self.height = height
            self.originalWidth = originalWidth
            self.pixels = pixels
        }
    }

    /// 忽略左右边缘（iOS 右侧滚动条与圆角）的水平采样区间
    private static func innerHorizontalRange(width: Int) -> Range<Int> {
        guard width >= 48 else { return 0..<width }
        let margin = max(2, Int((Double(width) * 0.04).rounded()))
        let start = min(margin, width / 4)
        let end = max(start + 8, width - start)
        return start..<end
    }

    /// 将 CGImage 降采样为固定宽度灰度签名（扩展默认 96px ~20KB/帧，主 App 拼接建议 160px）
    public static func makeSignature(from image: CGImage, targetWidth: Int = 96) -> GrayscaleSignature? {
        let origW = image.width
        let origH = image.height
        guard origW > 0, origH > 0 else { return nil }

        let w = max(16, min(targetWidth, origW))
        let aspect = Double(origH) / Double(origW)
        let h = max(16, Int((Double(w) * aspect).rounded()))

        guard let pixels = renderGrayscale(image: image, width: w, height: h, quality: .medium) else {
            return nil
        }

        let xRange = innerHorizontalRange(width: w)
        let xCount = max(1, xRange.count)
        var rowMeans = [Float](repeating: 0, count: h)
        for y in 0..<h {
            let start = y * w
            var sum = 0
            for x in xRange {
                sum += Int(pixels[start + x])
            }
            rowMeans[y] = Float(sum) / Float(xCount)
        }

        return GrayscaleSignature(
            width: w,
            height: h,
            originalWidth: origW,
            originalHeight: origH,
            pixels: pixels,
            rowMeans: rowMeans
        )
    }

    /// 构建垂直 1:1 像素分辨率灰度条带，用于像素级精对齐与最佳切线搜索
    public static func makeVerticalStrip(from image: CGImage, targetWidth: Int = 320) -> VerticalStrip? {
        let origW = image.width
        let origH = image.height
        guard origW > 0, origH > 0 else { return nil }

        let w = max(32, min(targetWidth, origW))
        guard let pixels = renderGrayscale(image: image, width: w, height: origH, quality: .medium) else {
            return nil
        }
        return VerticalStrip(width: w, height: origH, originalWidth: origW, pixels: pixels)
    }

    private static func renderGrayscale(
        image: CGImage,
        width: Int,
        height: Int,
        quality: CGInterpolationQuality
    ) -> [UInt8]? {
        let colorSpace = CGColorSpaceCreateDeviceGray()
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { rawBuffer -> Bool in
            guard let baseAddress = rawBuffer.baseAddress,
                  let context = CGContext(
                      data: baseAddress,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: width,
                      space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.none.rawValue
                  ) else {
                return false
            }
            context.interpolationQuality = quality
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? pixels : nil
    }

    /// 计算两帧内容区域（忽略上下固定栏与左右滚动条边缘）的平均差异，范围 0.0...1.0
    public static func contentDifference(
        between a: GrayscaleSignature,
        and b: GrayscaleSignature,
        topIgnoreRatio: Double = 0.08,
        bottomIgnoreRatio: Double = 0.06
    ) -> Double {
        let w = min(a.width, b.width)
        let h = min(a.height, b.height)
        guard w > 0, h > 0 else { return 1.0 }

        let xRange = innerHorizontalRange(width: w)
        let yStart = max(0, min(h - 1, Int((Double(h) * topIgnoreRatio).rounded())))
        let yEnd = max(yStart + 1, min(h, h - Int((Double(h) * bottomIgnoreRatio).rounded())))

        var totalDiff = 0
        var count = 0
        for y in yStart..<yEnd {
            let aRow = y * a.width
            let bRow = y * b.width
            for x in xRange {
                totalDiff += abs(Int(a.pixels[aRow + x]) - Int(b.pixels[bRow + x]))
                count += 1
            }
        }
        guard count > 0 else { return 1.0 }
        return Double(totalDiff) / Double(count * 255)
    }

    /// 自动检测到的上下固定栏高度比例（如状态栏、导航栏、TabBar、Home Indicator）
    public struct FixedChromeInsets: Sendable, Equatable {
        public let topRatio: Double
        public let bottomRatio: Double

        public init(topRatio: Double, bottomRatio: Double) {
            self.topRatio = topRatio
            self.bottomRatio = bottomRatio
        }
    }

    /// 判断单行在相邻两帧之间是否处于“静止固定栏”状态
    /// - 在顶部状态栏区域内（前 ~6.5% 高度）容忍时钟数字、信号图标、录屏红点等局部变化
    private static func isRowStatic(
        y: Int,
        previous: GrayscaleSignature,
        next: GrayscaleSignature,
        xRange: Range<Int>,
        inStatusBarBand: Bool,
        rowStaticThreshold: Double
    ) -> Bool {
        let pRow = y * previous.width
        let nRow = y * next.width
        let colCount = xRange.count
        guard colCount > 0 else { return false }

        var sumDiff = 0
        var changedCols = 0
        let pixelTol = inStatusBarBand ? 12 : 8
        for x in xRange {
            let d = abs(Int(previous.pixels[pRow + x]) - Int(next.pixels[nRow + x]))
            sumDiff += d
            if d > pixelTol {
                changedCols += 1
            }
        }

        let meanDiff = Double(sumDiff) / Double(colCount * 255)
        let changedFrac = Double(changedCols) / Double(colCount)

        if inStatusBarBand {
            // 状态栏允许局部（最多 32% 宽度，如时间、灵动岛录屏红点、电池）变动
            return changedFrac <= 0.32 || meanDiff <= rowStaticThreshold * 1.5
        } else {
            return meanDiff <= rowStaticThreshold && changedFrac <= 0.14
        }
    }

    /// 比较相邻两帧顶部与底部逐行差异，自动识别连续静止的固定 UI 区域（容忍状态栏时钟/录屏红点变化）
    public static func detectFixedChrome(
        previous: GrayscaleSignature,
        next: GrayscaleSignature,
        maxTopRatio: Double = 0.24,
        maxBottomRatio: Double = 0.18,
        rowStaticThreshold: Double = 0.018
    ) -> FixedChromeInsets {
        detectFixedChrome(
            signatures: [previous, next],
            maxTopRatio: maxTopRatio,
            maxBottomRatio: maxBottomRatio,
            rowStaticThreshold: rowStaticThreshold
        )
    }

    /// 多帧共识固定栏识别：汇总所有真实滚动帧对的逐行静止投票，自动免疫废帧（如控制中心）、状态栏跳字与偶发空白行
    public static func detectFixedChrome(
        signatures: [GrayscaleSignature],
        maxTopRatio: Double = 0.24,
        maxBottomRatio: Double = 0.18,
        rowStaticThreshold: Double = 0.018
    ) -> FixedChromeInsets {
        guard signatures.count >= 2 else {
            return FixedChromeInsets(topRatio: 0, bottomRatio: 0)
        }

        // 筛选尺寸一致且真正发生滚动的相邻帧对（排除静止重复帧及跨 App 切换帧）
        var scrollingPairs: [(GrayscaleSignature, GrayscaleSignature)] = []
        for i in 0..<(signatures.count - 1) {
            let a = signatures[i]
            let b = signatures[i + 1]
            guard a.width == b.width, abs(a.height - b.height) <= 2 else { continue }
            let diff = contentDifference(between: a, and: b, topIgnoreRatio: 0.12, bottomIgnoreRatio: 0.10)
            if diff >= 0.018 && diff <= 0.50 {
                scrollingPairs.append((a, b))
            }
        }

        // 若全部帧对被过滤（例如仅 2 帧且变化极大），退化为使用原始帧对
        if scrollingPairs.isEmpty {
            let a = signatures[0]
            let b = signatures[1]
            let diff = contentDifference(between: a, and: b, topIgnoreRatio: 0.10, bottomIgnoreRatio: 0.10)
            if diff < 0.015 {
                return FixedChromeInsets(topRatio: 0, bottomRatio: 0)
            }
            scrollingPairs = [(a, b)]
        }

        let w = scrollingPairs.map { min($0.0.width, $0.1.width) }.min() ?? 0
        let h = scrollingPairs.map { min($0.0.height, $0.1.height) }.min() ?? 0
        guard w > 0, h > 8 else {
            return FixedChromeInsets(topRatio: 0, bottomRatio: 0)
        }

        let xRange = innerHorizontalRange(width: w)
        let statusBarRows = max(2, Int((Double(h) * 0.065).rounded()))
        let maxTopRows = max(1, Int((Double(h) * maxTopRatio).rounded()))
        let maxBottomRows = max(1, Int((Double(h) * maxBottomRatio).rounded()))
        let requiredVotes = max(1, Int(ceil(Double(scrollingPairs.count) * 0.65)))

        func rowHasConsensusStatic(_ y: Int, inStatusBarBand: Bool) -> Bool {
            var votes = 0
            for (prev, next) in scrollingPairs {
                if isRowStatic(
                    y: y,
                    previous: prev,
                    next: next,
                    xRange: xRange,
                    inStatusBarBand: inStatusBarBand,
                    rowStaticThreshold: rowStaticThreshold
                ) {
                    votes += 1
                }
            }
            return votes >= requiredVotes
        }

        // 从顶部向下扫描：状态栏区内允许最多 2 行局部剧烈变化（如录屏胶囊闪烁），只要下方紧跟静止导航栏
        var topStaticRows = 0
        var consecutiveNonStatic = 0
        for y in 0..<maxTopRows {
            let inStatus = y < statusBarRows
            if rowHasConsensusStatic(y, inStatusBarBand: inStatus) {
                topStaticRows = y + 1
                consecutiveNonStatic = 0
            } else {
                consecutiveNonStatic += 1
                if !inStatus || consecutiveNonStatic > 2 {
                    break
                }
            }
        }

        // 从底部向上扫描连续静止行
        var bottomStaticRows = 0
        for offset in 0..<maxBottomRows {
            let y = h - 1 - offset
            if rowHasConsensusStatic(y, inStatusBarBand: false) {
                bottomStaticRows += 1
            } else {
                break
            }
        }

        // 若几乎整屏静止（可能是误入重复帧），不要误判为固定栏
        if topStaticRows >= maxTopRows && bottomStaticRows >= maxBottomRows {
            return FixedChromeInsets(topRatio: 0, bottomRatio: 0)
        }

        // 增加 1 行安全缓冲以越过导航栏/底栏底部的 1~2px 分割线与阴影
        let paddedTopRows = topStaticRows > 0 ? min(maxTopRows, topStaticRows + 1) : 0
        let paddedBottomRows = bottomStaticRows > 0 ? min(maxBottomRows, bottomStaticRows + 1) : 0

        return FixedChromeInsets(
            topRatio: Double(paddedTopRows) / Double(h),
            bottomRatio: Double(paddedBottomRows) / Double(h)
        )
    }

    private struct CoarseCandidate {
        let overlapSig: Int
        let mad: Double
        let ncc: Double
        let score: Double
    }

    /// 粗搜阶段：在灰度签名上用 MAD + NCC 寻找 Top-K 候选重叠位置
    private static func findCoarseCandidates(
        previous: GrayscaleSignature,
        next: GrayscaleSignature,
        topIgnoreRatio: Double,
        bottomIgnoreRatio: Double,
        maxCandidates: Int = 5
    ) -> [CoarseCandidate] {
        let w = min(previous.width, next.width)
        let hPrev = previous.height
        let hNext = next.height
        let xRange = innerHorizontalRange(width: w)

        let prevTop = max(0, Int((Double(hPrev) * topIgnoreRatio).rounded()))
        let prevBottom = max(prevTop + 8, hPrev - Int((Double(hPrev) * bottomIgnoreRatio).rounded()))
        let nextTop = max(0, Int((Double(hNext) * topIgnoreRatio).rounded()))
        let nextBottom = max(nextTop + 8, hNext - Int((Double(hNext) * bottomIgnoreRatio).rounded()))

        let usablePrevH = prevBottom - prevTop
        let usableNextH = nextBottom - nextTop
        let minUsableH = min(usablePrevH, usableNextH)
        let maxSearchOverlap = minUsableH - 2
        let minSearchOverlap = max(8, minUsableH / 16)

        guard maxSearchOverlap > minSearchOverlap else { return [] }

        let xStride = max(1, xRange.count / 64)
        var allCandidates: [CoarseCandidate] = []
        allCandidates.reserveCapacity(maxSearchOverlap - minSearchOverlap + 1)

        for overlap in minSearchOverlap...maxSearchOverlap {
            let yStride = max(1, overlap / 64)
            let prevStartY = prevBottom - overlap

            var sumP = 0.0
            var sumN = 0.0
            var sumP2 = 0.0
            var sumN2 = 0.0
            var sumPN = 0.0
            var sumAbs = 0
            var sampleCount = 0

            var dy = 0
            while dy < overlap {
                let pRow = (prevStartY + dy) * previous.width
                let nRow = (nextTop + dy) * next.width
                var x = xRange.lowerBound
                while x < xRange.upperBound {
                    let pv = Int(previous.pixels[pRow + x])
                    let nv = Int(next.pixels[nRow + x])
                    let pf = Double(pv)
                    let nf = Double(nv)
                    sumP += pf
                    sumN += nf
                    sumP2 += pf * pf
                    sumN2 += nf * nf
                    sumPN += pf * nf
                    sumAbs += abs(pv - nv)
                    sampleCount += 1
                    x += xStride
                }
                dy += yStride
            }

            guard sampleCount > 0 else { continue }
            let invN = 1.0 / Double(sampleCount)
            let mad = Double(sumAbs) * invN / 255.0
            let meanP = sumP * invN
            let meanN = sumN * invN
            let varP = max(0.0, sumP2 * invN - meanP * meanP)
            let varN = max(0.0, sumN2 * invN - meanN * meanN)

            let ncc: Double
            let score: Double
            if varP < 20.0 || varN < 20.0 {
                // 几乎纯白/纯黑无纹理空白区：施加惩罚，防止空白区劫持匹配
                ncc = 0.0
                score = 0.75 + mad
            } else {
                let denom = sqrt(varP * varN)
                let rawNCC = denom > 1e-6 ? ((sumPN * invN - meanP * meanN) / denom) : 0.0
                ncc = max(-1.0, min(1.0, rawNCC))
                score = mad * 0.45 + (1.0 - max(0.0, ncc)) * 0.55
            }

            allCandidates.append(CoarseCandidate(overlapSig: overlap, mad: mad, ncc: ncc, score: score))
        }

        // 选取相互间隔 >= minSeparation 的 Top-K 局部最优候选
        let sorted = allCandidates.sorted { $0.score < $1.score }
        let minSeparation = max(3, minUsableH / 32)
        var picked: [CoarseCandidate] = []
        for cand in sorted {
            if picked.allSatisfy({ abs($0.overlapSig - cand.overlapSig) >= minSeparation }) {
                picked.append(cand)
                if picked.count >= maxCandidates { break }
            }
        }
        return picked
    }

    /// 计算两帧内容区域在 `shift = 0` 下几乎完全一致的行占比（0.0...1.0）
    /// 对视频播放、轮播 banner、Toast 弹窗、红点闪烁等局部变化高度鲁棒
    public static func staticRowFraction(
        between a: GrayscaleSignature,
        and b: GrayscaleSignature,
        topIgnoreRatio: Double = 0.08,
        bottomIgnoreRatio: Double = 0.06,
        rowDiffThreshold: Double = 0.025
    ) -> Double {
        let w = min(a.width, b.width)
        let h = min(a.height, b.height)
        guard w > 0, h > 8 else { return 0.0 }

        let xRange = innerHorizontalRange(width: w)
        let colCount = xRange.count
        guard colCount > 0 else { return 0.0 }

        let yStart = max(0, min(h - 1, Int((Double(h) * topIgnoreRatio).rounded())))
        let yEnd = max(yStart + 1, min(h, h - Int((Double(h) * bottomIgnoreRatio).rounded())))
        let totalRows = yEnd - yStart
        guard totalRows > 0 else { return 0.0 }

        var staticRows = 0
        for y in yStart..<yEnd {
            let aRow = y * a.width
            let bRow = y * b.width
            var diffSum = 0
            for x in xRange {
                diffSum += abs(Int(a.pixels[aRow + x]) - Int(b.pixels[bRow + x]))
            }
            let rowMAD = Double(diffSum) / Double(colCount * 255)
            if rowMAD <= rowDiffThreshold {
                staticRows += 1
            }
        }
        return Double(staticRows) / Double(totalRows)
    }

    /// 跨帧检测垂直位移（`shift = yInPrev - yInNext`）的精确结果。
    /// 直接求解内容位移而非依赖固定底边/顶边对齐，因此对以下场景免疫：
    /// - 导航栏折叠/展开（如 Safari 地址栏高度变化）
    /// - 悬浮按钮、局部视频/轮播图动画
    /// - 轻微回滚/回弹（`shift <= 0` 直接识别为重复帧跳过）
    public struct ContentShiftResult: Sendable, Equatable {
        public let isDuplicate: Bool
        public let isMatched: Bool
        /// 内容向下滚动的像素位移（原图坐标，`yPrev - yNext`）
        public let shiftPixels: Int
        /// 推荐在 `previous` 中保留的底部裁切 y（从 `previous` 顶部算起，原图坐标）
        public let seamPrevY: Int
        /// 对应在 `next` 中起始绘制的 y（`seamPrevY - shiftPixels`）
        public let seamNextY: Int
        public let correlation: Double
        public let mad: Double
    }

    /// 基于多水平条带共识投票 + 1:1 垂直像素精对齐，计算相邻两帧的内容位移
    public static func detectContentShiftExact(
        previousSig: GrayscaleSignature,
        nextSig: GrayscaleSignature,
        previousStrip: VerticalStrip,
        nextStrip: VerticalStrip,
        topIgnoreRatio: Double = 0.08,
        bottomIgnoreRatio: Double = 0.06,
        treatNegativeAsDuplicate: Bool = true
    ) -> ContentShiftResult {
        // 1. 强鲁棒重复帧检测：允许局部最多 30% 高度存在动态内容（视频/轮播图/Toast/光标）
        let diff = contentDifference(
            between: previousSig,
            and: nextSig,
            topIgnoreRatio: topIgnoreRatio,
            bottomIgnoreRatio: bottomIgnoreRatio
        )
        let sameRowRatio = staticRowFraction(
            between: previousSig,
            and: nextSig,
            topIgnoreRatio: topIgnoreRatio,
            bottomIgnoreRatio: bottomIgnoreRatio
        )
        if diff < 0.015 || sameRowRatio >= 0.72 {
            return ContentShiftResult(
                isDuplicate: true,
                isMatched: true,
                shiftPixels: 0,
                seamPrevY: previousStrip.height,
                seamNextY: nextStrip.height,
                correlation: 1.0,
                mad: diff
            )
        }

        let w = min(previousSig.width, nextSig.width)
        let hPrev = previousSig.height
        let hNext = nextSig.height
        let xRange = innerHorizontalRange(width: w)

        let prevTop = max(0, Int((Double(hPrev) * topIgnoreRatio).rounded()))
        let prevBottom = max(prevTop + 16, hPrev - Int((Double(hPrev) * bottomIgnoreRatio).rounded()))
        let nextTop = max(0, Int((Double(hNext) * topIgnoreRatio).rounded()))
        let nextBottom = max(nextTop + 16, hNext - Int((Double(hNext) * bottomIgnoreRatio).rounded()))

        let usablePrevH = prevBottom - prevTop
        let usableNextH = nextBottom - nextTop
        let minUsableH = min(usablePrevH, usableNextH)
        guard minUsableH >= 24 else {
            return ContentShiftResult(
                isDuplicate: false,
                isMatched: false,
                shiftPixels: 0,
                seamPrevY: previousStrip.height,
                seamNextY: 0,
                correlation: 0,
                mad: 1.0
            )
        }

        // 2. 在 `previous` 的内容区抽取最多 5 个有纹理的水平条带（从底部到中部），
        //    分别在 `next` 的整个内容区搜索最佳匹配位置（允许正位移=下滚，也允许负位移=回滚/回弹）
        let bandH = max(14, min(32, minUsableH / 6))
        let xStrideSig = max(1, xRange.count / 48)
        let maxShiftSig = minUsableH - bandH

        struct BandVote {
            let shiftSig: Int
            let ncc: Double
            let mad: Double
        }

        func bandVariance(_ sig: GrayscaleSignature, startY: Int, height: Int) -> Double {
            var sum = 0.0
            var sum2 = 0.0
            var count = 0
            for y in startY..<(startY + height) {
                let row = y * sig.width
                var x = xRange.lowerBound
                while x < xRange.upperBound {
                    let v = Double(sig.pixels[row + x])
                    sum += v
                    sum2 += v * v
                    count += 1
                    x += xStrideSig
                }
            }
            guard count > 0 else { return 0 }
            let mean = sum / Double(count)
            return max(0, sum2 / Double(count) - mean * mean)
        }

        func searchBand(prevStartY: Int) -> BandVote? {
            let vP = bandVariance(previousSig, startY: prevStartY, height: bandH)
            // 跳过纯白/纯黑无纹理空白条带
            guard vP >= 25.0 else { return nil }

            var bestShift = 0
            var bestNCC = -1.0
            var bestMAD = 1.0
            var bestScore = Double.greatestFiniteMagnitude

            let searchLo = nextTop
            let searchHi = nextBottom - bandH
            guard searchHi >= searchLo else { return nil }

            for nStartY in searchLo...searchHi {
                var sumP = 0.0, sumN = 0.0, sumP2 = 0.0, sumN2 = 0.0, sumPN = 0.0
                var sumAbs = 0
                var count = 0
                var dy = 0
                while dy < bandH {
                    let pRow = (prevStartY + dy) * previousSig.width
                    let nRow = (nStartY + dy) * nextSig.width
                    var x = xRange.lowerBound
                    while x < xRange.upperBound {
                        let pv = Int(previousSig.pixels[pRow + x])
                        let nv = Int(nextSig.pixels[nRow + x])
                        let pf = Double(pv)
                        let nf = Double(nv)
                        sumP += pf
                        sumN += nf
                        sumP2 += pf * pf
                        sumN2 += nf * nf
                        sumPN += pf * nf
                        sumAbs += abs(pv - nv)
                        count += 1
                        x += xStrideSig
                    }
                    dy += 1
                }
                guard count > 0 else { continue }
                let invN = 1.0 / Double(count)
                let mad = Double(sumAbs) * invN / 255.0
                let meanP = sumP * invN
                let meanN = sumN * invN
                let varP = max(0, sumP2 * invN - meanP * meanP)
                let varN = max(0, sumN2 * invN - meanN * meanN)
                if varP < 20 || varN < 20 { continue }
                let denom = sqrt(varP * varN)
                let ncc = denom > 1e-6 ? max(-1.0, min(1.0, (sumPN * invN - meanP * meanN) / denom)) : 0.0
                let score = mad * 0.45 + (1.0 - max(0.0, ncc)) * 0.55
                if score < bestScore {
                    bestScore = score
                    bestShift = prevStartY - nStartY
                    bestNCC = ncc
                    bestMAD = mad
                }
            }

            guard bestNCC >= 0.80 && bestMAD <= 0.08 && abs(bestShift) <= maxShiftSig else {
                return nil
            }
            return BandVote(shiftSig: bestShift, ncc: bestNCC, mad: bestMAD)
        }

        // 在内容区选取 6 个均匀分布的条带
        var votes: [BandVote] = []
        let numBands = 6
        for b in 0..<numBands {
            let frac = Double(b) / Double(max(1, numBands - 1))
            let startY = prevTop + Int((Double(max(0, usablePrevH - bandH)) * frac).rounded())
            if let vote = searchBand(prevStartY: startY) {
                votes.append(vote)
            }
        }

        guard !votes.isEmpty else {
            return ContentShiftResult(
                isDuplicate: false,
                isMatched: false,
                shiftPixels: 0,
                seamPrevY: previousStrip.height,
                seamNextY: 0,
                correlation: 0,
                mad: 1.0
            )
        }

        // 3. 共识聚类：找到得票最多的位移簇（容忍 ±3 行粗搜误差）
        var bestCluster: [BandVote] = []
        for v in votes {
            let cluster = votes.filter { abs($0.shiftSig - v.shiftSig) <= 3 }
            if cluster.count > bestCluster.count {
                bestCluster = cluster
            } else if cluster.count == bestCluster.count {
                let cScore = cluster.map(\.ncc).reduce(0, +)
                let bScore = bestCluster.map(\.ncc).reduce(0, +)
                if cScore > bScore { bestCluster = cluster }
            }
        }

        let sortedShifts = bestCluster.map(\.shiftSig).sorted()
        let medianShiftSig = sortedShifts[sortedShifts.count / 2]

        // 4. 在 1:1 垂直像素分辨率条带上精对齐 `shiftPx`
        let sw = min(previousStrip.width, nextStrip.width)
        let sxRange = innerHorizontalRange(width: sw)
        let prevTopPx = max(0, Int((Double(previousStrip.height) * topIgnoreRatio).rounded()))
        let prevBotPx = max(prevTopPx + 16, previousStrip.height - Int((Double(previousStrip.height) * bottomIgnoreRatio).rounded()))
        let nextTopPx = max(0, Int((Double(nextStrip.height) * topIgnoreRatio).rounded()))
        let nextBotPx = max(nextTopPx + 16, nextStrip.height - Int((Double(nextStrip.height) * bottomIgnoreRatio).rounded()))

        func evalShift(shiftPx: Int, xStride: Int, targetYSamples: Int) -> (mad: Double, ncc: Double, inlierRowRatio: Double, score: Double) {
            let yStart = max(prevTopPx, nextTopPx + shiftPx)
            let yEnd = min(prevBotPx, nextBotPx + shiftPx)
            let overlapH = yEnd - yStart
            guard overlapH >= 24 else { return (1.0, 0.0, 0.0, 1.0) }

            let yStride = max(1, overlapH / targetYSamples)
            var sumP = 0.0, sumN = 0.0, sumP2 = 0.0, sumN2 = 0.0, sumPN = 0.0
            var sumAbs = 0
            var count = 0
            var totalRows = 0
            var inlierRows = 0

            var yP = yStart
            while yP < yEnd {
                let yN = yP - shiftPx
                let pRow = yP * previousStrip.width
                let nRow = yN * nextStrip.width
                var rowDiff = 0
                var rowCnt = 0
                var x = sxRange.lowerBound
                while x < sxRange.upperBound {
                    let pv = Int(previousStrip.pixels[pRow + x])
                    let nv = Int(nextStrip.pixels[nRow + x])
                    let pf = Double(pv)
                    let nf = Double(nv)
                    sumP += pf
                    sumN += nf
                    sumP2 += pf * pf
                    sumN2 += nf * nf
                    sumPN += pf * nf
                    let d = abs(pv - nv)
                    sumAbs += d
                    rowDiff += d
                    rowCnt += 1
                    count += 1
                    x += xStride
                }
                if rowCnt > 0 {
                    totalRows += 1
                    if Double(rowDiff) / Double(rowCnt * 255) <= 0.045 {
                        inlierRows += 1
                    }
                }
                yP += yStride
            }
            guard count > 0, totalRows > 0 else { return (1.0, 0.0, 0.0, 1.0) }
            let invN = 1.0 / Double(count)
            let mad = Double(sumAbs) * invN / 255.0
            let meanP = sumP * invN
            let meanN = sumN * invN
            let varP = max(0, sumP2 * invN - meanP * meanP)
            let varN = max(0, sumN2 * invN - meanN * meanN)
            let inlierRatio = Double(inlierRows) / Double(totalRows)
            if varP < 18 || varN < 18 {
                return (mad, 0.0, inlierRatio, 0.75 + mad)
            }
            let denom = sqrt(varP * varN)
            let ncc = denom > 1e-6 ? max(-1.0, min(1.0, (sumPN * invN - meanP * meanN) / denom)) : 0.0
            let score = mad * 0.35 + (1.0 - max(0.0, ncc)) * 0.40 + (1.0 - inlierRatio) * 0.25
            return (mad, ncc, inlierRatio, score)
        }

        // 同时考虑条带聚类给出的 shiftPx 以及 shiftPx = 0（防止遗漏局部动态重复帧）
        let centerPx = Int((Double(medianShiftSig) * previousSig.scaleY).rounded())
        let radius = max(18, Int(ceil(previousSig.scaleY * 2.2)))

        var bestShiftPx = centerPx
        var bestEval = evalShift(shiftPx: centerPx, xStride: 3, targetYSamples: 140)

        var s = centerPx - radius
        while s <= centerPx + radius {
            let ev = evalShift(shiftPx: s, xStride: 4, targetYSamples: 100)
            if ev.score < bestEval.score {
                bestEval = ev
                bestShiftPx = s
            }
            s += 2
        }
        for fineS in (bestShiftPx - 3)...(bestShiftPx + 3) {
            let ev = evalShift(shiftPx: fineS, xStride: 2, targetYSamples: 160)
            if ev.score < bestEval.score {
                bestEval = ev
                bestShiftPx = fineS
            }
        }

        // 5. 校验置信度：至少满足高 NCC 或高行内点一致率
        let isConfident =
            (bestEval.ncc >= 0.80 && bestEval.mad <= 0.065) ||
            (bestEval.inlierRowRatio >= 0.65 && bestEval.ncc >= 0.65) ||
            (bestEval.ncc >= 0.90 && bestEval.mad <= 0.10)

        guard isConfident else {
            return ContentShiftResult(
                isDuplicate: false,
                isMatched: false,
                shiftPixels: 0,
                seamPrevY: previousStrip.height,
                seamNextY: 0,
                correlation: bestEval.ncc,
                mad: bestEval.mad
            )
        }

        // 若位移过小（未滚动），或允许时遇到向上回滚，判定为重复帧跳过
        if abs(bestShiftPx) <= 12 || (treatNegativeAsDuplicate && bestShiftPx <= 12) {
            return ContentShiftResult(
                isDuplicate: true,
                isMatched: true,
                shiftPixels: bestShiftPx,
                seamPrevY: previousStrip.height,
                seamNextY: nextStrip.height,
                correlation: bestEval.ncc,
                mad: bestEval.mad
            )
        }

        // 6. 在重叠区域内寻找最优水平安全切线 `seamPrevY`
        //    注意：无论 `next` 顶部导航栏是否折叠/展开，都严格用 `seamNextY = seamPrevY - bestShiftPx` 保证零像素错位！
        let ovStart = max(prevTopPx, nextTopPx + bestShiftPx)
        let ovEnd = min(prevBotPx, nextBotPx + bestShiftPx)
        let overlapH = max(0, ovEnd - ovStart)

        var bestSeamPrevY = ovEnd
        if overlapH >= 48 {
            let margin = min(overlapH / 5, 90)
            let lo = ovStart + margin
            let hi = ovEnd - margin
            if hi > lo {
                let xStride = max(1, sxRange.count / 96)
                let yStride = max(1, (hi - lo) / 120)
                var bestCost = Double.greatestFiniteMagnitude
                var yP = lo
                while yP <= hi {
                    let yN = yP - bestShiftPx
                    guard yP > 1, yP < previousStrip.height - 2,
                          yN > 1, yN < nextStrip.height - 2 else {
                        yP += yStride
                        continue
                    }
                    var diffSum = 0
                    var edgeSum = 0
                    var cnt = 0
                    for dy in -1...1 {
                        let pRow = (yP + dy) * previousStrip.width
                        let nRow = (yN + dy) * nextStrip.width
                        let pBelow = (yP + dy + 1) * previousStrip.width
                        var x = sxRange.lowerBound
                        while x < sxRange.upperBound - xStride {
                            let pv = Int(previousStrip.pixels[pRow + x])
                            let nv = Int(nextStrip.pixels[nRow + x])
                            let pvR = Int(previousStrip.pixels[pRow + x + xStride])
                            let pvB = Int(previousStrip.pixels[pBelow + x])
                            diffSum += abs(pv - nv)
                            edgeSum += abs(pv - pvR) + abs(pv - pvB)
                            cnt += 1
                            x += xStride
                        }
                    }
                    if cnt > 0 {
                        let cost = (Double(diffSum) / Double(cnt * 255)) * 3.0 + (Double(edgeSum) / Double(cnt * 510))
                        if cost < bestCost {
                            bestCost = cost
                            bestSeamPrevY = yP
                        }
                    }
                    yP += yStride
                }
            }
        }

        let seamNextY = max(0, min(nextStrip.height - 1, bestSeamPrevY - bestShiftPx))
        return ContentShiftResult(
            isDuplicate: false,
            isMatched: true,
            shiftPixels: bestShiftPx,
            seamPrevY: bestSeamPrevY,
            seamNextY: seamNextY,
            correlation: bestEval.ncc,
            mad: bestEval.mad
        )
    }

    /// 快速估计相邻两帧的主要垂直滚动方向（返回带符号的粗位移：`>0` 表示向下滚，`<0` 表示向上滚）
    public static func estimateSignedShift(
        previous: GrayscaleSignature,
        next: GrayscaleSignature,
        topIgnoreRatio: Double = 0.10,
        bottomIgnoreRatio: Double = 0.08
    ) -> Int? {
        let w = min(previous.width, next.width)
        let hPrev = previous.height
        let hNext = next.height
        let xRange = innerHorizontalRange(width: w)

        let prevTop = max(0, Int((Double(hPrev) * topIgnoreRatio).rounded()))
        let prevBottom = max(prevTop + 16, hPrev - Int((Double(hPrev) * bottomIgnoreRatio).rounded()))
        let nextTop = max(0, Int((Double(hNext) * topIgnoreRatio).rounded()))
        let nextBottom = max(nextTop + 16, hNext - Int((Double(hNext) * bottomIgnoreRatio).rounded()))

        let usablePrevH = prevBottom - prevTop
        let usableNextH = nextBottom - nextTop
        let minUsableH = min(usablePrevH, usableNextH)
        guard minUsableH >= 24 else { return nil }

        let bandH = max(14, min(28, minUsableH / 6))
        let xStride = max(1, xRange.count / 32)
        let searchLo = nextTop
        let searchHi = nextBottom - bandH
        guard searchHi >= searchLo else { return nil }

        var shifts: [Int] = []
        let numBands = 4
        for b in 0..<numBands {
            let frac = 0.15 + 0.70 * (Double(b) / Double(max(1, numBands - 1)))
            let pStartY = prevTop + Int((Double(max(0, usablePrevH - bandH)) * frac).rounded())

            var bestShift = 0
            var bestNCC = -1.0
            var bestMAD = 1.0
            var bestScore = Double.greatestFiniteMagnitude

            for nStartY in searchLo...searchHi {
                var sumP = 0.0, sumN = 0.0, sumP2 = 0.0, sumN2 = 0.0, sumPN = 0.0
                var sumAbs = 0
                var count = 0
                var dy = 0
                while dy < bandH {
                    let pRow = (pStartY + dy) * previous.width
                    let nRow = (nStartY + dy) * next.width
                    var x = xRange.lowerBound
                    while x < xRange.upperBound {
                        let pv = Int(previous.pixels[pRow + x])
                        let nv = Int(next.pixels[nRow + x])
                        let pf = Double(pv), nf = Double(nv)
                        sumP += pf; sumN += nf
                        sumP2 += pf * pf; sumN2 += nf * nf
                        sumPN += pf * nf
                        sumAbs += abs(pv - nv)
                        count += 1
                        x += xStride
                    }
                    dy += 1
                }
                guard count > 0 else { continue }
                let invN = 1.0 / Double(count)
                let mad = Double(sumAbs) * invN / 255.0
                let meanP = sumP * invN, meanN = sumN * invN
                let varP = max(0, sumP2 * invN - meanP * meanP)
                let varN = max(0, sumN2 * invN - meanN * meanN)
                if varP < 25 || varN < 25 { continue }
                let denom = sqrt(varP * varN)
                let ncc = denom > 1e-6 ? max(-1.0, min(1.0, (sumPN * invN - meanP * meanN) / denom)) : 0.0
                let score = mad * 0.45 + (1.0 - max(0.0, ncc)) * 0.55
                if score < bestScore {
                    bestScore = score
                    bestShift = pStartY - nStartY
                    bestNCC = ncc
                    bestMAD = mad
                }
            }
            if bestNCC >= 0.80 && bestMAD <= 0.08 && abs(bestShift) >= 3 {
                shifts.append(bestShift)
            }
        }
        guard !shifts.isEmpty else { return nil }
        let sorted = shifts.sorted()
        return sorted[sorted.count / 2]
    }

    /// 兼容原有 API：基于灰度签名检测垂直重叠（已升级为 MAD + NCC，彻底防止白底误匹配）
    public static func detectVerticalOverlap(
        previous: GrayscaleSignature,
        next: GrayscaleSignature,
        topIgnoreRatio: Double = 0.08,
        bottomIgnoreRatio: Double = 0.06,
        duplicateThreshold: Double = 0.015
    ) -> OverlapResult {
        let diff = contentDifference(
            between: previous,
            and: next,
            topIgnoreRatio: topIgnoreRatio,
            bottomIgnoreRatio: bottomIgnoreRatio
        )
        if diff < duplicateThreshold {
            return OverlapResult(
                overlapPixels: previous.originalHeight,
                normalizedDifference: diff,
                isDuplicate: true,
                correlation: 1.0,
                seamOffset: 0
            )
        }

        let candidates = findCoarseCandidates(
            previous: previous,
            next: next,
            topIgnoreRatio: topIgnoreRatio,
            bottomIgnoreRatio: bottomIgnoreRatio,
            maxCandidates: 1
        )
        guard let best = candidates.first else {
            return OverlapResult(overlapPixels: 0, normalizedDifference: 1.0, isDuplicate: false)
        }

        let isReliable =
            (best.ncc >= 0.72 && best.mad <= 0.09) ||
            (best.ncc >= 0.85 && best.mad <= 0.13) ||
            (best.mad <= 0.012 && best.ncc >= 0.45)

        if !isReliable {
            return OverlapResult(
                overlapPixels: 0,
                normalizedDifference: best.mad,
                isDuplicate: false,
                correlation: best.ncc,
                seamOffset: 0
            )
        }

        let originalOverlapPx = Int((Double(best.overlapSig) * previous.scaleY).rounded())
        return OverlapResult(
            overlapPixels: max(0, originalOverlapPx),
            normalizedDifference: best.mad,
            isDuplicate: false,
            correlation: best.ncc,
            seamOffset: 0
        )
    }

    /// 两阶段高精度垂直重叠检测：
    /// 1) 粗搜（灰度签名）找 Top-5 候选
    /// 2) 精搜（1:1 垂直像素分辨率条带）逐像素对齐至 0~1px 误差
    /// 3) 在重叠区内搜索差异最小且边缘最平滑的安全切线 `seamOffset`
    public static func detectVerticalOverlapExact(
        previousSig: GrayscaleSignature,
        nextSig: GrayscaleSignature,
        previousStrip: VerticalStrip,
        nextStrip: VerticalStrip,
        topIgnoreRatio: Double = 0.08,
        bottomIgnoreRatio: Double = 0.06,
        duplicateThreshold: Double = 0.015
    ) -> OverlapResult {
        let diff = contentDifference(
            between: previousSig,
            and: nextSig,
            topIgnoreRatio: topIgnoreRatio,
            bottomIgnoreRatio: bottomIgnoreRatio
        )
        if diff < duplicateThreshold {
            return OverlapResult(
                overlapPixels: previousStrip.height,
                normalizedDifference: diff,
                isDuplicate: true,
                correlation: 1.0,
                seamOffset: 0
            )
        }

        let candidates = findCoarseCandidates(
            previous: previousSig,
            next: nextSig,
            topIgnoreRatio: topIgnoreRatio,
            bottomIgnoreRatio: bottomIgnoreRatio,
            maxCandidates: 5
        )
        guard !candidates.isEmpty else {
            return OverlapResult(overlapPixels: 0, normalizedDifference: 1.0, isDuplicate: false)
        }

        let w = min(previousStrip.width, nextStrip.width)
        let xRange = innerHorizontalRange(width: w)

        let prevTopPx = max(0, Int((Double(previousStrip.height) * topIgnoreRatio).rounded()))
        let prevBottomPx = max(prevTopPx + 16, previousStrip.height - Int((Double(previousStrip.height) * bottomIgnoreRatio).rounded()))
        let nextTopPx = max(0, Int((Double(nextStrip.height) * topIgnoreRatio).rounded()))
        let nextBottomPx = max(nextTopPx + 16, nextStrip.height - Int((Double(nextStrip.height) * bottomIgnoreRatio).rounded()))

        let usablePrevH = prevBottomPx - prevTopPx
        let usableNextH = nextBottomPx - nextTopPx
        let minUsableH = min(usablePrevH, usableNextH)
        let minAllowedOverlapPx = max(24, Int((Double(minUsableH) * 0.045).rounded()))
        let maxAllowedOverlapPx = minUsableH - 4
        guard maxAllowedOverlapPx > minAllowedOverlapPx else {
            return OverlapResult(overlapPixels: 0, normalizedDifference: 1.0, isDuplicate: false)
        }

        func evaluateExact(
            overlapPx: Int,
            xStride: Int,
            targetYSamples: Int
        ) -> (mad: Double, ncc: Double, outlierRatio: Double, score: Double) {
            let yStride = max(1, overlapPx / targetYSamples)
            let prevStartY = prevBottomPx - overlapPx

            var sumP = 0.0
            var sumN = 0.0
            var sumP2 = 0.0
            var sumN2 = 0.0
            var sumPN = 0.0
            var sumAbs = 0
            var outlierCount = 0
            var count = 0

            var dy = 0
            while dy < overlapPx {
                let pRow = (prevStartY + dy) * previousStrip.width
                let nRow = (nextTopPx + dy) * nextStrip.width
                var x = xRange.lowerBound
                while x < xRange.upperBound {
                    let pv = Int(previousStrip.pixels[pRow + x])
                    let nv = Int(nextStrip.pixels[nRow + x])
                    let diff = abs(pv - nv)
                    let pf = Double(pv)
                    let nf = Double(nv)
                    sumP += pf
                    sumN += nf
                    sumP2 += pf * pf
                    sumN2 += nf * nf
                    sumPN += pf * nf
                    sumAbs += diff
                    if diff > 28 {
                        outlierCount += 1
                    }
                    count += 1
                    x += xStride
                }
                dy += yStride
            }

            guard count > 0 else { return (1.0, 0.0, 1.0, 1.0) }
            let invN = 1.0 / Double(count)
            let mad = Double(sumAbs) * invN / 255.0
            let outlierRatio = Double(outlierCount) * invN
            let meanP = sumP * invN
            let meanN = sumN * invN
            let varP = max(0.0, sumP2 * invN - meanP * meanP)
            let varN = max(0.0, sumN2 * invN - meanN * meanN)

            if varP < 18.0 || varN < 18.0 {
                return (mad, 0.0, outlierRatio, 0.75 + mad)
            }
            let denom = sqrt(varP * varN)
            let ncc = denom > 1e-6 ? max(-1.0, min(1.0, (sumPN * invN - meanP * meanN) / denom)) : 0.0
            let score = mad * 0.40 + (1.0 - max(0.0, ncc)) * 0.45 + outlierRatio * 0.15
            return (mad, ncc, outlierRatio, score)
        }

        let searchRadius = max(18, Int(ceil(previousSig.scaleY * 1.8)))
        var bestOverlapPx = 0
        var bestMAD = 1.0
        var bestNCC = 0.0
        var bestOutlierRatio = 1.0
        var bestScore = Double.greatestFiniteMagnitude

        for cand in candidates {
            let centerPx = Int((Double(cand.overlapSig) * previousSig.scaleY).rounded())
            let lo = max(minAllowedOverlapPx, centerPx - searchRadius)
            let hi = min(maxAllowedOverlapPx, centerPx + searchRadius)
            guard lo <= hi else { continue }

            // 2px 步长快速定位极值附近
            var localBestOv = lo
            var localBestScore = Double.greatestFiniteMagnitude
            var ov = lo
            while ov <= hi {
                let eval = evaluateExact(overlapPx: ov, xStride: 4, targetYSamples: 110)
                if eval.score < localBestScore {
                    localBestScore = eval.score
                    localBestOv = ov
                }
                ov += 2
            }

            // 1px 逐像素精搜
            let fineLo = max(lo, localBestOv - 3)
            let fineHi = min(hi, localBestOv + 3)
            for fineOv in fineLo...fineHi {
                let eval = evaluateExact(overlapPx: fineOv, xStride: 2, targetYSamples: 180)
                if eval.score < bestScore {
                    bestScore = eval.score
                    bestOverlapPx = fineOv
                    bestMAD = eval.mad
                    bestNCC = eval.ncc
                    bestOutlierRatio = eval.outlierRatio
                }
            }
        }

        // 严格置信度校验：结合 NCC、MAD 与大差异像素占比，杜绝周期性文字行在无重叠时的误匹配
        let isReliable =
            (bestNCC >= 0.85 && bestMAD <= 0.045 && bestOutlierRatio <= 0.06) ||
            (bestNCC >= 0.92 && bestMAD <= 0.08 && bestOutlierRatio <= 0.10) ||
            (bestMAD <= 0.010 && bestOutlierRatio <= 0.015 && bestNCC >= 0.55)

        guard isReliable else {
            return OverlapResult(
                overlapPixels: 0,
                normalizedDifference: bestMAD,
                isDuplicate: false,
                correlation: bestNCC,
                seamOffset: 0
            )
        }

        let seamOffset = findBestSeamOffset(
            overlapPx: bestOverlapPx,
            prevBottomPx: prevBottomPx,
            nextTopPx: nextTopPx,
            previousStrip: previousStrip,
            nextStrip: nextStrip,
            xRange: xRange
        )

        return OverlapResult(
            overlapPixels: bestOverlapPx,
            normalizedDifference: bestMAD,
            isDuplicate: false,
            correlation: bestNCC,
            seamOffset: seamOffset
        )
    }

    /// 在重叠区域内寻找最优水平切线（避开上下边缘的半透明栏扩散，并优先落在文字/卡片之间的空白平滑行上）
    private static func findBestSeamOffset(
        overlapPx: Int,
        prevBottomPx: Int,
        nextTopPx: Int,
        previousStrip: VerticalStrip,
        nextStrip: VerticalStrip,
        xRange: Range<Int>
    ) -> Int {
        guard overlapPx >= 32 else { return 0 }

        // 避开重叠区最顶与最底各 ~15%（防止半透明导航栏/底栏毛玻璃边缘渗入接缝）
        let margin = overlapPx >= 120 ? min(overlapPx / 5, 90) : (overlapPx / 6)
        let minOffset = max(0, margin)
        let maxOffset = max(minOffset, overlapPx - margin)
        guard maxOffset > minOffset else { return overlapPx / 2 }

        let xStride = max(1, xRange.count / 96)
        let yStride = max(1, (maxOffset - minOffset) / 140)

        var bestOffset = (minOffset + maxOffset) / 2
        var bestCost = Double.greatestFiniteMagnitude

        var offset = minOffset
        while offset <= maxOffset {
            let yPrev = prevBottomPx - offset
            let yNext = nextTopPx + overlapPx - offset
            guard yPrev > 1, yPrev < previousStrip.height - 2,
                  yNext > 1, yNext < nextStrip.height - 2 else {
                offset += yStride
                continue
            }

            // 评估 3 行窗口的匹配误差与梯度能量（空白行梯度趋近 0）
            var diffSum = 0
            var edgeSum = 0
            var count = 0

            for dy in -1...1 {
                let pRow = (yPrev + dy) * previousStrip.width
                let nRow = (yNext + dy) * nextStrip.width
                let pRowBelow = (yPrev + dy + 1) * previousStrip.width
                var x = xRange.lowerBound
                while x < xRange.upperBound - xStride {
                    let pv = Int(previousStrip.pixels[pRow + x])
                    let nv = Int(nextStrip.pixels[nRow + x])
                    let pvRight = Int(previousStrip.pixels[pRow + x + xStride])
                    let pvBelow = Int(previousStrip.pixels[pRowBelow + x])
                    diffSum += abs(pv - nv)
                    edgeSum += abs(pv - pvRight) + abs(pv - pvBelow)
                    count += 1
                    x += xStride
                }
            }

            if count > 0 {
                let normDiff = Double(diffSum) / Double(count * 255)
                let normEdge = Double(edgeSum) / Double(count * 510)
                let cost = normDiff * 3.0 + normEdge * 1.0
                if cost < bestCost {
                    bestCost = cost
                    bestOffset = offset
                }
            }
            offset += yStride
        }

        return bestOffset
    }
}
