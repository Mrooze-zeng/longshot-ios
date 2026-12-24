import SwiftUI
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

/// 统一内联编辑状态（直接作用于预览画布，无需弹出独立裁剪/打码页面）
struct UnifiedCanvasEditState: Equatable {
    var topRatio: Double = 0
    var bottomRatio: Double = 0
    var leftRatio: Double = 0
    var rightRatio: Double = 0
    /// 归一化（0...1）马赛克打码区域列表
    var mosaicMasks: [CGRect] = []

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
/// - 单指正常滑动：保持 ScrollView 滚动长图
/// - 拖动四边手柄：直接自由裁剪上下左右边距
/// - 长按（0.28s）后拖动：直接在图像上框选隐私马赛克区域
struct UnifiedEditCanvasOverlay: View {
    @Binding var editState: UnifiedCanvasEditState
    @State private var draftStart: CGPoint?
    @State private var draftCurrent: CGPoint?
    @State private var isRedacting = false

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
                // 长按后拖动直接框选打码（不干扰正常单指滚动）
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(
                        LongPressGesture(minimumDuration: 0.28)
                            .sequenced(before: DragGesture(minimumDistance: 0))
                            .onChanged { value in
                                switch value {
                                case .first(true):
                                    break
                                case .second(true, let drag):
                                    guard let drag else { return }
                                    if !isRedacting {
                                        isRedacting = true
                                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                        let sx = min(1, max(0, drag.startLocation.x / w))
                                        let sy = min(1, max(0, drag.startLocation.y / h))
                                        draftStart = CGPoint(x: sx, y: sy)
                                    }
                                    let cx = min(1, max(0, drag.location.x / w))
                                    let cy = min(1, max(0, drag.location.y / h))
                                    draftCurrent = CGPoint(x: cx, y: cy)
                                default:
                                    break
                                }
                            }
                            .onEnded { _ in
                                if let rect = activeDraftRect, rect.width > 0.02, rect.height > 0.008 {
                                    editState.mosaicMasks.append(rect)
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                }
                                isRedacting = false
                                draftStart = nil
                                draftCurrent = nil
                            }
                    )

                // 已框选的隐私打码预览块
                ForEach(Array(editState.mosaicMasks.enumerated()), id: \.offset) { _, mask in
                    Rectangle()
                        .fill(Color.black.opacity(0.66))
                        .overlay(
                            Rectangle()
                                .stroke(Color.white.opacity(0.85), lineWidth: 1)
                        )
                        .frame(width: mask.width * w, height: mask.height * h)
                        .offset(x: mask.minX * w, y: mask.minY * h)
                        .allowsHitTesting(false)
                }

                // 正在拖拽的马赛克选区
                if let draft = activeDraftRect {
                    Rectangle()
                        .fill(Color.accentColor.opacity(0.28))
                        .overlay(
                            Rectangle()
                                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                        )
                        .frame(width: draft.width * w, height: draft.height * h)
                        .offset(x: draft.minX * w, y: draft.minY * h)
                        .allowsHitTesting(false)
                }

                // 裁剪遮罩与边框（仅在拖动产生裁剪时显示暗色遮罩与白框）
                if editState.hasCropChanges {
                    Color.black.opacity(0.48)
                        .frame(width: w, height: cropY)
                        .allowsHitTesting(false)
                    Color.black.opacity(0.48)
                        .frame(width: w, height: max(0, h - cropY - cropH))
                        .offset(y: cropY + cropH)
                        .allowsHitTesting(false)
                    Color.black.opacity(0.48)
                        .frame(width: cropX, height: cropH)
                        .offset(y: cropY)
                        .allowsHitTesting(false)
                    Color.black.opacity(0.48)
                        .frame(width: max(0, w - cropX - cropW), height: cropH)
                        .offset(x: cropX + cropW, y: cropY)
                        .allowsHitTesting(false)

                    Rectangle()
                        .stroke(Color.white, lineWidth: 2)
                        .frame(width: cropW, height: cropH)
                        .offset(x: cropX, y: cropY)
                        .allowsHitTesting(false)
                }

                // 四边常驻轻量裁剪手柄（无需先点裁剪按钮，拖动任意边缘即可开始裁剪）
                // 顶部手柄
                Capsule()
                    .fill(editState.hasCropChanges ? Color.accentColor : Color.white.opacity(0.92))
                    .frame(width: min(64, cropW * 0.45), height: 5)
                    .overlay(Capsule().stroke(Color.black.opacity(0.18), lineWidth: 0.7))
                    .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
                    .frame(width: max(72, cropW * 0.6), height: 26)
                    .contentShape(Rectangle())
                    .offset(x: cropX + (cropW - max(72, cropW * 0.6)) / 2, y: max(-4, cropY - 10))
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { value in
                                let next = min(max(0, value.location.y / h), max(0, 0.9 - editState.bottomRatio))
                                editState.topRatio = next
                            }
                    )

                // 底部手柄
                Capsule()
                    .fill(editState.hasCropChanges ? Color.accentColor : Color.white.opacity(0.92))
                    .frame(width: min(64, cropW * 0.45), height: 5)
                    .overlay(Capsule().stroke(Color.black.opacity(0.18), lineWidth: 0.7))
                    .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
                    .frame(width: max(72, cropW * 0.6), height: 26)
                    .contentShape(Rectangle())
                    .offset(x: cropX + (cropW - max(72, cropW * 0.6)) / 2, y: min(h - 22, cropY + cropH - 16))
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { value in
                                let fromBottom = 1.0 - value.location.y / h
                                editState.bottomRatio = min(max(0, fromBottom), max(0, 0.9 - editState.topRatio))
                            }
                    )

                // 左侧手柄
                Capsule()
                    .fill(editState.hasCropChanges ? Color.accentColor : Color.white.opacity(0.85))
                    .frame(width: 5, height: min(52, cropH * 0.35))
                    .overlay(Capsule().stroke(Color.black.opacity(0.18), lineWidth: 0.7))
                    .shadow(color: .black.opacity(0.22), radius: 2, x: 1)
                    .frame(width: 24, height: min(68, cropH * 0.5))
                    .contentShape(Rectangle())
                    .offset(x: max(-4, cropX - 8), y: cropY + (cropH - min(68, cropH * 0.5)) / 2)
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { value in
                                let next = min(max(0, value.location.x / w), max(0, 0.9 - editState.rightRatio))
                                editState.leftRatio = next
                            }
                    )

                // 右侧手柄
                Capsule()
                    .fill(editState.hasCropChanges ? Color.accentColor : Color.white.opacity(0.85))
                    .frame(width: 5, height: min(52, cropH * 0.35))
                    .overlay(Capsule().stroke(Color.black.opacity(0.18), lineWidth: 0.7))
                    .shadow(color: .black.opacity(0.22), radius: 2, x: -1)
                    .frame(width: 24, height: min(68, cropH * 0.5))
                    .contentShape(Rectangle())
                    .offset(x: min(w - 20, cropX + cropW - 16), y: cropY + (cropH - min(68, cropH * 0.5)) / 2)
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { value in
                                let fromRight = 1.0 - value.location.x / w
                                editState.rightRatio = min(max(0, fromRight), max(0, 0.9 - editState.leftRatio))
                            }
                    )
            }
        }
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

        // 1. 先应用隐私马赛克遮挡（基于原图归一化坐标）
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

            let ciContext = CIContext(options: [.cacheIntermediates: false])
            let ciSource = CIImage(cgImage: cg)
            let filter = CIFilter.pixellate()
            filter.inputImage = ciSource
            filter.scale = max(16, Float(origW) / 40.0)
            let pixelatedCG = filter.outputImage.flatMap { ciContext.createCGImage($0, from: ciSource.extent) }

            for norm in editState.mosaicMasks {
                let pxX = norm.minX * Double(origW)
                let pxY = norm.minY * Double(origH)
                let pxW = norm.width * Double(origW)
                let pxH = norm.height * Double(origH)
                let drawRect = CGRect(x: pxX, y: Double(origH) - pxY - pxH, width: pxW, height: pxH)
                if let pixelatedCG {
                    ctx.saveGState()
                    ctx.clip(to: drawRect)
                    ctx.draw(pixelatedCG, in: CGRect(x: 0, y: 0, width: origW, height: origH))
                    ctx.restoreGState()
                } else {
                    ctx.setFillColor(CGColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1))
                    ctx.fill(drawRect)
                }
            }
            if let masked = ctx.makeImage() {
                working = masked
            }
        }

        // 2. 再应用自由四边裁剪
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
