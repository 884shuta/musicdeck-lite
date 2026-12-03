import SwiftUI
import AppKit
import Combine

/// メニューバーから接続待機の開始・停止や設定画面への導線を提供します。
struct MenuBarContent: View {
    @ObservedObject var presenter: HostApplicationPresenter
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("MusicDeck", systemImage: "square.grid.2x2.fill")
                .font(.headline)

            Divider()

            Button("接続設定を開く") {
                NSApp.prepareForConnectionSettingsPresentation()
                openWindow(id: ConnectionSettingsWindow.windowID)
                ConnectionSettingsWindow.requestWhenReady()
            }

            Toggle("接続待機", isOn: Binding(
                get: { presenter.isAdvertising },
                set: { isEnabled in
                    if isEnabled {
                        presenter.startAdvertising()
                    } else {
                        presenter.stopAdvertising()
                    }
                }
            ))
            .toggleStyle(.switch)

            if let device = presenter.connectedDevices.first {
                Label(
                    "\(device.displayName): \(device.transport.displayName)",
                    systemImage: device.transport.systemImageName
                )
                .foregroundStyle(.green)
            } else {
                Text("\(L10n.tr("ネットワーク")): \(presenter.isAdvertising ? L10n.tr("接続待機中") : L10n.tr("停止中"))")
                    .foregroundStyle(.secondary)
            }

            Divider()

            Button("終了") { NSApplication.shared.terminate(nil) }
        }
        .padding(16)
        .tint(DesignTokens.linkBlue)
        .frame(minWidth: 220, idealWidth: 240, maxWidth: 280, alignment: .leading)
        .fixedSize(horizontal: true, vertical: true)
    }
}
