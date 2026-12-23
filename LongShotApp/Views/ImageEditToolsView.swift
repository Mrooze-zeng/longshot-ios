import SwiftUI
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

/// 自由裁剪面板：支持上下左右四边直接手指拖拽裁切框，并实时显示输出像素尺寸
struct ImageCropSheetView: View {
    let sourceData: Data
    var outputFormat: OutputFormat = .png
    let onApply: (Data, Int, Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var previewImage: UIImage?
    @State private var originalWidth = 0
    @State private var originalHeight = 0

    // 归一化裁剪边距（0.0...0.45）
    @State private var topRatio: Double = 0
    @State private var bottomRatio: Double = 0
    @State private var leftRatio: Double = 0
    @State private var rightRatio: Double = 0
    @State private var isApplying = false

    private var hasChanges: Bool {
        topRatio > 0.001 || bottomRatio > 0.001 || leftRatio > 0.001 || rightRatio > 0.001
    }

    private var resultWidth: Int {
        max(1, Int((Double(originalWidth) * max(0.05, 1.0 - leftRatio - rightRatio)).rounded()))
    }

    private var resultHeight: Int {
        max(1, Int((Double(originalHeight) * max(0.05, 1.0 - topRatio - bottomRatio)).rounded()))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                GeometryReader { geo in
                    ScrollView(.vertical) {
                        if let previewImage {
                            Image(uiImage: previewImage)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: max(120, geo.size.width - 36))
                                .overlay {
                                    GeometryReader { imgGeo in
                                        let w = imgGeo.size.width
                                        let h = imgGeo.size.height
                                        let cropX = w * leftRatio
                                        let cropY = h * topRatio
                                        let cropW = max(24, w * (1.0 - leftRatio - rightRatio))
                                        let cropH = max(24, h * (1.0 - topRatio - bottomRatio))

                                        ZStack(alignment: .topLeading) {
                                            // 四个暗色遮罩区域
                                            Color.black.opacity(0.52)
                                                .frame(width: w, height: cropY)
                                                .allowsHitTesting(false)
                                            Color.black.opacity(0.52)
                                                .frame(width: w, height: max(0, h - cropY - cropH))
                                                .offset(y: cropY + cropH)
                                                .allowsHitTesting(false)
                                            Color.black.opacity(0.52)
                                                .frame(width: cropX, height: cropH)
                                                .offset(y: cropY)
                                                .allowsHitTesting(false)
                                            Color.black.opacity(0.52)
                                                .frame(width: max(0, w - cropX - cropW), height: cropH)
                                                .offset(x: cropX + cropW, y: cropY)
                                                .allowsHitTesting(false)

                                            // 裁剪边框
                                            Rectangle()
                                                .stroke(Color.white, lineWidth: 2)
                                                .frame(width: cropW, height: cropH)
                                                .offset(x: cropX, y: cropY)
                                                .allowsHitTesting(false)

                                            // 顶部拖拽手柄
                                            Capsule()
                                                .fill(Color.accentColor)
                                                .frame(width: min(72, cropW * 0.5), height: 6)
                                                .overlay(Capsule().stroke(Color.white, lineWidth: 1.5))
                                                .frame(width: cropW, height: 32)
                                                .contentShape(Rectangle())
                                                .offset(x: cropX, y: cropY - 16)
                                                .gesture(
                                                    DragGesture(minimumDistance: 1)
                                                        .onChanged { value in
                                                            let next = min(max(0, value.location.y / max(1, h)), max(0, 0.9 - bottomRatio))
                                                            topRatio = next
                                                        }
                                                )

                                            // 底部拖拽手柄
                                            Capsule()
                                                .fill(Color.accentColor)
                                                .frame(width: min(72, cropW * 0.5), height: 6)
                                                .overlay(Capsule().stroke(Color.white, lineWidth: 1.5))
                                                .frame(width: cropW, height: 32)
                                                .contentShape(Rectangle())
                                                .offset(x: cropX, y: cropY + cropH - 16)
                                                .gesture(
                                                    DragGesture(minimumDistance: 1)
                                                        .onChanged { value in
                                                            let fromBottom = 1.0 - value.location.y / max(1, h)
                                                            bottomRatio = min(max(0, fromBottom), max(0, 0.9 - topRatio))
                                                        }
                                                )

                                            // 左侧拖拽手柄
                                            Capsule()
                                                .fill(Color.accentColor)
                                                .frame(width: 6, height: min(56, cropH * 0.45))
                                                .overlay(Capsule().stroke(Color.white, lineWidth: 1.5))
                                                .frame(width: 30, height: min(72, cropH))
                                                .contentShape(Rectangle())
                                                .offset(x: cropX - 15, y: cropY + (cropH - min(72, cropH)) / 2)
                                                .gesture(
                                                    DragGesture(minimumDistance: 1)
                                                        .onChanged { value in
                                                            let next = min(max(0, value.location.x / max(1, w)), max(0, 0.9 - rightRatio))
                                                            leftRatio = next
                                                        }
                                                )

                                            // 右侧拖拽手柄
                                            Capsule()
                                                .fill(Color.accentColor)
                                                .frame(width: 6, height: min(56, cropH * 0.45))
                                                .overlay(Capsule().stroke(Color.white, lineWidth: 1.5))
                                                .frame(width: 30, height: min(72, cropH))
                                                .contentShape(Rectangle())
                                                .offset(x: cropX + cropW - 15, y: cropY + (cropH - min(72, cropH)) / 2)
                                                .gesture(
                                                    DragGesture(minimumDistance: 1)
                                                        .onChanged { value in
                                                            let fromRight = 1.0 - value.location.x / max(1, w)
                                                            rightRatio = min(max(0, fromRight), max(0, 0.9 - leftRatio))
                                                        }
                                                )
                                        }
                                    }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .padding(.horizontal, 18)
                                .padding(.vertical, 16)
                        } else {
                            ProgressView()
                                .frame(maxWidth: .infinity, minHeight: 240)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.systemGroupedBackground))
                }

                VStack(spacing: 10) {
                    if originalWidth > 0 && originalHeight > 0 {
                        HStack {
                            Text("拖动蓝色手柄调整裁剪范围")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(resultWidth) × \(resultHeight) px")
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.primary)
                        }
                    }

                    VStack(spacing: 4) {
                        HStack {
                            Text("顶部裁剪")
                            Spacer()
                            Text("\(Int((topRatio * 100).rounded()))%").monospacedDigit().foregroundStyle(.secondary)
                        }
                        .font(.caption2)
                        Slider(value: $topRatio, in: 0...max(0.01, 0.85 - bottomRatio), step: 0.01)
                    }

                    VStack(spacing: 4) {
                        HStack {
                            Text("底部裁剪")
                            Spacer()
                            Text("\(Int((bottomRatio * 100).rounded()))%").monospacedDigit().foregroundStyle(.secondary)
                        }
                        .font(.caption2)
                        Slider(value: $bottomRatio, in: 0...max(0.01, 0.85 - topRatio), step: 0.01)
                    }

                    Button {
                        applyCrop()
                    } label: {
                        if isApplying {
                            ProgressView().tint(.white).frame(maxWidth: .infinity)
                        } else {
                            Text("应用裁剪")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isApplying || !hasChanges)
                }
                .padding(16)
                .background(.bar)
            }
            .navigationTitle("自由裁剪")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("重置") {
                        topRatio = 0
                        bottomRatio = 0
                        leftRatio = 0
                        rightRatio = 0
                    }
                    .disabled(!hasChanges)
                }
            }
            .task {
                let data = sourceData
                let loaded = await Task.detached(priority: .userInitiated) { () -> (UIImage?, Int, Int) in
                    guard let img = UIImage(data: data), let cg = img.cgImage else {
                        return (nil, 0, 0)
                    }
                    return (img, cg.width, cg.height)
                }.value
                previewImage = loaded.0
                originalWidth = loaded.1
                originalHeight = loaded.2
            }
        }
    }

    private func applyCrop() {
        isApplying = true
        let data = sourceData
        let tR = topRatio
        let bR = bottomRatio
        let lR = leftRatio
        let rR = rightRatio
        let fmt = outputFormat
        Task.detached(priority: .userInitiated) {
            guard let uiImage = UIImage(data: data),
                  let cg = uiImage.cgImage else {
                await MainActor.run { isApplying = false }
                return
            }
            let cropX = Int((Double(cg.width) * lR).rounded())
            let cropY = Int((Double(cg.height) * tR).rounded())
            let cropRight = Int((Double(cg.width) * rR).rounded())
            let cropBottom = Int((Double(cg.height) * bR).rounded())
            let keptW = max(1, cg.width - cropX - cropRight)
            let keptH = max(1, cg.height - cropY - cropBottom)
            let rect = CGRect(x: cropX, y: cropY, width: keptW, height: keptH)
            guard let cropped = cg.cropping(to: rect),
                  let encoded = try? ImageStitcher.encode(cropped, format: fmt, quality: 0.95) else {
                await MainActor.run { isApplying = false }
                return
            }
            await MainActor.run {
                isApplying = false
                onApply(encoded, cropped.width, cropped.height)
                dismiss()
            }
        }
    }
}

/// 隐私打码面板：手指拖拽框选区域即可应用马赛克模糊遮挡
struct PrivacyRedactSheetView: View {
    let sourceData: Data
    let onApply: (Data) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var previewImage: UIImage?
    @State private var masks: [CGRect] = [] // normalized 0...1 rects
    @State private var dragStart: CGPoint?
    @State private var dragCurrent: CGPoint?
    @State private var isApplying = false

    private var activeDraftRect: CGRect? {
        guard let start = dragStart, let current = dragCurrent else { return nil }
        return CGRect(
            x: min(start.x, current.x),
            y: min(start.y, current.y),
            width: abs(current.x - start.x),
            height: abs(current.y - start.y)
        )
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView(.vertical) {
                    if let previewImage {
                        Image(uiImage: previewImage)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity)
                            .overlay {
                                GeometryReader { geo in
                                    ZStack(alignment: .topLeading) {
                                        Color.clear
                                            .contentShape(Rectangle())
                                            .gesture(
                                                DragGesture(minimumDistance: 4)
                                                    .onChanged { value in
                                                        let nx = min(1, max(0, value.location.x / max(1, geo.size.width)))
                                                        let ny = min(1, max(0, value.location.y / max(1, geo.size.height)))
                                                        if dragStart == nil {
                                                            let sx = min(1, max(0, value.startLocation.x / max(1, geo.size.width)))
                                                            let sy = min(1, max(0, value.startLocation.y / max(1, geo.size.height)))
                                                            dragStart = CGPoint(x: sx, y: sy)
                                                        }
                                                        dragCurrent = CGPoint(x: nx, y: ny)
                                                    }
                                                    .onEnded { _ in
                                                        if let rect = activeDraftRect, rect.width > 0.02, rect.height > 0.008 {
                                                            masks.append(rect)
                                                        }
                                                        dragStart = nil
                                                        dragCurrent = nil
                                                    }
                                            )

                                        ForEach(Array(masks.enumerated()), id: \.offset) { _, r in
                                            Rectangle()
                                                .fill(Color.black.opacity(0.68))
                                                .overlay(Rectangle().stroke(Color.white.opacity(0.8), lineWidth: 1))
                                                .frame(width: r.width * geo.size.width, height: r.height * geo.size.height)
                                                .offset(x: r.minX * geo.size.width, y: r.minY * geo.size.height)
                                                .allowsHitTesting(false)
                                        }

                                        if let draft = activeDraftRect {
                                            Rectangle()
                                                .fill(Color.accentColor.opacity(0.32))
                                                .overlay(Rectangle().stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [5, 3])))
                                                .frame(width: draft.width * geo.size.width, height: draft.height * geo.size.height)
                                                .offset(x: draft.minX * geo.size.width, y: draft.minY * geo.size.height)
                                                .allowsHitTesting(false)
                                        }
                                    }
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .padding(12)
                    } else {
                        ProgressView()
                            .frame(maxWidth: .infinity, minHeight: 240)
                    }
                }
                .background(Color(.systemGroupedBackground))

                VStack(spacing: 10) {
                    Text("在图片上拖动框选需要遮挡的敏感信息")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 12) {
                        Button("撤销") {
                            _ = masks.popLast()
                        }
                        .buttonStyle(.bordered)
                        .disabled(masks.isEmpty)

                        Button("清空") {
                            masks.removeAll()
                        }
                        .buttonStyle(.bordered)
                        .disabled(masks.isEmpty)

                        Button {
                            applyMasks()
                        } label: {
                            if isApplying {
                                ProgressView().tint(.white).frame(maxWidth: .infinity)
                            } else {
                                Text("应用打码")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(isApplying || masks.isEmpty)
                    }
                }
                .padding(16)
                .background(.bar)
            }
            .navigationTitle("隐私打码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
            }
            .task {
                let data = sourceData
                previewImage = await Task.detached(priority: .userInitiated) {
                    UIImage(data: data)
                }.value
            }
        }
    }

    private func applyMasks() {
        isApplying = true
        let data = sourceData
        let normalizedMasks = masks
        Task.detached(priority: .userInitiated) {
            guard let uiImage = UIImage(data: data),
                  let cg = uiImage.cgImage else {
                await MainActor.run { isApplying = false }
                return
            }
            let width = cg.width
            let height = cg.height
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                await MainActor.run { isApplying = false }
                return
            }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))

            let ciContext = CIContext(options: [.cacheIntermediates: false])
            let ciSource = CIImage(cgImage: cg)
            let filter = CIFilter.pixellate()
            filter.inputImage = ciSource
            filter.scale = max(16, Float(width) / 40.0)
            let pixelatedCG = filter.outputImage.flatMap { ciContext.createCGImage($0, from: ciSource.extent) }

            for norm in normalizedMasks {
                let pxX = norm.minX * Double(width)
                let pxY = norm.minY * Double(height)
                let pxW = norm.width * Double(width)
                let pxH = norm.height * Double(height)
                // CoreGraphics 原点在左下角
                let drawRect = CGRect(x: pxX, y: Double(height) - pxY - pxH, width: pxW, height: pxH)
                if let pixelatedCG {
                    ctx.saveGState()
                    ctx.clip(to: drawRect)
                    ctx.draw(pixelatedCG, in: CGRect(x: 0, y: 0, width: width, height: height))
                    ctx.restoreGState()
                } else {
                    ctx.setFillColor(CGColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1))
                    ctx.fill(drawRect)
                }
            }

            guard let resultCG = ctx.makeImage(),
                  let encoded = try? ImageStitcher.encode(resultCG, format: .png, quality: 1.0) else {
                await MainActor.run { isApplying = false }
                return
            }
            await MainActor.run {
                isApplying = false
                onApply(encoded)
                dismiss()
            }
        }
    }
}
