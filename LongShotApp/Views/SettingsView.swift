import SwiftUI
import AVKit

struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @AppStorage("appearanceMode") private var appearanceMode = "system"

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
        }
    }

    private var appVersionText: String {
        let shortVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        let buildNumber = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(shortVersion) (\(buildNumber))"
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
