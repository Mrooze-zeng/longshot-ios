import SwiftUI
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

/// 头尾裁剪面板：支持调整顶部与底部裁切百分比并实时预览裁切线
struct ImageCropSheetView: View {
    let sourceData: Data
    let onApply: (Data, Int, Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var previewImage: UIImage?
    @State private var topPercent: Double = 0
    @State private var bottomPercent: Double = 0
    @State private var isApplying = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                GeometryReader { geo in
                    ScrollView(.vertical) {
                        if let previewImage {
                            Image(uiImage: previewImage)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: geo.size.width - 24)
                                .overlay(alignment: .top) {
                                    GeometryReader { imgGeo in
                                        let topH = imgGeo.size.height * (topPercent / 100.0)
                                        let botH = imgGeo.size.height * (bottomPercent / 100.0)
                                        ZStack(alignment: .top) {
                                            if topH > 0 {
                                                Color.black.opacity(0.55)
                                                    .frame(height: topH)
                                                    .overlay(alignment: .bottom) {
                                                        Rectangle().fill(Color.accentColor).frame(height: 2)
                                                    }
                                            }
                                            if botH > 0 {
                                                VStack {
                                                    Spacer()
                                                    Color.black.opacity(0.55)
                                                        .frame(height: botH)
                                                        .overlay(alignment: .top) {
                                                            Rectangle().fill(Color.accentColor).frame(height: 2)
                                                        }
                                                }
                                            }
                                        }
                                    }
                                    .allowsHitTesting(false)
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .padding(12)
                        } else {
                            ProgressView()
                                .frame(maxWidth: .infinity, minHeight: 240)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.systemGroupedBackground))
                }

                VStack(spacing: 12) {
                    VStack(spacing: 4) {
                        HStack {
                            Text("顶部裁剪")
                            Spacer()
                            Text("\(Int(topPercent))%").monospacedDigit().foregroundStyle(.secondary)
                        }
                        .font(.caption)
                        Slider(value: $topPercent, in: 0...40, step: 1)
                    }

                    VStack(spacing: 4) {
                        HStack {
                            Text("底部裁剪")
                            Spacer()
                            Text("\(Int(bottomPercent))%").monospacedDigit().foregroundStyle(.secondary)
                        }
                        .font(.caption)
                        Slider(value: $bottomPercent, in: 0...40, step: 1)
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
                    .disabled(isApplying || (topPercent == 0 && bottomPercent == 0))
                }
                .padding(16)
                .background(.bar)
            }
            .navigationTitle("头尾裁剪")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("重置") {
                        topPercent = 0
                        bottomPercent = 0
                    }
                    .disabled(topPercent == 0 && bottomPercent == 0)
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

    private func applyCrop() {
        isApplying = true
        let data = sourceData
        let topR = topPercent / 100.0
        let botR = bottomPercent / 100.0
        Task.detached(priority: .userInitiated) {
            guard let uiImage = UIImage(data: data),
                  let cg = uiImage.cgImage else {
                await MainActor.run { isApplying = false }
                return
            }
            let cropTop = Int((Double(cg.height) * topR).rounded())
            let cropBot = Int((Double(cg.height) * botR).rounded())
            let keptH = max(1, cg.height - cropTop - cropBot)
            let rect = CGRect(x: 0, y: cropTop, width: cg.width, height: keptH)
            guard let cropped = cg.cropping(to: rect),
                  let encoded = try? ImageStitcher.encode(cropped, format: .png, quality: 1.0) else {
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
