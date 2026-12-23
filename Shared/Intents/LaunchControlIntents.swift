import AppIntents
import Foundation

/// 开始滚动长截屏（供控制中心下拉栏 ControlWidget 按钮调用）
public struct StartLongScreenshotIntent: AppIntent {
    public static let title: LocalizedStringResource = "开始长截屏"
    public static let description = IntentDescription("打开长截屏应用并启动屏幕录制滚动采集。")
    public static let openAppWhenRun: Bool = true

    public init() {}

    public func perform() async throws -> some IntentResult {
        AppGroupStore.shared.setPendingTrigger(.startBroadcast)
        return .result()
    }
}
