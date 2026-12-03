import Foundation
import Combine
import MultipeerConnectivity

/// ConnectionSettings のユースケースと状態。具象サービスへの依存をこの境界に閉じ込めます。
@MainActor
protocol ConnectionSettingsInteracting: AnyObject {
    func markConnectionGuideSeen()
    var objectWillChange: ObservableObjectPublisher { get }
    var connectedDevices: [ConnectedDeviceSummary] { get }
    var connectedPeers: [MCPeerID] { get }
    var isAccessibilityPermissionGranted: Bool { get }
    var bluetoothPermissionState: BluetoothMusicDeckHostService.PermissionState { get }
    var directListenerIsReady: Bool { get }
    var isAdvertising: Bool { get }
    var lastErrorMessage: String? { get }
    var musicAutomationPermissionState: MusicAutomationPermissionState { get }
    var networkConnectionState: MusicDeckConnectionState { get }
    var qrConnectionPayload: String { get }
    var pendingAuthorizationCode: String { get set }
    func openAccessibilityPermissionSettings()
    func openAutomationPermissionSettings()
    func openBluetoothPermissionSettings()
    func openTCPPermissionSettings()
    func refreshQRConnectionPayload()
    func refreshExpiredQRConnectionPayload(now: Date)
    func refreshSystemPermissionStatus()
    func regeneratePairingCode()
    func requestMusicAutomationPermission()
    func startAdvertising()
    func stopAdvertising()
    func approveIPhoneConnection() -> Bool
}

extension HostInteractor: ConnectionSettingsInteracting {}
