import SwiftUI
import ReplayKit

/// 封装 ReplayKit 的 `RPSystemBroadcastPickerView`。
/// 当 `triggerCount` 自增（含从灵动岛 / 控制中心 / 快捷指令冷启动或热唤醒跳转进入）时，
/// 确保视图挂载到窗口后自动触发内部按钮拉起系统录屏广播选择器。
struct BroadcastPickerView: UIViewRepresentable {
    let preferredExtension: String
    let triggerCount: Int

    @MainActor
    final class Coordinator {
        var lastTriggerCount = 0
        weak var pickerView: RPSystemBroadcastPickerView?

        func triggerIfNeeded(count: Int, retryRemaining: Int = 4) {
            guard count != lastTriggerCount else { return }
            lastTriggerCount = count
            scheduleTrigger(for: count, retryRemaining: retryRemaining)
        }

        private func scheduleTrigger(for count: Int, retryRemaining: Int) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self, let picker = self.pickerView else { return }
                // 若视图尚未挂载到 window（如冷启动或 tab 切换过渡中），短暂重试
                guard picker.window != nil else {
                    if retryRemaining > 0 && count == self.lastTriggerCount {
                        self.scheduleTrigger(for: count, retryRemaining: retryRemaining - 1)
                    }
                    return
                }
                for subview in picker.subviews {
                    if let button = subview as? UIButton {
                        button.sendActions(for: .touchUpInside)
                        break
                    }
                }
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 56, height: 56))
        picker.preferredExtension = preferredExtension
        picker.showsMicrophoneButton = false

        // 自定义按钮视觉风格为白色图标以适配深色主按钮背景
        if let button = picker.subviews.compactMap({ $0 as? UIButton }).first {
            button.imageView?.tintColor = .white
        }

        context.coordinator.pickerView = picker
        // 若进入视图前 triggerCount 已自增（冷启动/从其它 Tab 切回），保持 lastTriggerCount = 0 以立即自动拉起录屏弹窗
        context.coordinator.lastTriggerCount = 0
        if triggerCount > 0 {
            context.coordinator.triggerIfNeeded(count: triggerCount)
        }
        return picker
    }

    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {
        uiView.preferredExtension = preferredExtension
        context.coordinator.pickerView = uiView
        context.coordinator.triggerIfNeeded(count: triggerCount)
    }
}
