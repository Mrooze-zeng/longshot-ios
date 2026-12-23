import XCTest
import CoreGraphics
@testable import LongShotApp

final class OverlapAndStitchTests: XCTestCase {
    private func makeSyntheticScrollPage(width: Int, totalHeight: Int) -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: width,
            height: totalHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: totalHeight))

        // 绘制具有明显垂直纹理的非重复水平条带，模拟真实列表页面
        var y = 0
        var idx = 0
        while y < totalHeight {
            let h = 24
            let r = CGFloat((idx * 53) % 220) / 255.0
            let g = CGFloat((idx * 97) % 220) / 255.0
            let b = CGFloat((idx * 149) % 220) / 255.0
            ctx.setFillColor(CGColor(red: r, green: g, blue: b, alpha: 1))
            let barW = CGFloat(width) * (0.4 + 0.5 * CGFloat((idx * 37) % 10) / 10.0)
            ctx.fill(CGRect(x: 16, y: CGFloat(y), width: barW, height: CGFloat(h - 4)))
            y += h
            idx += 1
        }
        return ctx.makeImage()!
    }

    func testDetectsVerticalOverlapAndStitches() throws {
        let pageW = 300
        let frameH = 400
        let shift = 240
        let fullPage = makeSyntheticScrollPage(width: pageW, totalHeight: frameH + shift)

        let frame1 = fullPage.cropping(to: CGRect(x: 0, y: 0, width: pageW, height: frameH))!
        let frame2 = fullPage.cropping(to: CGRect(x: 0, y: shift, width: pageW, height: frameH))!

        let settings = StitchSettings(
            topIgnoreRatio: 0.0,
            bottomIgnoreRatio: 0.0,
            outputFormat: .png
        )
        let output = try ImageStitcher.stitch(images: [frame1, frame2], settings: settings)

        XCTAssertEqual(output.width, pageW)
        XCTAssertEqual(output.frameCount, 2)
        // 允许降采样误差在 ±12px 以内
        let expectedH = frameH + shift
        XCTAssertLessThan(abs(output.height - expectedH), 12)
    }

    func testDetectsDuplicateFrame() throws {
        let frame = makeSyntheticScrollPage(width: 240, totalHeight: 360)
        let sig1 = try XCTUnwrap(OverlapDetector.makeSignature(from: frame))
        let sig2 = try XCTUnwrap(OverlapDetector.makeSignature(from: frame))

        let overlap = OverlapDetector.detectVerticalOverlap(previous: sig1, next: sig2)
        XCTAssertTrue(overlap.isDuplicate)
    }

    func testDetectsFixedStatusBarAndBottomBar() throws {
        let w = 240
        let h = 400
        let topBarH = 40
        let bottomBarH = 28

        let base = makeSyntheticScrollPage(width: w, totalHeight: h * 2)
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        func composeFrame(scrollY: Int) -> CGImage {
            let ctx = CGContext(
                data: nil,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            let content = base.cropping(to: CGRect(x: 0, y: scrollY, width: w, height: h))!
            ctx.draw(content, in: CGRect(x: 0, y: 0, width: w, height: h))

            // 固定顶部状态栏与底部 Home Bar（注意 CoreGraphics 原点在左下角）
            ctx.setFillColor(CGColor(red: 0.92, green: 0.92, blue: 0.94, alpha: 1))
            ctx.fill(CGRect(x: 0, y: h - topBarH, width: w, height: topBarH))
            ctx.setFillColor(CGColor(red: 0.12, green: 0.12, blue: 0.14, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: bottomBarH))
            return ctx.makeImage()!
        }

        let f1 = composeFrame(scrollY: 0)
        let f2 = composeFrame(scrollY: 160)
        let sig1 = try XCTUnwrap(OverlapDetector.makeSignature(from: f1))
        let sig2 = try XCTUnwrap(OverlapDetector.makeSignature(from: f2))

        let insets = OverlapDetector.detectFixedChrome(previous: sig1, next: sig2)
        XCTAssertGreaterThan(insets.topRatio, 0.07)
        XCTAssertGreaterThan(insets.bottomRatio, 0.04)
    }

    func testSplitUltraLongImageIntoSegments() throws {
        let img = makeSyntheticScrollPage(width: 240, totalHeight: 1700)
        let segments = try ImageStitcher.split(
            image: img,
            maxSegmentHeightPx: 600,
            format: .png,
            quality: 1.0
        )

        XCTAssertEqual(segments.count, 3)
        XCTAssertEqual(segments[0].height, 600)
        XCTAssertEqual(segments[1].height, 600)
        XCTAssertEqual(segments[2].height, 500)
    }

    // MARK: - Realistic iOS Page Helpers & Regression Tests

    private func makeRealisticArticlePage(width: Int, totalHeight: Int) -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: width,
            height: totalHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: totalHeight))

        var y = 40
        var lineIdx = 0
        while y < totalHeight - 40 {
            if lineIdx % 12 == 0 {
                y += 80
                lineIdx += 1
                continue
            }
            ctx.setFillColor(CGColor(red: 0.12, green: 0.12, blue: 0.15, alpha: 1))
            var x = 40
            let words = 4 + ((lineIdx * 17 + 3) % 6)
            for wIdx in 0..<words {
                let wordW = 40 + (((lineIdx * 31 + wIdx * 47) % 100))
                if x + wordW > width - 40 { break }
                ctx.fill(CGRect(x: x, y: y, width: wordW, height: 14))
                x += wordW + 16
            }
            y += 38
            lineIdx += 1
        }
        return ctx.makeImage()!
    }

    private func composeDeviceFrame(
        page: CGImage,
        scrollY: Int,
        width: Int,
        height: Int,
        topChromeH: Int,
        bottomChromeH: Int,
        clockVariant: Int
    ) -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let contentH = height - topChromeH - bottomChromeH
        if let content = page.cropping(to: CGRect(x: 0, y: scrollY, width: width, height: contentH)) {
            ctx.draw(content, in: CGRect(x: 0, y: bottomChromeH, width: width, height: contentH))
        }

        // Top status bar + nav bar
        ctx.setFillColor(CGColor(red: 0.96, green: 0.96, blue: 0.98, alpha: 1))
        ctx.fill(CGRect(x: 0, y: height - topChromeH, width: width, height: topChromeH))
        ctx.setFillColor(CGColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1))
        ctx.fill(CGRect(x: width / 2 - 60, y: height - topChromeH + 22, width: 120, height: 22))
        // Changing clock / red recording pill inside top status bar
        if clockVariant % 2 == 0 {
            ctx.setFillColor(CGColor(red: 0.9, green: 0.15, blue: 0.15, alpha: 1))
            ctx.fill(CGRect(x: 36, y: height - 58, width: 90, height: 32))
        } else {
            ctx.setFillColor(CGColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1))
            ctx.fill(CGRect(x: 42, y: height - 54, width: 72, height: 24))
        }

        // Bottom tab bar + home indicator
        ctx.setFillColor(CGColor(red: 0.96, green: 0.96, blue: 0.98, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: bottomChromeH))
        ctx.setFillColor(CGColor(red: 0.12, green: 0.12, blue: 0.14, alpha: 1))
        ctx.fill(CGRect(x: width / 2 - 110, y: 14, width: 220, height: 8))
        return ctx.makeImage()!
    }

    func testDetectsFixedChromeDespiteStatusBarClockChangeAndAlignsAccurately() throws {
        let w = 640
        let h = 1380
        let topChromeH = 160
        let bottomChromeH = 130
        let page = makeRealisticArticlePage(width: w, totalHeight: 5000)
        let shifts = [0, 620, 1275, 1890]

        let frames = shifts.enumerated().map { idx, sy in
            composeDeviceFrame(
                page: page,
                scrollY: sy,
                width: w,
                height: h,
                topChromeH: topChromeH,
                bottomChromeH: bottomChromeH,
                clockVariant: idx
            )
        }

        let sigs = frames.compactMap { OverlapDetector.makeSignature(from: $0, targetWidth: 160) }
        let chrome = OverlapDetector.detectFixedChrome(signatures: sigs)
        XCTAssertGreaterThan(chrome.topRatio, 0.10)
        XCTAssertGreaterThan(chrome.bottomRatio, 0.08)

        let output = try ImageStitcher.stitch(images: frames, settings: .default)
        let expectedH = h + shifts.last!
        XCTAssertEqual(output.frameCount, 4)
        XCTAssertLessThanOrEqual(abs(output.height - expectedH), 4)
    }

    func testRejectsFalseOverlapOnNonOverlappingWhiteBackgroundText() throws {
        let w = 640
        let h = 1380
        let topChromeH = 160
        let bottomChromeH = 130
        let page = makeRealisticArticlePage(width: w, totalHeight: 5000)

        let f1 = composeDeviceFrame(page: page, scrollY: 0, width: w, height: h, topChromeH: topChromeH, bottomChromeH: bottomChromeH, clockVariant: 1)
        let f2 = composeDeviceFrame(page: page, scrollY: 1400, width: w, height: h, topChromeH: topChromeH, bottomChromeH: bottomChromeH, clockVariant: 1)

        let s1 = try XCTUnwrap(OverlapDetector.makeSignature(from: f1, targetWidth: 160))
        let s2 = try XCTUnwrap(OverlapDetector.makeSignature(from: f2, targetWidth: 160))
        let st1 = try XCTUnwrap(OverlapDetector.makeVerticalStrip(from: f1))
        let st2 = try XCTUnwrap(OverlapDetector.makeVerticalStrip(from: f2))

        let res = OverlapDetector.detectVerticalOverlapExact(
            previousSig: s1,
            nextSig: s2,
            previousStrip: st1,
            nextStrip: st2,
            topIgnoreRatio: 0.12,
            bottomIgnoreRatio: 0.10
        )
        XCTAssertEqual(res.overlapPixels, 0)
        XCTAssertFalse(res.isDuplicate)
    }

    func testTrimsBroadcastTransitionFramesAndHandlesTrailingDuplicate() throws {
        let w = 640
        let h = 1380
        let topChromeH = 160
        let bottomChromeH = 130
        let page = makeRealisticArticlePage(width: w, totalHeight: 5000)
        let shifts = [0, 620, 1240]

        let realFrames = shifts.enumerated().map { idx, sy in
            composeDeviceFrame(
                page: page,
                scrollY: sy,
                width: w,
                height: h,
                topChromeH: topChromeH,
                bottomChromeH: bottomChromeH,
                clockVariant: idx
            )
        }
        let junkLead = makeSyntheticScrollPage(width: w, totalHeight: h)
        let junkTail = makeSyntheticScrollPage(width: w, totalHeight: h)

        // 包含首尾过渡废帧 + 末尾重复帧
        let allFrames = [junkLead] + realFrames + [realFrames.last!, junkTail]
        let output = try ImageStitcher.stitch(
            images: allFrames,
            settings: .default,
            trimBroadcastTransitionFrames: true
        )
        let expectedH = h + shifts.last!
        XCTAssertEqual(output.frameCount, 3)
        XCTAssertLessThanOrEqual(abs(output.height - expectedH), 4)
    }

    func testDeduplicatesScrollBackAndNearDuplicateWithDynamicRegion() throws {
        let w = 640
        let h = 1380
        let topChromeH = 160
        let bottomChromeH = 130
        let page = makeRealisticArticlePage(width: w, totalHeight: 5000)

        let f0 = composeDeviceFrame(page: page, scrollY: 0, width: w, height: h, topChromeH: topChromeH, bottomChromeH: bottomChromeH, clockVariant: 0)
        let f1 = composeDeviceFrame(page: page, scrollY: 600, width: w, height: h, topChromeH: topChromeH, bottomChromeH: bottomChromeH, clockVariant: 1)
        let fBack = composeDeviceFrame(page: page, scrollY: 480, width: w, height: h, topChromeH: topChromeH, bottomChromeH: bottomChromeH, clockVariant: 2)
        let f2 = composeDeviceFrame(page: page, scrollY: 1180, width: w, height: h, topChromeH: topChromeH, bottomChromeH: bottomChromeH, clockVariant: 3)

        let output = try ImageStitcher.stitch(images: [f0, f1, fBack, f2], settings: .default)
        let expectedH = h + 1180
        XCTAssertEqual(output.frameCount, 3)
        XCTAssertLessThanOrEqual(abs(output.height - expectedH), 4)
    }

    func testBottomToTopScrollRecordingAutoReversesAndStitchesAccurately() throws {
        let w = 640
        let h = 1380
        let topChromeH = 160
        let bottomChromeH = 130
        let page = makeRealisticArticlePage(width: w, totalHeight: 5000)

        // 模拟用户从下往上滚动录屏（例如聊天记录）：1860 -> 1240 -> 620 -> 0
        let upwardScrollYs = [1860, 1240, 620, 0]
        let frames = upwardScrollYs.enumerated().map { idx, sy in
            composeDeviceFrame(
                page: page,
                scrollY: sy,
                width: w,
                height: h,
                topChromeH: topChromeH,
                bottomChromeH: bottomChromeH,
                clockVariant: idx
            )
        }

        let output = try ImageStitcher.stitch(images: frames, settings: .default)
        let expectedH = h + 1860
        XCTAssertEqual(output.frameCount, 4)
        XCTAssertLessThanOrEqual(abs(output.height - expectedH), 4)
    }

    func testDetectsAndRemovesVerticalScrollbar() throws {
        let w = 640
        let h = 1200
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        // 白色背景
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        // 右侧边缘绘制一个 8px 宽、220px 高的灰色滚动指示条（CoreGraphics 左下角原点）
        ctx.setFillColor(CGColor(red: 0.6, green: 0.6, blue: 0.6, alpha: 1))
        ctx.fill(CGRect(x: w - 14, y: 400, width: 8, height: 220))

        let withBar = try XCTUnwrap(ctx.makeImage())
        let detected = try XCTUnwrap(ScrollbarCleaner.detectIndicatorRect(in: withBar))
        XCTAssertGreaterThan(detected.height, 180)
        XCTAssertLessThanOrEqual(detected.width, 20)

        let cleaned = try XCTUnwrap(ScrollbarCleaner.removingIndicator(in: withBar, rect: detected))
        XCTAssertNil(ScrollbarCleaner.detectIndicatorRect(in: cleaned))
    }
}
