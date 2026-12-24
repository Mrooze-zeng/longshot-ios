import SwiftUI
import UIKit
import ImageIO

/// 预览画布内联交互模式（全部在同一画布上完成，无独立弹窗）
enum CanvasEditMode: String, CaseIterable, Identifiable {
    case view
    case crop
    case redact

    var id: String { rawValue }
}

/// 打码遮挡方式：默认 `solid` 纯黑实心覆盖，彻底丢弃底层像素，防止 AI/超分算法还原
enum RedactStyle: String, CaseIterable, Identifiable {
    case solid
    case mosaic

    var id: String { rawValue }
}

/// 统一内联编辑状态（直接作用于预览画布，无需弹出独立裁剪/打码页面）
struct UnifiedCanvasEditState: Equatable {
    var topRatio: Double = 0
    var bottomRatio: Double = 0
    var leftRatio: Double = 0
    var rightRatio: Double = 0
    /// 归一化（0...1）打码区域列表
    var mosaicMasks: [CGRect] = []
    /// 默认使用不可逆纯色实心块覆盖
    var redactStyle: RedactStyle = .solid

    var hasCropChanges: Bool {
        topRatio > 0.002 || bottomRatio > 0.002 || leftRatio > 0.002 || rightRatio > 0.002
    }

    var hasChanges: Bool {
        hasCropChanges || !mosaicMasks.isEmpty
    }

    mutating func reset() {
        topRatio = 0
        bottomRatio = 0
        leftRatio = 0
        rightRatio = 0
        mosaicMasks.removeAll()
    }
}

/// 叠加在长图预览画布上的统一交互层：
/// - `view` 模式：单指顺畅滚动浏览长图，同时保留已框选的打码/裁剪预览
/// - `crop` 模式：仅拖动四边蓝白手柄调整裁剪范围，框内与框外其他区域均可直接滑动浏览
/// - `redact` 模式：禁用画布滚动冲突，单指直接拖动即可精准框选马赛克区域
struct UnifiedEditCanvasOverlay: View {
    @Binding var editState: UnifiedCanvasEditState
    let mode: CanvasEditMode

    @State private var draftStart: CGPoint?
    @State private var draftCurrent: CGPoint?
    @State private var dragStartRatios: (top: Double, bottom: Double, left: Double, right: Double)?

    private var activeDraftRect: CGRect? {
        guard let start = draftStart, let current = draftCurrent else { return nil }
        return CGRect(
            x: min(start.x, current.x),
            y: min(start.y, current.y),
            width: abs(current.x - start.x),
            height: abs(current.y - start.y)
        )
    }

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let h = max(1, geo.size.height)
            let cropX = w * editState.leftRatio
            let cropY = h * editState.topRatio
            let cropW = max(28, w * (1.0 - editState.leftRatio - editState.rightRatio))
            let cropH = max(28, h * (1.0 - editState.topRatio - editState.bottomRatio))

            ZStack(alignment: .topLeading) {
                // 打码模式：单指直接拖拽框选（使用固定画布坐标系，无长按延迟，不与滚动冲突）
                if mode == .redact {
                    Color.clear
                        .frame(width: w, height: h)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 2, coordinateSpace: .named("redactCanvas"))
                                .onChanged { value in
                                    if draftStart == nil {
                                        let sx = min(1, max(0, value.startLocation.x / w))
                                        let sy = min(1, max(0, value.startLocation.y / h))
                                        draftStart = CGPoint(x: sx, y: sy)
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    }
                                    let cx = min(1, max(0, value.location.x / w))
                                    let cy = min(1, max(0, value.location.y / h))
                                    draftCurrent = CGPoint(x: cx, y: cy)
                                }
                                .onEnded { _ in
                                    if let rect = activeDraftRect, rect.width > 0.015, rect.height > 0.005 {
                                        editState.mosaicMasks.append(rect)
                                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                    }
                                    draftStart = nil
                                    draftCurrent = nil
                                }
                        )
                }

                // 已框选的隐私打码预览块（实心模式完全不透明，所见即所得）
                ForEach(Array(editState.mosaicMasks.enumerated()), id: \.offset) { _, mask in
                    Rectangle()
                        .fill(editState.redactStyle == .solid ? Color.black : Color.black.opacity(0.68))
                        .overlay(
                            Rectangle()
                                .stroke(Color.white.opacity(editState.redactStyle == .solid ? 0.35 : 0.9), lineWidth: 1)
                        )
                        .frame(width: mask.width * w, height: mask.height * h)
                        .offset(x: mask.minX * w, y: mask.minY * h)
                        .allowsHitTesting(false)
                }

                // 正在拖拽的马赛克选区
                if let draft = activeDraftRect {
                    Rectangle()
                        .fill(Color.accentColor.opacity(0.30))
                        .overlay(
                            Rectangle()
                                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                        )
                        .frame(width: draft.width * w, height: draft.height * h)
                        .offset(x: draft.minX * w, y: draft.minY * h)
                        .allowsHitTesting(false)
                }

                // 裁剪遮罩与边框（裁剪模式下或已有裁剪时显示）
                if mode == .crop || editState.hasCropChanges {
                    Color.black.opacity(editState.hasCropChanges ? 0.50 : 0.0)
                        .frame(width: w, height: cropY)
                        .allowsHitTesting(false)
                    Color.black.opacity(editState.hasCropChanges ? 0.50 : 0.0)
                        .frame(width: w, height: max(0, h - cropY - cropH))
                        .offset(y: cropY + cropH)
                        .allowsHitTesting(false)
                    Color.black.opacity(editState.hasCropChanges ? 0.50 : 0.0)
                        .frame(width: cropX, height: cropH)
                        .offset(y: cropY)
                        .allowsHitTesting(false)
                    Color.black.opacity(editState.hasCropChanges ? 0.50 : 0.0)
                        .frame(width: max(0, w - cropX - cropW), height: cropH)
                        .offset(x: cropX + cropW, y: cropY)
                        .allowsHitTesting(false)

                    Rectangle()
                        .stroke(mode == .crop ? Color.accentColor : Color.white, lineWidth: mode == .crop ? 2.5 : 1.5)
                        .frame(width: cropW, height: cropH)
                        .offset(x: cropX, y: cropY)
                        .allowsHitTesting(false)
                }

                // 裁剪模式：仅四个蓝白裁剪块（手柄）响应拖拽裁剪，其他任何区域均不拦截手势，可正常滑动浏览
                if mode == .crop {
                    let hHandleWidth = max(96, cropW * 0.7)
                    let vHandleHeight = min(84, cropH * 0.55)

                    CropPanGestureOverlay(
                        onBegan: {
                            dragStartRatios = (editState.topRatio, editState.bottomRatio, editState.leftRatio, editState.rightRatio)
                        },
                        onChanged: { translation in
                            guard let start = dragStartRatios else { return }
                            let next = start.top + translation.height / h
                            editState.topRatio = min(max(0, next), max(0, 0.9 - editState.bottomRatio))
                        },
                        onEnded: { dragStartRatios = nil }
                    )
                    .frame(width: hHandleWidth, height: 32)
                    .overlay { cropHandleHorizontal(width: min(84, cropW * 0.55)).allowsHitTesting(false) }
                    .offset(x: cropX + (cropW - hHandleWidth) / 2, y: max(-6, cropY - 12))

                    CropPanGestureOverlay(
                        onBegan: {
                            dragStartRatios = (editState.topRatio, editState.bottomRatio, editState.leftRatio, editState.rightRatio)
                        },
                        onChanged: { translation in
                            guard let start = dragStartRatios else { return }
                            let next = start.bottom - translation.height / h
                            editState.bottomRatio = min(max(0, next), max(0, 0.9 - editState.topRatio))
                        },
                        onEnded: { dragStartRatios = nil }
                    )
                    .frame(width: hHandleWidth, height: 32)
                    .overlay { cropHandleHorizontal(width: min(84, cropW * 0.55)).allowsHitTesting(false) }
                    .offset(x: cropX + (cropW - hHandleWidth) / 2, y: min(h - 26, cropY + cropH - 20))

                    CropPanGestureOverlay(
                        onBegan: {
                            dragStartRatios = (editState.topRatio, editState.bottomRatio, editState.leftRatio, editState.rightRatio)
                        },
                        onChanged: { translation in
                            guard let start = dragStartRatios else { return }
                            let next = start.left + translation.width / w
                            editState.leftRatio = min(max(0, next), max(0, 0.9 - editState.rightRatio))
                        },
                        onEnded: { dragStartRatios = nil }
                    )
                    .frame(width: 30, height: vHandleHeight)
                    .overlay { cropHandleVertical(height: min(64, cropH * 0.45)).allowsHitTesting(false) }
                    .offset(x: max(-6, cropX - 10), y: cropY + (cropH - vHandleHeight) / 2)

                    CropPanGestureOverlay(
                        onBegan: {
                            dragStartRatios = (editState.topRatio, editState.bottomRatio, editState.leftRatio, editState.rightRatio)
                        },
                        onChanged: { translation in
                            guard let start = dragStartRatios else { return }
                            let next = start.right - translation.width / w
                            editState.rightRatio = min(max(0, next), max(0, 0.9 - editState.leftRatio))
                        },
                        onEnded: { dragStartRatios = nil }
                    )
                    .frame(width: 30, height: vHandleHeight)
                    .overlay { cropHandleVertical(height: min(64, cropH * 0.45)).allowsHitTesting(false) }
                    .offset(x: min(w - 24, cropX + cropW - 20), y: cropY + (cropH - vHandleHeight) / 2)
                }
            }
            .frame(width: w, height: h, alignment: .topLeading)
            .coordinateSpace(name: "redactCanvas")
        }
    }

    private func cropHandleHorizontal(width: CGFloat) -> some View {
        Capsule()
            .fill(Color.accentColor)
            .frame(width: width, height: 6)
            .overlay(Capsule().stroke(Color.white, lineWidth: 1.5))
            .shadow(color: .black.opacity(0.28), radius: 3, y: 1)
    }

    private func cropHandleVertical(height: CGFloat) -> some View {
        Capsule()
            .fill(Color.accentColor)
            .frame(width: 6, height: height)
            .overlay(Capsule().stroke(Color.white, lineWidth: 1.5))
            .shadow(color: .black.opacity(0.28), radius: 3, x: 1)
    }
}

/// 仅拦截四个裁剪手柄区域的单指拖拽手势，并让外层 `UIScrollView`
/// 的滚动手势在该区域内让位；裁剪框内及其他区域均不受影响，可正常滑动浏览长图。
private struct CropPanGestureOverlay: UIViewRepresentable {
    var onBegan: () -> Void
    var onChanged: (CGSize) -> Void
    var onEnded: () -> Void

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onBegan: () -> Void
        var onChanged: (CGSize) -> Void
        var onEnded: () -> Void

        init(
            onBegan: @escaping () -> Void,
            onChanged: @escaping (CGSize) -> Void,
            onEnded: @escaping () -> Void
        ) {
            self.onBegan = onBegan
            self.onChanged = onChanged
            self.onEnded = onEnded
        }

        @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
            let coordView = gesture.view?.window ?? gesture.view?.superview
            switch gesture.state {
            case .began:
                onBegan()
                let t = gesture.translation(in: coordView)
                onChanged(CGSize(width: t.x, height: t.y))
            case .changed:
                let t = gesture.translation(in: coordView)
                onChanged(CGSize(width: t.x, height: t.y))
            case .ended, .cancelled, .failed:
                onEnded()
            default:
                break
            }
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }
    }

    final class CropPanUIView: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            if let scrollView = enclosingScrollView(),
               let myPan = gestureRecognizers?.first(where: { $0 is UIPanGestureRecognizer }) {
                scrollView.panGestureRecognizer.require(toFail: myPan)
            }
        }

        private func enclosingScrollView() -> UIScrollView? {
            var current = superview
            while let view = current {
                if let scroll = view as? UIScrollView {
                    return scroll
                }
                current = view.superview
            }
            return nil
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onBegan: onBegan, onChanged: onChanged, onEnded: onEnded)
    }

    func makeUIView(context: Context) -> CropPanUIView {
        let view = CropPanUIView()
        view.backgroundColor = .clear
        let pan = UIPanGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handlePan(_:))
        )
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)
        return view
    }

    func updateUIView(_ uiView: CropPanUIView, context: Context) {
        context.coordinator.onBegan = onBegan
        context.coordinator.onChanged = onChanged
        context.coordinator.onEnded = onEnded
    }
}

/// 统一后台渲染器：一次性将画布上的打码与四边裁剪应用到原图（保持目标输出格式）
enum UnifiedCanvasRenderer {
    static func apply(
        sourceData: Data,
        editState: UnifiedCanvasEditState,
        outputFormat: OutputFormat,
        quality: Double = 0.95
    ) -> (data: Data, width: Int, height: Int)? {
        // 与 TiledLongImageView 保持完全一致的 CGImageSource 解码路径，确保像素坐标系 1:1 对齐
        guard let source = CGImageSourceCreateWithData(sourceData as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let cg = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }

        var working = cg
        let origW = cg.width
        let origH = cg.height

        if !editState.mosaicMasks.isEmpty {
            let colorSpace = cg.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil }
                ?? CGColorSpace(name: CGColorSpace.sRGB)
                ?? CGColorSpaceCreateDeviceRGB()

            guard let ctx = CGContext(
                data: nil,
                width: origW,
                height: origH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                return nil
            }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: origW, height: origH))

            // 马赛克块边长（像素），随图片宽度自适应
            let blockPx = max(16, min(48, origW / 26))

            for norm in editState.mosaicMasks {
                let pxX = Int((norm.minX * Double(origW)).rounded())
                let pxY = Int((norm.minY * Double(origH)).rounded())
                let pxW = max(1, Int((norm.width * Double(origW)).rounded()))
                let pxH = max(1, Int((norm.height * Double(origH)).rounded()))
                let clampedX = max(0, min(origW - 1, pxX))
                let clampedY = max(0, min(origH - 1, pxY))
                let clampedW = max(1, min(origW - clampedX, pxW))
                let clampedH = max(1, min(origH - clampedY, pxH))

                // CoreGraphics 原点在左下角，转换为 bottom-left 绘制矩形
                let drawRect = CGRect(
                    x: clampedX,
                    y: origH - clampedY - clampedH,
                    width: clampedW,
                    height: clampedH
                )

                if editState.redactStyle == .mosaic,
                   let subCG = cg.cropping(to: CGRect(x: clampedX, y: clampedY, width: clampedW, height: clampedH)),
                   let pixelatedSub = pixelateBlock(subCG, blockSizePx: blockPx, colorSpace: colorSpace) {
                    ctx.saveGState()
                    ctx.interpolationQuality = .none
                    ctx.draw(pixelatedSub, in: drawRect)
                    ctx.restoreGState()
                } else {
                    // 纯黑 100% 不透明实心覆盖，彻底丢弃底层像素，不可逆防 AI 还原
                    ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
                    ctx.fill(drawRect)
                }
            }
            if let masked = ctx.makeImage() {
                working = masked
            }
        }

        if editState.hasCropChanges {
            let cropX = Int((Double(working.width) * editState.leftRatio).rounded())
            let cropY = Int((Double(working.height) * editState.topRatio).rounded())
            let cropRight = Int((Double(working.width) * editState.rightRatio).rounded())
            let cropBottom = Int((Double(working.height) * editState.bottomRatio).rounded())
            let keptW = max(1, working.width - cropX - cropRight)
            let keptH = max(1, working.height - cropY - cropBottom)
            if let cropped = working.cropping(to: CGRect(x: cropX, y: cropY, width: keptW, height: keptH)) {
                working = cropped
            }
        }

        guard let encoded = try? ImageStitcher.encode(working, format: outputFormat, quality: quality) else {
            return nil
        }
        return (encoded, working.width, working.height)
    }

    /// 确定性纯 CoreGraphics 块状像素化：将局部区域缩小至马赛克网格尺寸，
    /// 再由上层以 `.none` 插值绘制回原矩形，零 GPU/CIContext 限制，严格贴合框选区域。
    private static func pixelateBlock(
        _ subImage: CGImage,
        blockSizePx: Int,
        colorSpace: CGColorSpace
    ) -> CGImage? {
        let block = max(4, blockSizePx)
        let smallW = max(1, Int((Double(subImage.width) / Double(block)).rounded(.up)))
        let smallH = max(1, Int((Double(subImage.height) / Double(block)).rounded(.up)))
        guard let smallCtx = CGContext(
            data: nil,
            width: smallW,
            height: smallH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        smallCtx.interpolationQuality = .medium
        smallCtx.draw(subImage, in: CGRect(x: 0, y: 0, width: smallW, height: smallH))
        return smallCtx.makeImage()
    }
}
