import AppKit
import SwiftUI
import Combine
import Foundation
import MultipeerConnectivity

/// 画面の表示判断と操作を担当する Presenter。共有 Interactor の変更を SwiftUI に通知します。
@MainActor
final class ConnectionSettingsPresenter: ObservableObject {
    private let interactor: any ConnectionSettingsInteracting
    private var observation: AnyCancellable?

    init(interactor: any ConnectionSettingsInteracting) {
        self.interactor = interactor
        observation = interactor.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    var connectedDevices: [ConnectedDeviceSummary] { interactor.connectedDevices }
    var connectedPeers: [MCPeerID] { interactor.connectedPeers }
    var isAccessibilityPermissionGranted: Bool { interactor.isAccessibilityPermissionGranted }
    var bluetoothPermissionState: BluetoothMusicDeckHostService.PermissionState { interactor.bluetoothPermissionState }
    var directListenerIsReady: Bool { interactor.directListenerIsReady }
    var isAdvertising: Bool { interactor.isAdvertising }
    var lastErrorMessage: String? { interactor.lastErrorMessage }
    var musicAutomationPermissionState: MusicAutomationPermissionState { interactor.musicAutomationPermissionState }
    var networkConnectionState: MusicDeckConnectionState { interactor.networkConnectionState }
    var qrConnectionPayload: String { interactor.qrConnectionPayload }
    var pendingAuthorizationCode: String {
        get { interactor.pendingAuthorizationCode }
        set { interactor.pendingAuthorizationCode = newValue }
    }
    func openAccessibilityPermissionSettings() {
        interactor.openAccessibilityPermissionSettings()
    }
    func openAutomationPermissionSettings() {
        interactor.openAutomationPermissionSettings()
    }
    func openBluetoothPermissionSettings() {
        interactor.openBluetoothPermissionSettings()
    }
    func openTCPPermissionSettings() {
        interactor.openTCPPermissionSettings()
    }
    func refreshQRConnectionPayload() {
        refreshExpiredQRConnectionPayload()
        interactor.refreshQRConnectionPayload()
    }
    func refreshExpiredQRConnectionPayload() {
        interactor.refreshExpiredQRConnectionPayload(now: Date())
    }
    func refreshSystemPermissionStatus() {
        interactor.refreshSystemPermissionStatus()
    }
    func regeneratePairingCode() {
        interactor.regeneratePairingCode()
    }
    func requestMusicAutomationPermission() {
        interactor.requestMusicAutomationPermission()
    }
    func startAdvertising() {
        interactor.startAdvertising()
    }
    func stopAdvertising() {
        interactor.stopAdvertising()
    }
    @discardableResult
    func approveIPhoneConnection() -> Bool { interactor.approveIPhoneConnection() }
    var isConnected: Bool {
        !interactor.connectedPeers.isEmpty || interactor.networkConnectionState == .connected
    }

    var connectionStateTitle: String {
        if isConnected { return "iPhoneと接続中" }
        return interactor.isAdvertising ? "iPhoneからの接続を待機中" : "接続待機を停止中"
    }

    var connectionStateDetail: String {
        guard isConnected else {
            return interactor.isAdvertising
                ? "MusicDeck Liteからの接続を待っています。"
                : "接続を開始すると、iPhoneからこのMacを見つけられます。"
        }

        switch interactor.connectedDevices.first?.transport {
        case .directTCP:
            return "ローカルネットワーク（TCP）で接続しています。"
        case .multipeer:
            return "近距離ネットワーク（Multipeer）で接続しています。"
        case .bluetoothLE:
            return "Bluetooth LEで接続しています。"
        case nil:
            return "iPhoneと接続しています。"
        }
    }

    var connectionRouteIcon: String {
        guard isConnected else { return "antenna.radiowaves.left.and.right" }
        switch interactor.connectedDevices.first?.transport {
        case .directTCP: return "network"
        case .multipeer: return "antenna.radiowaves.left.and.right"
        case .bluetoothLE: return "dot.radiowaves.left.and.right"
        case nil: return "network"
        }
    }

    var connectionStateColor: Color {
        isConnected ? .green : .gray
    }

    var connectionActionTitle: String {
        isConnected ? "切断" : (interactor.isAdvertising ? "停止" : "接続を開始")
    }

    var connectionActionColor: Color {
        if isConnected { return .red }
        if interactor.isAdvertising { return .gray }
        return DesignTokens.actionBlue
    }

    var accessibilityPermissionStatus: PermissionCardStatus {
        interactor.isAccessibilityPermissionGranted ? .granted : .systemSettings
    }

    var automationPermissionStatus: PermissionCardStatus {
        switch interactor.musicAutomationPermissionState {
        case .granted: .granted
        case .actionRequired: .actionRequired
        case .denied: .systemSettings
        }
    }

    var bluetoothPermissionStatus: PermissionCardStatus {
        switch interactor.bluetoothPermissionState {
        case .granted: .granted
        case .notDetermined: .actionRequired
        case .denied, .restricted: .systemSettings
        }
    }

    var tcpPermissionStatus: PermissionCardStatus {
        if interactor.directListenerIsReady { return .granted }
        return interactor.isAdvertising ? .requesting : .systemSettings
    }

    func requestAutomationPermission() {
        if interactor.musicAutomationPermissionState == .denied {
            interactor.openAutomationPermissionSettings()
        } else {
            interactor.requestMusicAutomationPermission()
        }
    }

    func refreshPermissionStates() {
        interactor.refreshSystemPermissionStatus()
    }

    func toggleConnection() {
        if isConnected || isAdvertising { stopAdvertising() }
        else { startAdvertising() }
    }

    func appeared() {
        interactor.markConnectionGuideSeen()
        refreshPermissionStates()
        refreshQRConnectionPayload()
    }
}
