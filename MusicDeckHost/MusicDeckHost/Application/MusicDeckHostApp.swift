import SwiftUI

@main
struct MusicDeckHostApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var presenter = HostModules.applicationPresenter()

    var body: some Scene {
        MenuBarExtra {
            MenuBarContent(presenter: presenter)
        } label: {
            Label("MusicDeck Lite OSS", systemImage: "music.note.house")
                .background(LiteLauncherCustomizerWindowRequestObserver(presenter: presenter))
                .background(ConnectionSettingsWindowRequestObserver(presenter: presenter))
        }
        .menuBarExtraStyle(.window)

        Settings {
            HostModules.settings()
        }

        Window("MusicDeckに接続", id: ConnectionSettingsWindow.windowID) {
            HostModules.settings()
        }
        .defaultSize(width: 980, height: 760)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)

        Window("Lite アプリ起動ボタン", id: LiteLauncherCustomizerWindow.windowID) {
            HostModules.liteLauncher()
        }
        .defaultSize(width: 720, height: 720)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)
    }
}
