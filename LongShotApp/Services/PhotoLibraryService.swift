import Foundation
import Photos
import UIKit

enum PhotoLibraryError: LocalizedError {
    case permissionDenied
    case saveFailed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            String(localized: "请在系统设置中允许访问相册权限。")
        case .saveFailed(let reason):
            String(localized: "保存到相册失败：\(reason)")
        }
    }
}

enum PhotoLibraryService {
    static func requestAddOnlyAuthorization() async -> Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        switch status {
        case .authorized, .limited:
            return true
        case .notDetermined:
            let next = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            return next == .authorized || next == .limited
        default:
            return false
        }
    }

    static func saveImageDataToPhotos(_ data: Data, fileExtension: String) async throws {
        guard await requestAddOnlyAuthorization() else {
            throw PhotoLibraryError.permissionDenied
        }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("longshot_export_\(UUID().uuidString).\(fileExtension)")
        try data.write(to: tempURL, options: .atomic)
        defer {
            try? FileManager.default.removeItem(at: tempURL)
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: tempURL)
            } completionHandler: { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: PhotoLibraryError.saveFailed(error?.localizedDescription ?? "未知错误"))
                }
            }
        }
    }
}

extension UIImage {
    /// 将带 EXIF 旋转方向的 UIImage 归一化为正立的 CGImage（保留原像素分辨率与广色域）
    func normalizedCGImage() -> CGImage? {
        if imageOrientation == .up, let cg = cgImage {
            return cg
        }
        let pixelW = Int((size.width * scale).rounded())
        let pixelH = Int((size.height * scale).rounded())
        guard pixelW > 0, pixelH > 0 else { return cgImage }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: pixelW, height: pixelH), format: format)
        let rendered = renderer.image { _ in
            self.draw(in: CGRect(x: 0, y: 0, width: pixelW, height: pixelH))
        }
        return rendered.cgImage ?? cgImage
    }
}
