import SwiftUI
import AppKit
import Combine

/// iPhone との接続と、MusicDeck が使う macOS 権限をまとめて確認する画面です。
struct SettingsView: View {
    @StateObject var presenter: ConnectionSettingsPresenter

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    header

                    // QRの読み取りサイズを保ち、右ペインはウィンドウに追従させる。
                    if proxy.size.width >= 820 {
                        HStack(alignment: .top, spacing: 24) {
                            scanCard
                                .frame(width: 320)
                            controlPanel
                                .frame(maxWidth: .infinity)
                        }
                        .padding(.top, 24)
                    } else {
                        VStack(spacing: 20) {
                            connectionCard
                            scanCard
                            permissionSection
                        }
                        .frame(maxWidth: 560)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 24)
                    }

                    Spacer(minLength: 34)

                    if let message = presenter.lastErrorMessage {
                        Text(message)
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                            .padding(.top, 14)
                    }
                }
                .frame(maxWidth: 1040, minHeight: max(0, proxy.size.height - 48), alignment: .top)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
        }
        .frame(minWidth: 640, minHeight: 520)
        .background(DesignTokens.parchment)
        .tint(DesignTokens.linkBlue)
        .onAppear {
            presenter.appeared()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            presenter.refreshPermissionStates()
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            presenter.refreshPermissionStates()
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            Image(systemName: "iphone.and.arrow.forward")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(DesignTokens.linkBlue)
                .frame(width: 48, height: 48)
                .background(DesignTokens.actionBlue.opacity(0.09), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text("iPhoneとつなぐ")
                    .font(.system(size: 28, weight: .semibold))
                    .tracking(-0.5)
                    .foregroundStyle(DesignTokens.ink)
                Text("iPhoneから、音楽もアプリも操作。")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text("MusicDeck")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
        }
    }

    private var scanCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("QRコードで接続", systemImage: "qrcode.viewfinder")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(DesignTokens.linkBlue)
                Spacer()
                Button {
                    presenter.regeneratePairingCode()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .help("QRコードを更新")
                .accessibilityLabel("QRコードを更新")
            }

            QRCodeView(payload: presenter.qrConnectionPayload)
                .padding(18)
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 240)
                .background(.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(DesignTokens.hairline, lineWidth: 1)
                }
                .accessibilityLabel("接続用QRコード")
                .frame(maxWidth: .infinity)

            Text("MusicDeck Liteの接続画面で読み取ってください。")
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 8) {
                Text("iPhoneに表示された6桁コード")
                    .font(.system(size: 13, weight: .semibold))
                VStack(alignment: .leading, spacing: 10) {
                    TextField("000000", text: $presenter.pendingAuthorizationCode)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 22, weight: .medium, design: .monospaced))
                        .accessibilityLabel("iPhoneに表示された6桁コード")
                        .onSubmit {
                            guard presenter.pendingAuthorizationCode.count == 6 else { return }
                            _ = presenter.approveIPhoneConnection()
                        }
                        .onChange(of: presenter.pendingAuthorizationCode) { _, value in
                            presenter.pendingAuthorizationCode = String(value.filter(\.isNumber).prefix(6))
                        }
                    Button {
                        _ = presenter.approveIPhoneConnection()
                    } label: {
                        Text("このiPhoneを許可")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(ActionBluePillButtonStyle())
                    .disabled(presenter.pendingAuthorizationCode.count != 6)
                }
                Text("QRとコードは60秒間だけ有効です。期限が切れるとQRは自動更新されます。許可するまで操作セッションは開始されません。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            DisclosureGroup("接続できないときは") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("有線ネットワーク（USB/Ethernetなど）または端末間通信が可能な同一Wi-Fiをおすすめします。")
                    Text("公共Wi-Fiなどで接続できない場合はBluetooth LEへ自動で切り替えます。両方のBluetoothをオンにし、アプリでの使用を許可してください。")
                    Text("USBはネットワーク接続として利用できる構成が必要です。")
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            }
            .font(.system(size: 12, weight: .medium))
        }
        .padding(22)
        .background(.background, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(DesignTokens.hairline, lineWidth: 1)
        }
        .onAppear {
            presenter.refreshExpiredQRConnectionPayload()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            presenter.refreshExpiredQRConnectionPayload()
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            presenter.refreshExpiredQRConnectionPayload()
        }
    }

    private var controlPanel: some View {
        VStack(alignment: .leading, spacing: 20) {
            connectionCard
            permissionSection
        }
    }

    private var connectionCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 11) {
                Circle()
                    .fill(presenter.connectionStateColor)
                    .frame(width: 12, height: 12)
                Text(presenter.connectionStateTitle)
                    .font(.system(size: 18, weight: .semibold))
                Spacer()

                Button(presenter.connectionActionTitle) {
                    presenter.toggleConnection()
                }
                .buttonStyle(ConnectionActionButtonStyle(tint: presenter.connectionActionColor))
                .accessibilityLabel(presenter.connectionActionTitle)
            }

            HStack(spacing: 10) {
                Image(systemName: presenter.connectionRouteIcon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24)
                Text(presenter.connectionStateDetail)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    presenter.refreshQRConnectionPayload()
                } label: {
                    Label("再検出", systemImage: "arrow.clockwise")
                        .font(.system(size: 14, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(DesignTokens.linkBlue)
            }
        }
        .padding(22)
        .background(Color(NSColor.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(DesignTokens.hairline, lineWidth: 1)
        }
    }

    private var permissionSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            VStack(alignment: .leading, spacing: 5) {
                Text("アクセス許可")
                    .font(.system(size: 15, weight: .semibold))
                Text("使いたい機能のアクセスを許可してください。")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(columns: permissionColumns, spacing: 10) {
                permissionCard(
                    title: "アクセシビリティ",
                    detail: "ウィンドウを操作",
                    symbol: "macwindow",
                    status: presenter.accessibilityPermissionStatus,
                    action: presenter.openAccessibilityPermissionSettings
                )

                permissionCard(
                    title: "ローカルネットワーク",
                    detail: "同じネットワークのiPhoneと接続",
                    symbol: "network",
                    status: presenter.tcpPermissionStatus,
                    action: presenter.openTCPPermissionSettings
                )

                permissionCard(
                    title: "Bluetooth",
                    detail: "iPhoneとBluetooth LEで接続",
                    symbol: "dot.radiowaves.left.and.right",
                    status: presenter.bluetoothPermissionStatus,
                    action: presenter.openBluetoothPermissionSettings
                )

                permissionCard(
                    title: "音楽操作",
                    detail: "Apple MusicやSpotifyを操作",
                    symbol: "music.note",
                    status: presenter.automationPermissionStatus,
                    action: presenter.requestAutomationPermission
                )
            }
        }
    }

    private func permissionCard(
        title: String,
        detail: String,
        symbol: String,
        status: PermissionCardStatus,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Image(systemName: symbol)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(status.tint)
                        .frame(width: 30, height: 30)
                        .background(status.tint.opacity(0.13), in: Circle())
                    Spacer()
                    Image(systemName: status.systemImage)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(status.tint)
                }

                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(status.title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(status.tint)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 108, alignment: .topLeading)
            .padding(13)
            .background(Color(NSColor.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .stroke(DesignTokens.hairline, lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(status.helpText)
    }

    private var permissionColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 158), spacing: 10)]
    }

}

private struct ConnectionActionButtonStyle: ButtonStyle {
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(tint.opacity(configuration.isPressed ? 0.72 : 1), in: RoundedRectangle(cornerRadius: 9))
    }
}
