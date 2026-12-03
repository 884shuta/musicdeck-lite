import AppKit
import Foundation
import Combine
import OSLog
import ApplicationServices
@preconcurrency import MultipeerConnectivity
@preconcurrency import Network

/// 接続とデッキ編集の Interactor。機能別 extension でユースケースを分けます。
/// View には公開せず、各 Presenter の入力プロトコル経由で使用します。
@MainActor
final class HostInteractor: NSObject, ObservableObject {
    static let shared = HostInteractor()

    enum ArtworkResponseTarget {
        case direct(connectionID: String)
        case serverMessage(peer: MCPeerID)
    }

    struct PendingArtworkRecipient {
        let request: MusicDeckArtworkRequestPayload
        let target: ArtworkResponseTarget
    }

    /// Liteの初期スロット候補です。同じ配列内では先に見つかったアプリだけを採用します。
    struct LiteDefaultApplicationCandidate {
        let title: String
        let searchNames: [String]
    }

    // MARK: - Published state for SwiftUI

    @Published var isAdvertising = false
    @Published var connectedPeers: [MCPeerID] = []
    @Published var connectedDevices: [ConnectedDeviceSummary] = []
    @Published var currentTrackInfo: TrackInfo = .empty
    @Published var lastErrorMessage: String?
    @Published var pairedDevices: [PairedDevice]
    @Published var pairingCode: String
    /// Lite専用のアプリ起動ボタン編集画面を開くための要求です。
    @Published var liteLauncherCustomizerWindowRequest: UUID?
    @Published var connectionSettingsWindowRequest: UUID?
    /// Lite の編集画面に表示する8スロットです。
    @Published var liteAppSlots = LiteAppSlot.emptySlots
    @Published var isAccessibilityPermissionGranted = false
    @Published var bluetoothPermissionState: BluetoothMusicDeckHostService.PermissionState = .notDetermined
    @Published var musicAutomationPermissionState: MusicAutomationPermissionState = .actionRequired
    @Published var networkConnectionState: MusicDeckConnectionState = .stopped
    @Published var networkPort: UInt16?
    @Published var isBonjourPublished = false
    @Published var qrConnectionPayload: String
    @Published var qrConnectionHost: String
    @Published var qrConnectionPort: UInt16
    @Published var pendingAuthorizationCode = ""
    @Published var stablePeerName: String
    @Published var availableConnectionRoutes: [LocalIPAddressProvider.Candidate] = []

    @discardableResult
    func approveIPhoneConnection() -> Bool {
        let approved = pairingManager.approveClientCode(pendingAuthorizationCode)
        if approved {
            pendingAuthorizationCode = ""
            lastErrorMessage = nil
        } else {
            lastErrorMessage = "6桁コードが正しくないか、有効期限が切れています。"
        }
        return approved
    }

    // MARK: - Customizer session state

    var currentLiteLauncherPeer: MCPeerID?
    static let liteAppSlotsStoreFileName = "lite-app-slots-v2.json"
    static let legacyLiteAppSlotsStoreFileName = "lite-app-slots-v1.json"
    static let liteDefaultConfiguredSlotCount = 4
    /// 音楽・ブラウザ・AIは各グループから最初に見つかった1つだけを採用し、
    /// 残りは指定順に追加して4枠で探索を終えます。
    static let liteDefaultApplicationPriorityGroups: [[LiteDefaultApplicationCandidate]] = [
        [
            .init(title: "Spotify", searchNames: ["Spotify"]),
            .init(title: "Apple Music", searchNames: ["Apple Music", "Music", "ミュージック"])
        ],
        [
            .init(title: "Chrome", searchNames: ["Chrome", "Google Chrome"]),
            .init(title: "Safari", searchNames: ["Safari"])
        ],
        [
            .init(title: "ChatGPT", searchNames: ["ChatGPT"]),
            .init(title: "Claude", searchNames: ["Claude"]),
            .init(title: "Antigravity", searchNames: ["Antigravity", "Antigravity IDE"])
        ],
        [.init(title: "Notion", searchNames: ["Notion"])],
        [.init(title: "カレンダー", searchNames: ["カレンダー", "Calendar"])],
        [.init(title: "メモ", searchNames: ["メモ", "Notes", "Memo"])],
        [.init(title: "リマインダー", searchNames: ["リマインダー", "Reminders"])]
    ]
    static let maxApplicationIconPixelDimension: CGFloat = 512

    // MARK: - Connection endpoints

    private static let defaultDirectTCPPort: UInt16 = 17651
    let serviceType = "musicdeck"
    let directTCPPort: UInt16

    /// 固定ポートの直接 TCP 接続で使う `host:port` 表記です。
    var directEndpoint: String {
        "\(qrConnectionHost):\(qrConnectionPort)"
    }

    /// カスタマイズ画面に出す、全ページ分のグリッド実測値です。

    // MARK: - Collaborators and transport state

    let music = MusicController()
    let buttons = ButtonActionManager()
    let outgoingSendQueue = DispatchQueue(label: "MusicDeckHost.outgoingSendQueue", qos: .userInitiated)
    let pairingManager: PairingManager
    var peerID: MCPeerID
    var session: MCSession
    var nearbySecureChannels: [MCPeerID: MusicDeckNearbySecurity.Channel] = [:]
    var nearbyWelcomes: [MCPeerID: MusicDeckNearbySecurity.Welcome] = [:]
    var advertiser: MCNearbyServiceAdvertiser?
    var nextConnectionGeneration: UInt64 = 0
    var connectionOwnership = ClientConnectionOwnership()
    var directConnectionIdentifiers: [String: ClientConnectionID] = [:]
    var multipeerConnectionIdentifiersByPeerName: [String: ClientConnectionID] = [:]
    var timer: Timer?
    var directHeartbeatTimer: Timer?
    var lastTrackID: String?
    var hasPromptedMusicAutomation = false
    var lastBroadcastTrackInfo: TrackInfo?
    var pendingInvitationPeers: Set<String> = []
    var authenticatedMultipeerPeerNames: Set<String> = []
    var authenticatedMultipeerTokensByPeerName: [String: String] = [:]
    var lastNoPeersPollLogAt: Date?
    var isSendingNowPlaying = false
    var pendingNowPlayingBroadcast = false
    var pendingNowPlayingPeers: [MCPeerID] = []
    let directListenerQueue = DispatchQueue(label: "MusicDeckHost.directListenerQueue", qos: .userInitiated)
    let networkPathMonitorQueue = DispatchQueue(label: "MusicDeckHost.networkPathMonitor")
    let networkPathMonitor = NWPathMonitor()
    let wiredPathMonitor = NWPathMonitor(requiredInterfaceType: .wiredEthernet)
    var connectionRouteRefreshTask: Task<Void, Never>?
    var hostingRecoveryTask: Task<Void, Never>?
    var directListener: NWListener?
    @Published var directListenerIsReady = false
    var directConnections: [String: DirectHostConnection] = [:]
    var directPeerIDs: [String: MCPeerID] = [:]
    var directLastActivityAt: [String: Date] = [:]
    var heartbeatCapableDirectConnectionIDs: Set<String> = []
    var directHelloSentConnectionIDs: Set<String> = []
    var pendingArtworkRequests = MusicDeckArtworkRequestQueue<PendingArtworkRecipient>()
    var bluetoothHost: BluetoothMusicDeckHostService!
    var bluetoothPeerIDs: [String: MCPeerID] = [:]
    var bluetoothClientIDsByPeerName: [String: String] = [:]
    var bluetoothAuthenticatedTokensByPeerName: [String: String] = [:]
    var bluetoothConnectionIdentifiersByClientID: [String: ClientConnectionID] = [:]
    static let directAuthenticationTimeout: TimeInterval = 10
    static let directHeartbeatInterval: TimeInterval = 15
    static let directHeartbeatTimeout: TimeInterval = 45
    let communicationLogger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "MusicDeckHost",
        category: "Communication"
    )
    override init() {
        let pm = PairingManager()
        let qrHostCandidates = LocalIPAddressProvider.candidates()
        let qrHost = qrHostCandidates.first?.host ?? LocalIPAddressProvider.fetch()
        let stablePeerName = StablePeerNameProvider.loadOrCreate()
        self.directTCPPort = Self.defaultDirectTCPPort
        self.pairingManager = pm
        self.pairedDevices = pm.pairedDevices
        self.pairingCode = pm.currentCode
        self.qrConnectionHost = qrHost
        self.qrConnectionPort = Self.defaultDirectTCPPort
        self.stablePeerName = stablePeerName
        self.qrConnectionPayload = Self.makeQRConnectionPayload(
            host: qrHost,
            port: Self.defaultDirectTCPPort,
            code: pm.currentMacCode,
            transportSecret: pm.connectionTransportSecret,
            peerName: stablePeerName,
            hostCandidates: qrHostCandidates,
            authSession: pm.connectionSessionID,
            macCode: pm.currentMacCode,
            expiresAt: pm.connectionSessionExpiresAt
        )

        self.peerID = MCPeerID(displayName: stablePeerName)
        self.session = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .required)
        super.init()
        self.bluetoothHost = BluetoothMusicDeckHostService(transportSecret: pm.connectionTransportSecret)
        self.bluetoothHost.onStateChange = { [weak self] state in
            guard let self else { return }
            switch state {
            case .unauthorized:
                self.lastErrorMessage = L10n.tr("Bluetooth の使用が許可されていません。システム設定で MusicDeckHost の Bluetooth を許可してください。")
                self.requestConnectionSettingsWindow()
            case .unsupported:
                self.lastErrorMessage = L10n.tr("この Mac では Bluetooth LE 接続を利用できません。")
            case .poweredOff:
                self.lastErrorMessage = L10n.tr("Bluetooth がオフです。Wi-Fi が遮断されている環境では Bluetooth をオンにしてください。")
            case .failed(let message):
                self.lastErrorMessage = L10n.tr("Bluetooth 接続待受失敗: %@", message)
            case .stopped, .waitingForPower, .advertising:
                break
            }
            self.commLog("BLE state changed: \(state)")
            self.refreshSystemPermissionStatus()
            self.refreshNetworkState()
        }
        self.bluetoothHost.onError = { [weak self] message in
            self?.commLog(message)
        }
        self.bluetoothHost.onClientSubscribed = { [weak self] clientID, fallbackName in
            guard let self else { return }
            let peer = self.bluetoothPeerIDs[clientID] ?? MCPeerID(displayName: fallbackName)
            self.bluetoothPeerIDs[clientID] = peer
            self.bluetoothClientIDsByPeerName[peer.displayName] = clientID
            self.commLog("BLE client subscribed: id=\(clientID), peer=\(peer.displayName)")
            self.scheduleBluetoothAuthenticationTimeout(for: clientID)
        }
        self.bluetoothHost.onClientUnsubscribed = { [weak self] clientID in
            self?.removeBluetoothClient(clientID, reason: "client unsubscribed")
        }
        self.bluetoothHost.onFrame = { [weak self] clientID, frame in
            self?.handleBluetoothFrame(frame, clientID: clientID)
        }
        self.liteAppSlots = Self.loadLiteAppSlots()
        self.availableConnectionRoutes = qrHostCandidates
        startNetworkPathMonitoring()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleRequiredPermissionRequest(_:)),
            name: .musicDeckHostRequiredPermissionRequested,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleApplicationDidBecomeActive),
            name: NSApplication.didBecomeActiveNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleSystemDidWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleSystemWillSleep),
            name: NSWorkspace.willSleepNotification,
            object: nil
        )
        refreshSystemPermissionStatus()
    }

}
