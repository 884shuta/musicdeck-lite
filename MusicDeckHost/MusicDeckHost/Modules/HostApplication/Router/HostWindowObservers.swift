import SwiftUI
import AppKit
import Combine

struct LiteLauncherCustomizerWindowRequestObserver: View {
    @ObservedObject var presenter: HostApplicationPresenter
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onReceive(presenter.liteLauncherCustomizerWindowRequestPublisher.compactMap { $0 }) { _ in
                NSApp.prepareForCustomizerPresentation()
                openWindow(id: LiteLauncherCustomizerWindow.windowID)
                LiteLauncherCustomizerWindow.requestWhenReady()
            }
    }
}

/// Liteの固定8枠だけを編集するHost側画面です。Remoteの自由配置カスタマイザーとは状態を共有しません。
/// 非表示 View として配置し、接続画面の表示要求を SwiftUI の openWindow に橋渡しします。
struct ConnectionSettingsWindowRequestObserver: View {
    @ObservedObject var presenter: HostApplicationPresenter
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onReceive(presenter.connectionSettingsWindowRequestPublisher.compactMap { $0 }) { _ in
                NSApp.prepareForConnectionSettingsPresentation()
                openWindow(id: ConnectionSettingsWindow.windowID)
                ConnectionSettingsWindow.requestWhenReady()
            }
    }
}
