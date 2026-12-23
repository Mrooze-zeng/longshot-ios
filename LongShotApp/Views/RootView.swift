import SwiftUI

struct RootView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("appearanceMode") private var appearanceMode = "system"

    private var preferredColorScheme: ColorScheme? {
        switch appearanceMode {
        case "light": .light
        case "dark": .dark
        default: nil
        }
    }

    var body: some View {
        @Bindable var state = appState

        TabView(selection: $state.selectedTab) {
            HomeView()
                .tabItem {
                    Label("长截屏", systemImage: "scroll.fill")
                }
                .tag(AppState.Tab.home)

            HistoryView()
                .tabItem {
                    Label("历史", systemImage: "photo.stack")
                }
                .tag(AppState.Tab.history)

            SettingsView()
                .tabItem {
                    Label("设置", systemImage: "gearshape")
                }
                .tag(AppState.Tab.settings)
        }
        .fullScreenCover(isPresented: $state.showPreviewSheet) {
            PreviewEditorView()
        }
        .fullScreenCover(isPresented: $state.showReorderSheet) {
            ImageReorderView()
        }
        .alert(
            "提示",
            isPresented: Binding(
                get: { state.errorMessage != nil },
                set: { if !$0 { state.errorMessage = nil } }
            )
        ) {
            Button("好的", role: .cancel) {}
        } message: {
            Text(state.errorMessage ?? "")
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                appState.handleSceneActive()
            }
        }
        .onOpenURL { url in
            appState.handleOpenURL(url)
        }
        .preferredColorScheme(preferredColorScheme)
    }
}
