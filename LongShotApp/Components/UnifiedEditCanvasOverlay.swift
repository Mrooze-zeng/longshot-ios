import SwiftUI
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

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
/// - `crop` 模式：显示高对比度四边蓝白手柄，直接手指拖拽裁剪上下左右边缘
/// - `redact` 模式：禁用画布滚动冲突，单指直接拖动即可精准框选马赛克区域
struct UnifiedEditCanvasOverlay: View {
    @Binding var editState: UnifiedCanvasEditState
    let mode: CanvasEditMode

    @State private var draftStart: CGPoint?
    @State private var draftCurrent: CGPoint?
    @State private var moveStartRatios: (top: Double, bottom: Double, left: Double, right: Double)?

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
                // 打码模式：单指直接拖拽框选（无长按延迟，不与滚动冲突）
                if mode == .redact {
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 2)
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

                // 裁剪模式且已缩小选区时：支持在裁剪框内单指拖动整体移动裁剪框
                if mode == .crop && editState.hasCropChanges {
                    Color.clear
                        .contentShape(Rectangle())
                        .frame(width: cropW, height: cropH)
                        .overlay {
                            Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(10)
                                .background(Color.black.opacity(0.45), in: Circle())
                                .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 1))
                                .allowsHitTesting(false)
                        }
                        .offset(x: cropX, y: cropY)
                        .gesture(
                            DragGesture(minimumDistance: 2, coordinateSpace: .named("cropCanvas"))
                                .onChanged { value in
                                    if moveStartRatios == nil {
                                        moveStartRatios = (
                                            editState.topRatio,
                                            editState.bottomRatio,
                                            editState.leftRatio,
                                            editState.rightRatio
                                        )
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    }
                                    guard let start = moveStartRatios else { return }
                                    let dx = value.translation.width / w
                                    let dy = value.translation.height / h

                                    let widthRatio = max(0.05, 1.0 - start.left - start.right)
                                    let heightRatio = max(0.05, 1.0 - start.top - start.bottom)

                                    let newLeft = min(max(0, start.left + dx), max(0, 1.0 - widthRatio))
                                    let newTop = min(max(0, start.top + dy), max(0, 1.0 - heightRatio))

                                    editState.leftRatio = newLeft
                                    editState.rightRatio = max(0, 1.0 - newLeft - widthRatio)
                                    editState.topRatio = newTop
                                    editState.bottomRatio = max(0, 1.0 - newTop - heightRatio)
                                }
                                .onEnded { _ in
                                    moveStartRatios = nil
                                }
                        )
                }

                // 裁剪模式：高对比度蓝白四边拖拽手柄
                if mode == .crop {
                    cropHandleHorizontal(width: min(84, cropW * 0.55))
                        .frame(width: max(96, cropW * 0.7), height: 32)
                        .contentShape(Rectangle())
                        .offset(x: cropX + (cropW - max(96, cropW * 0.7)) / 2, y: max(-6, cropY - 12))
                        .gesture(
                            DragGesture(minimumDistance: 1)
                                .onChanged { value in
                                    let next = min(max(0, value.location.y / h), max(0, 0.9 - editState.bottomRatio))
                                    editState.topRatio = next
                                }
                        )

                    cropHandleHorizontal(width: min(84, cropW * 0.55))
                        .frame(width: max(96, cropW * 0.7), height: 32)
                        .contentShape(Rectangle())
                        .offset(x: cropX + (cropW - max(96, cropW * 0.7)) / 2, y: min(h - 26, cropY + cropH - 20))
                        .gesture(
                            DragGesture(minimumDistance: 1)
                                .onChanged { value in
                                    let fromBottom = 1.0 - value.location.y / h
                                    editState.bottomRatio = min(max(0, fromBottom), max(0, 0.9 - editState.topRatio))
                                }
                        )

                    cropHandleVertical(height: min(64, cropH * 0.45))
                        .frame(width: 30, height: min(84, cropH * 0.55))
                        .contentShape(Rectangle())
                        .offset(x: max(-6, cropX - 10), y: cropY + (cropH - min(84, cropH * 0.55)) / 2)
                        .gesture(
                            DragGesture(minimumDistance: 1)
                                .onChanged { value in
                                    let next = min(max(0, value.location.x / w), max(0, 0.9 - editState.rightRatio))
                                    editState.leftRatio = next
                                }
                        )

                    cropHandleVertical(height: min(64, cropH * 0.45))
                        .frame(width: 30, height: min(84, cropH * 0.55))
                        .contentShape(Rectangle())
                        .offset(x: min(w - 24, cropX + cropW - 20), y: cropY + (cropH - min(84, cropH * 0.55)) / 2)
                        .gesture(
                            DragGesture(minimumDistance: 1)
                                .onChanged { value in
                                    let fromRight = 1.0 - value.location.x / w
                                    editState.rightRatio = min(max(0, fromRight), max(0, 0.9 - editState.leftRatio))
                                }
                        )
                }
            }
            .coordinateSpace(name: "cropCanvas")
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

/// 统一后台渲染器：一次性将画布上的打码与四边裁剪应用到原图（保持目标输出格式）
enum UnifiedCanvasRenderer {
    static func apply(
        sourceData: Data,
        editState: UnifiedCanvasEditState,
        outputFormat: OutputFormat,
        quality: Double = 0.95
    ) -> (data: Data, width: Int, height: Int)? {
        guard let uiImage = UIImage(data: sourceData),
              let cg = uiImage.cgImage else {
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

            var pixelatedCG: CGImage?
            if editState.redactStyle == .mosaic {
                let ciContext = CIContext(options: [.cacheIntermediates: false])
                let ciSource = CIImage(cgImage: cg)
                let filter = CIFilter.pixellate()
                filter.inputImage = ciSource
                filter.scale = max(24, Float(origW) / 28.0)
                pixelatedCG = filter.outputImage.flatMap { ciContext.createCGImage($0, from: ciSource.extent) }
            }

            for norm in editState.mosaicMasks {
                let pxX = norm.minX * Double(origW)
                let pxY = norm.minY * Double(origH)
                let pxW = norm.width * Double(origW)
                let pxH = norm.height * Double(origH)
                let drawRect = CGRect(x: pxX, y: Double(origH) - pxY - pxH, width: pxW, height: pxH)
                if editState.redactStyle == .mosaic, let pixelatedCG {
                    ctx.saveGState()
                    ctx.clip(to: drawRect)
                    ctx.draw(pixelatedCG, in: CGRect(x: 0, y: 0, width: origW, height: origH))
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
}
