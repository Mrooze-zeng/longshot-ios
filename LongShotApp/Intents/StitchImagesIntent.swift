import AppIntents
import Foundation
import UniformTypeIdentifiers

/// 快捷指令核心动作：传入多张截图，后台直接智能拼接并输出长截图文件
public struct StitchImagesIntent: AppIntent {
    public static let title: LocalizedStringResource = "拼接多张图片为长截图"
    public static let description = IntentDescription("自动识别多张截图的垂直重叠区域并输出一张完整长图。")
    public static let openAppWhenRun: Bool = false

    @Parameter(
        title: "截图文件",
        description: "按从上到下的顺序传入多张截图。",
        supportedTypeIdentifiers: ["public.image"]
    )
    public var images: [IntentFile]

    public init() {}

    public func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        guard !images.isEmpty else {
            throw ImageStitcherError.emptyInput
        }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("longshot-intent-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: tempDir)
        }

        var urls: [URL] = []
        for (index, item) in images.enumerated() {
            let ext = item.fileURL?.pathExtension.isEmpty == false ? item.fileURL!.pathExtension : "png"
            let dst = tempDir.appendingPathComponent(String(format: "frame_%03d.%@", index, ext))
            try item.data.write(to: dst)
            urls.append(dst)
        }

        let settings = AppGroupStore.shared.loadSettings()
        let output = try ImageStitcher.stitch(imageURLs: urls, settings: settings)

        let fileName = "longshot_\(Int(Date().timeIntervalSince1970 * 1000)).\(output.format.fileExtension)"
        let storedURL = AppGroupStore.shared.outputURL(for: fileName)
        try output.data.write(to: storedURL, options: .atomic)

        let record = LongShotRecord(
            fileName: fileName,
            width: output.width,
            height: output.height,
            frameCount: output.frameCount,
            format: output.format,
            fileSizeBytes: Int64(output.data.count)
        )
        AppGroupStore.shared.appendRecord(record)

        let utType: UTType = switch output.format {
        case .png: .png
        case .jpeg: .jpeg
        case .heic: .heic
        }
        return .result(value: IntentFile(data: output.data, filename: fileName, type: utType))
    }
}

/// 注册系统级快捷指令与 Siri 语音入口
public struct LongShotShortcutsProvider: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartLongScreenshotIntent(),
            phrases: [
                "用\(.applicationName)开始长截屏",
                "Start \(.applicationName)"
            ],
            shortTitle: "开始长截屏",
            systemImageName: "scroll.fill"
        )
    }
}
