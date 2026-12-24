import Foundation
import CoreGraphics

public enum CaptureStatus: String, Codable, Sendable {
    case idle
    case recording
    case pendingStitch
    case stitching
    case completed
    case failed
}

public struct CaptureSessionState: Codable, Sendable, Equatable {
    public static let maxFrameCount = 80

    public var sessionID: String
    public var status: CaptureStatus
    public var frameCount: Int
    public var droppedDuplicateCount: Int
    public var startedAt: Date
    public var updatedAt: Date
    public var errorMessage: String?

    public init(
        sessionID: String = UUID().uuidString,
        status: CaptureStatus = .idle,
        frameCount: Int = 0,
        droppedDuplicateCount: Int = 0,
        startedAt: Date = Date(),
        updatedAt: Date = Date(),
        errorMessage: String? = nil
    ) {
        self.sessionID = sessionID
        self.status = status
        self.frameCount = frameCount
        self.droppedDuplicateCount = droppedDuplicateCount
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.errorMessage = errorMessage
    }

    public static let idle = CaptureSessionState(sessionID: "idle", status: .idle)
}

public enum OutputFormat: String, Codable, CaseIterable, Identifiable, Sendable {
    case png
    case jpeg
    case heic

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .png: String(localized: "PNG (无损清晰)")
        case .jpeg: String(localized: "JPEG (兼容性好)")
        case .heic: String(localized: "HEIC (体积最小)")
        }
    }

    public var fileExtension: String {
        switch self {
        case .png: "png"
        case .jpeg: "jpg"
        case .heic: "heic"
        }
    }
}

public struct StitchSettings: Codable, Sendable, Equatable {
    /// 自动识别相邻帧顶部/底部静止固定栏（状态栏、导航栏、Home Bar、TabBar）
    public var autoDetectFixedChrome: Bool
    /// 手动忽略顶部固定栏（状态栏 / 导航栏）的比例，范围 0.0...0.25（自动识别关闭或作为最小值保底）
    public var topIgnoreRatio: Double
    /// 手动忽略底部固定栏（Home Indicator / TabBar）的比例，范围 0.0...0.20
    public var bottomIgnoreRatio: Double
    /// 输出格式
    public var outputFormat: OutputFormat
    /// JPEG / HEIC 压缩质量，范围 0.5...1.0
    public var compressionQuality: Double
    /// 录屏采样灵敏度（越小越容易保存新帧），范围 0.01...0.12
    public var frameChangeThreshold: Double
    /// 单张长图最大允许高度（像素），防止内存溢出
    public var maxOutputHeightPx: Int
    /// 超长图分段导出时每段的最大高度（像素）
    public var splitSegmentHeightPx: Int
    /// 拼接完成后自动清理录屏临时帧
    public var autoCleanTempFrames: Bool
    /// 拼接完成后自动保存到系统相册
    public var autoSaveToPhotos: Bool
    /// 自动识别并仅保留一个右侧滚动条（消除多段重复滚动条）
    public var keepSingleScrollbar: Bool

    public init(
        autoDetectFixedChrome: Bool = true,
        topIgnoreRatio: Double = 0.08,
        bottomIgnoreRatio: Double = 0.06,
        outputFormat: OutputFormat = .png,
        compressionQuality: Double = 0.92,
        frameChangeThreshold: Double = 0.028,
        maxOutputHeightPx: Int = 24000,
        splitSegmentHeightPx: Int = 6000,
        autoCleanTempFrames: Bool = true,
        autoSaveToPhotos: Bool = false,
        keepSingleScrollbar: Bool = true
    ) {
        self.autoDetectFixedChrome = autoDetectFixedChrome
        self.topIgnoreRatio = topIgnoreRatio
        self.bottomIgnoreRatio = bottomIgnoreRatio
        self.outputFormat = outputFormat
        self.compressionQuality = compressionQuality
        self.frameChangeThreshold = frameChangeThreshold
        self.maxOutputHeightPx = maxOutputHeightPx
        self.splitSegmentHeightPx = splitSegmentHeightPx
        self.autoCleanTempFrames = autoCleanTempFrames
        self.autoSaveToPhotos = autoSaveToPhotos
        self.keepSingleScrollbar = keepSingleScrollbar
    }

    public static let `default` = StitchSettings()
}

public struct LongShotRecord: Codable, Identifiable, Sendable, Equatable {
    public var id: String
    public var fileName: String
    public var createdAt: Date
    public var width: Int
    public var height: Int
    public var frameCount: Int
    public var format: OutputFormat
    public var fileSizeBytes: Int64

    public static func makeFileName(for format: OutputFormat) -> String {
        "longshot_\(UUID().uuidString.lowercased()).\(format.fileExtension)"
    }

    public init(
        id: String = UUID().uuidString,
        fileName: String,
        createdAt: Date = Date(),
        width: Int,
        height: Int,
        frameCount: Int,
        format: OutputFormat,
        fileSizeBytes: Int64
    ) {
        self.id = id
        self.fileName = fileName
        self.createdAt = createdAt
        self.width = width
        self.height = height
        self.frameCount = frameCount
        self.format = format
        self.fileSizeBytes = fileSizeBytes
    }
}

public struct OverlapResult: Sendable, Equatable {
    /// 上一张图底部到下一张图顶部之间的重叠高度（像素，基于原图坐标系）
    public let overlapPixels: Int
    /// 匹配差异分数（越小越相似，0 为完全一致）
    public let normalizedDifference: Double
    /// 是否为几乎未滚动的重复帧
    public let isDuplicate: Bool
    /// 归一化互相关系数（-1...1，越接近 1 越可靠）
    public let correlation: Double
    /// 在重叠区域内优选的接缝偏移（相对上一张图裁底线的上移像素，避开文字和半透明栏）
    public let seamOffset: Int

    public init(
        overlapPixels: Int,
        normalizedDifference: Double,
        isDuplicate: Bool,
        correlation: Double = 0,
        seamOffset: Int = 0
    ) {
        self.overlapPixels = overlapPixels
        self.normalizedDifference = normalizedDifference
        self.isDuplicate = isDuplicate
        self.correlation = correlation
        self.seamOffset = seamOffset
    }
}
