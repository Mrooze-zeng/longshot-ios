import WidgetKit
import SwiftUI
import AppIntents

@main
struct LongShotControlBundle: WidgetBundle {
    var body: some Widget {
        StartLongShotControl()
    }
}

/// 控制中心下拉栏按钮：一键开始滚动长截屏
struct StartLongShotControl: ControlWidget {
    static let kind = "com.example.longshot.control.start"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: StartLongScreenshotIntent()) {
                Label("长截屏", systemImage: "rectangle.on.rectangle")
            }
        }
        .displayName("长截屏")
        .description("从下拉控制中心一键打开并启动滚动长截屏采集。")
    }
}
