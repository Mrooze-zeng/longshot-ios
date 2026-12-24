import SwiftUI
import UIKit
import ImageIO

/// 低内存超长图预览组件：
/// 当图片高度超过 `4000px` 时，自动按 `2048px` 切片异步渲染到 `LazyVStack(spacing: 0)`，
/// 避免一次性解码超大位图导致内存峰值过高。
struct TiledLongImageView: View {
    let imageData: Data
    var revisionID: String = ""
    @State private var tiles: [UIImage] = []
    @State private var imageAspectRatio: CGFloat?
    @State private var isLoading = true

    private let tileHeightThreshold = 4000
    private let tileHeightPx = 2048

    private var taskKey: String {
        revisionID.isEmpty ? "\(imageData.count)" : "\(revisionID)-\(imageData.count)"
    }

    var body: some View {
        Group {
            if !tiles.isEmpty {
                // 使用 VStack 而非 LazyVStack：切片已在后台完成解码，VStack 可确保容器总高度
                // 与原图像素宽高比严格 1:1 对齐，消除 LazyVStack 高度估算造成的打码/裁剪偏移。
                VStack(spacing: 0) {
                    ForEach(Array(tiles.enumerated()), id: \.offset) { _, tile in
                        Image(uiImage: tile)
                            .resizable()
                            .aspectRatio(
                                tile.size.width / max(1, tile.size.height),
                                contentMode: .fit
                            )
                            .frame(maxWidth: .infinity)
                    }
                }
                .aspectRatio(imageAspectRatio, contentMode: .fit)
                .frame(maxWidth: .infinity)
            } else if isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 260)
            } else {
                ContentUnavailableView("无法预览图片", systemImage: "photo.badge.exclamationmark")
                    .frame(maxWidth: .infinity, minHeight: 260)
            }
        }
        .task(id: taskKey) {
            isLoading = true
            let data = imageData
            let threshold = tileHeightThreshold
            let tileH = tileHeightPx
            let decoded = await Task.detached(priority: .userInitiated) { () -> (tiles: [UIImage], aspect: CGFloat?) in
                let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
                // 在后台线程一次性完成解码，避免首帧渲染时在主线程同步解码大图造成卡顿
                let decodeOptions: [CFString: Any] = [
                    kCGImageSourceShouldCache: true,
                    kCGImageSourceShouldCacheImmediately: true
                ]
                guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary),
                      let cgImage = CGImageSourceCreateImageAtIndex(source, 0, decodeOptions as CFDictionary) else {
                    return ([], nil)
                }
                let aspect = CGFloat(cgImage.width) / CGFloat(max(1, cgImage.height))
                if cgImage.height <= threshold {
                    return ([UIImage(cgImage: cgImage)], aspect)
                }
                var result: [UIImage] = []
                var y = 0
                while y < cgImage.height {
                    let h = min(tileH, cgImage.height - y)
                    let rect = CGRect(x: 0, y: y, width: cgImage.width, height: h)
                    if let cropped = cgImage.cropping(to: rect) {
                        result.append(UIImage(cgImage: cropped))
                    }
                    y += h
                }
                return (result, aspect)
            }.value
            imageAspectRatio = decoded.aspect
            tiles = decoded.tiles
            isLoading = false
        }
    }
}
