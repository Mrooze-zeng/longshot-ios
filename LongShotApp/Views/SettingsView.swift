import SwiftUI
import AVKit
import UserNotifications
import CoreTelephony

struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("appearanceMode") private var appearanceMode = "system"
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @State private var cellularState: CTCellularDataRestrictedState = .restrictedStateUnknown
    @State private var cellularMonitor = CellularPermissionMonitor()

    var body: some View {
        @Bindable var state = appState

        NavigationStack {
            Form {
                Section("外观") {
                    Picker("主题模式", selection: $appearanceMode) {
                        Text("跟随系统").tag("system")
                        Text("浅色").tag("light")
                        Text("深色").tag("dark")
                    }
                    .pickerStyle(.segmented)
                }

                Section("输出") {
                    Picker(
                        "图片格式",
                        selection: Binding(
                            get: { state.settings.outputFormat },
                            set: {
                                var s = state.settings
                                s.outputFormat = $0
                                state.updateSettings(s)
                            }
                        )
                    ) {
                        ForEach(OutputFormat.allCases) { fmt in
                            Text(fmt.displayName).tag(fmt)
                        }
                    }

                    Toggle(
                        "拼接后自动保存到相册",
                        isOn: Binding(
                            get: { state.settings.autoSaveToPhotos },
                            set: {
                                var s = state.settings
                                s.autoSaveToPhotos = $0
                                state.updateSettings(s)
                            }
                        )
                    )

                    Toggle(
                        "自动去除重复滚动条（保留一个）",
                        isOn: Binding(
                            get: { state.settings.keepSingleScrollbar },
                            set: {
                                var s = state.settings
                                s.keepSingleScrollbar = $0
                                state.updateSettings(s)
                            }
                        )
                    )
                }

                Section {
                    Button {
                        handleNotificationPermissionTap()
                    } label: {
                        HStack {
                            Label("通知权限", systemImage: "bell.badge")
                                .foregroundStyle(.primary)
                            Spacer()
                            Text(notificationStatusText)
                                .font(.subheadline)
                                .foregroundStyle(notificationStatusColor)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }

                    Button {
                        openSystemSettings()
                    } label: {
                        HStack {
                            Label("网络权限", systemImage: "network")
                                .foregroundStyle(.primary)
                            Spacer()
                            Text(cellularStatusText)
                                .font(.subheadline)
                                .foregroundStyle(cellularStatusColor)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }

                    Button {
                        openSystemSettings()
                    } label: {
                        HStack {
                            Label("打开系统应用设置", systemImage: "gearshape.2")
                                .foregroundStyle(Color.accentColor)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                } header: {
                    Text("权限管理")
                } footer: {
                    Text("iOS 需要在系统设置中重新开关已决定的通知或无线数据权限；本应用仅本地处理，若未显示网络开关属正常现象。")
                }

                Section("关于") {
                    if let issueURL = URL(string: "https://github.com/Mrooze-zeng/longshot-ios/issues/new") {
                        Link(destination: issueURL) {
                            HStack {
                                Label("提交建议 / 反馈问题", systemImage: "bubble.left.and.text.bubble.right")
                                    .foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "arrow.up.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                    LabeledContent("版本", value: appVersionText)
                }

                if Bundle.main.url(forResource: "longshot-usage-guide", withExtension: "mp4") != nil {
                    Section("使用步骤演示") {
                        UsageGuideVideoRow()
                            .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
                    }
                }
            }
            .navigationTitle("设置")
            .onAppear {
                refreshPermissions()
                cellularMonitor.start { state in
                    cellularState = state
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    refreshPermissions()
                }
            }
        }
    }

    private func refreshPermissions() {
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            notificationStatus = settings.authorizationStatus
        }
        cellularState = cellularMonitor.currentState
    }

    private func handleNotificationPermissionTap() {
        if notificationStatus == .notDetermined {
            Task {
                _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                refreshPermissions()
            }
        } else {
            openSystemSettings()
        }
    }

    private func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    private var notificationStatusText: LocalizedStringKey {
        switch notificationStatus {
        case .authorized, .provisional, .ephemeral:
            "已允许"
        case .denied:
            "已拒绝"
        case .notDetermined:
            "未设置"
        @unknown default:
            "未知"
        }
    }

    private var notificationStatusColor: Color {
        switch notificationStatus {
        case .authorized, .provisional, .ephemeral: .green
        case .denied: .orange
        default: .secondary
        }
    }

    private var cellularStatusText: LocalizedStringKey {
        switch cellularState {
        case .notRestricted:
            "已允许"
        case .restricted:
            "已受限"
        case .restrictedStateUnknown:
            "未触发/未知"
        @unknown default:
            "未知"
        }
    }

    private var cellularStatusColor: Color {
        switch cellularState {
        case .notRestricted: .green
        case .restricted: .orange
        default: .secondary
        }
    }

    private var appVersionText: String {
        let shortVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        let buildNumber = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(shortVersion) (\(buildNumber))"
    }
}

@MainActor
private final class CellularPermissionMonitor {
    private let cellularData = CTCellularData()

    var currentState: CTCellularDataRestrictedState {
        cellularData.restrictedState
    }

    func start(onUpdate: @escaping @MainActor (CTCellularDataRestrictedState) -> Void) {
        cellularData.cellularDataRestrictionDidUpdateNotifier = { state in
            Task { @MainActor in
                onUpdate(state)
            }
        }
        onUpdate(cellularData.restrictedState)
    }
}

private struct UsageGuideVideoRow: View {
    @State private var player: AVPlayer?
    @State private var loopObserver: NSObjectProtocol?

    var body: some View {
        HStack {
            Spacer(minLength: 0)
            if let player {
                VideoPlayer(player: player)
                    .aspectRatio(9.0 / 16.0, contentMode: .fit)
                    .frame(maxWidth: 280, maxHeight: 498)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(.primary.opacity(0.08), lineWidth: 1)
                    )
            } else {
                ProgressView()
                    .frame(width: 240, height: 426)
            }
            Spacer(minLength: 0)
        }
        .onAppear {
            guard player == nil,
                  let url = Bundle.main.url(forResource: "longshot-usage-guide", withExtension: "mp4") else {
                return
            }
            let avPlayer = AVPlayer(url: url)
            avPlayer.actionAtItemEnd = .none
            let observer = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: avPlayer.currentItem,
                queue: .main
            ) { [weak avPlayer] _ in
                Task { @MainActor in
                    avPlayer?.seek(to: .zero)
                    avPlayer?.play()
                }
            }
            loopObserver = observer
            player = avPlayer
        }
        .onDisappear {
            player?.pause()
            if let loopObserver {
                NotificationCenter.default.removeObserver(loopObserver)
                self.loopObserver = nil
            }
            player = nil
        }
    }
}
