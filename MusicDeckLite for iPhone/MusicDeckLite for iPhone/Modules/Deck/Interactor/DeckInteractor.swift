import Foundation
@preconcurrency import MultipeerConnectivity
@preconcurrency import Network
import UIKit
import Combine
import CryptoKit

/// Deck の Interactor。接続・認証・再接続・コマンド送信を管理し、View には依存しません。
@MainActor
final class DeckInteractor: NSObject, ObservableObject {
    @Published private(set) var connectionState: LiteConnectionState = .disconnected {
        didSet {
            if !connectionState.isConnected {
                finishPendingCommand()
                stopIconUpgrades()
                stopArtworkRequests()
                iconUpgrades = LiteIconUpgradeState()
            }
        }
    }
    @Published private(set) var pendingCommand: PendingDeckCommand?
    private var commandTimeoutTask: Task<Void, Never>?
    @Published private(set) var connectionDiagnostics: [String] = []
    @Published private(set) var trackInfo = TrackInfo.empty
    @Published private(set) var connectedName: String?
    @Published private(set) var verificationCode: String?
    @Published private(set) var hasSavedMac: Bool = {
        guard let endpoint = LastMusicDeckStore.load() else { return false }
        return LiteCredentialStore.credential(for: endpoint) != nil
    }()
    @Published private(set) var previousMacName = PreviousMusicDeckStore.load()?.displayName
    @Published private(set) var connectionFailureMessage: String?
    @Published private(set) var isCheckingNearbyMac = false
    /// Hostで選択された8つのアプリ起動枠。接続直後は未設定の枠だけを持つ。
    @Published private(set) var liteAppSlots = LiteAppSlot.emptySlots
    @Published var errorMessage: String?

    private let commandTimeout: Duration
    private let bluetoothFactory: @MainActor (Data) -> any BluetoothRemoteConnecting
    private let directFactory: @MainActor (MusicDeckEndpoint, Data) -> any DirectRemoteConnecting
    private let transportRetryBaseDelay: Double
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var connection: (any DirectRemoteConnecting)?
    private var directLinkID: UUID?
    private var directHostConnectionID: String?
    private var directRecoveryEndpoint: MusicDeckEndpoint?
    private var directRecoveryAuthentication: AuthResultPayload?
    private var directRecoveryTimeout: Task<Void, Never>?
    private var directHeartbeatTask: Task<Void, Never>?
    private var lastDirectActivity = ContinuousClock.now
    private var lastDirectRecovery: ContinuousClock.Instant?
    private var bluetoothConnection: (any BluetoothRemoteConnecting)?
    private var bluetoothLinkID: UUID?
    private var bluetoothAuthenticated = false
    private var bluetoothEndpoint: MusicDeckEndpoint?
    private var bluetoothAuthenticationTimeout: Task<Void, Never>?
    private var transportRetryTask: Task<Void, Never>?
    private var transportRetryAttempt = 0
    private var recoveryCandidateIndex = 0
    private var isUsingBluetooth = false
    private var attemptedBluetoothFallback = false
    private var bluetoothFailureMessage: String?
    private var endpoint: MusicDeckEndpoint?
    private var token: String?
    private var pairingCode: String?
    private var pairingSessionID: String?
    private var pairingExpiresAt: Date?
    private var transportSecret: Data?
    private var usesPlainTCP = false
    private var usesWindowsTLS = false
    private var certificateFingerprint: String?
    private var connectionGeneration: UInt64 = 0
    private var requestedArtworkKey: String?
    private var artworkRequestAttempts = 0
    private var artworkRetryTask: Task<Void, Never>?
    private let artworkRetryDelay: Duration
    private let artworkResponseTimeout: Duration
    private var iconUpgrades = LiteIconUpgradeState()
    private var iconUpgradeTask: Task<Void, Never>?
    private var pendingIconUpgrade: (id: String, source: LiteAppSlot)?
    private let iconUpgradeDelay: Duration
    private let iconUpgradeTimeout: Duration
    private var reconnectAttempt = 0
    private var reconnectTask: Task<Void, Never>?
    private var connectionTimeoutTask: Task<Void, Never>?
    private var authorizationRetryTask: Task<Void, Never>?
    private var discoveryTimeoutTask: Task<Void, Never>?
    private var automaticReconnectEnabled = true
    private let serviceType = "musicdeck"
    private lazy var localPeerID = MCPeerID(displayName: deviceName)
    private lazy var nearbySession: MCSession = makeNearbySession()
    private lazy var nearbyBrowser: MCNearbyServiceBrowser = {
        let browser = MCNearbyServiceBrowser(peer: localPeerID, serviceType: serviceType)
        browser.delegate = self
        return browser
    }()
    private var expectedSession: String?
    private var nearbyFallbackPeer: MCPeerID?
    private var isUsingMultipeer = false
    private var isTryingNearbyFallback = false
    private var attemptedNearbyFallback = false
    private var nearbyInvitation: MusicDeckNearbySecurity.Invitation?
    private var nearbySecureChannel: MusicDeckNearbySecurity.Channel?

    init(
        bluetoothFactory: @escaping @MainActor (Data) -> any BluetoothRemoteConnecting = {
            BluetoothRemoteConnection(secret: $0)
        },
        directFactory: @escaping @MainActor (MusicDeckEndpoint, Data) -> any DirectRemoteConnecting = { endpoint, secret in
            DirectRemoteConnection(
                host: endpoint.host, port: endpoint.port, transportSecret: secret,
                usesPlainTCP: endpoint.usesPlainTCP, usesWindowsTLS: endpoint.usesWindowsTLS,
                certificateFingerprint: endpoint.certificateFingerprint
            )
        },
        commandTimeout: Duration = .seconds(15),
        iconUpgradeDelay: Duration = .seconds(2),
        iconUpgradeTimeout: Duration = .seconds(30),
        artworkRetryDelay: Duration = .seconds(3),
        artworkResponseTimeout: Duration = .seconds(12),
        transportRetryBaseDelay: Double = 1
    ) {
        self.commandTimeout = commandTimeout
        self.iconUpgradeDelay = iconUpgradeDelay
        self.iconUpgradeTimeout = iconUpgradeTimeout
        self.artworkRetryDelay = artworkRetryDelay
        self.artworkResponseTimeout = artworkResponseTimeout
        self.bluetoothFactory = bluetoothFactory
        self.directFactory = directFactory
        self.transportRetryBaseDelay = transportRetryBaseDelay
        super.init()
    }

    #if DEBUG
    func connectDirectForTesting(to endpoint: MusicDeckEndpoint, secret: Data, token: String) {
        openConnection(to: endpoint, pairingCode: nil, token: token, transportSecret: secret)
    }

    /// Test the BLE lifecycle without CoreBluetooth hardware or the preceding TCP timeout.
    func beginBluetoothFallbackForTesting(secret: Data, pairingCode: String, expiresAt: Date? = nil) -> Bool {
        pairingExpiresAt = expiresAt
        transportSecret = secret
        self.pairingCode = pairingCode
        return beginBluetoothFallback()
    }
    #endif

    private func makeNearbySession() -> MCSession {
        let session = MCSession(peer: localPeerID, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self
        return session
    }

    private func recordConnectionDiagnostic(_ message: String) {
        let timestamp = Date.now.formatted(date: .omitted, time: .standard)
        connectionDiagnostics = Array((connectionDiagnostics + ["\(timestamp) \(message)"]).suffix(5))
    }

    func reconnectIfPossible() {
        if connectionState == .connected {
            if isUsingBluetooth {
                scheduleTransportRetry()
            } else if connection != nil {
                startDirectHeartbeat()
                prepareBluetoothStandby()
            }
            sendCommand("refresh")
            return
        }
        guard automaticReconnectEnabled,
              UIApplication.shared.applicationState != .background,
              connectionState != .connecting,
              connectionState != .pairing,
              let endpoint = LastMusicDeckStore.load(),
              let credential = LiteCredentialStore.credential(for: endpoint) else {
            return
        }
        openConnection(to: endpoint, pairingCode: nil, token: credential.token,
                       transportSecret: credential.transportSecret)
    }

    func reconnect() {
        guard let endpoint = LastMusicDeckStore.load() else {
            recordConnectionDiagnostic("再接続できません: 保存済みの接続先がありません")
            errorMessage = "接続先がありません。Mac の接続QRを読み取ってください。"
            return
        }
        guard let credential = LiteCredentialStore.credential(for: endpoint) else {
            recordConnectionDiagnostic("再接続できません: 保存済みの認証情報がありません")
            errorMessage = "もう一度 Mac の接続QRを読み取ってください。"
            return
        }
        automaticReconnectEnabled = true
        reconnectAttempt = 0
        openConnection(to: endpoint, pairingCode: nil, token: credential.token,
                       transportSecret: credential.transportSecret)
    }

    @discardableResult
    func connect(scanned rawValue: String) -> Bool {
        recordConnectionDiagnostic("QRの接続情報を確認")
        switch MusicDeckQRParser.parse(rawValue) {
        case .success(let scannedConnection):
            automaticReconnectEnabled = true
            reconnectAttempt = 0
            let latestApproval = Date.now.addingTimeInterval(60)
            pairingExpiresAt = scannedConnection.expiresAt.map { min($0, latestApproval) }
            if let session = scannedConnection.session {
                pairingSessionID = scannedConnection.pairingSessionID
                pairingCode = Self.makeVerificationCode(
                    macCode: scannedConnection.macCode ?? scannedConnection.pairingCode,
                    sessionID: scannedConnection.pairingSessionID ?? session
                )
                verificationCode = pairingCode
                beginNearbyDiscovery(for: session, pairingCode: pairingCode ?? scannedConnection.pairingCode,
                                     transportSecret: scannedConnection.transportSecret)
            } else if let endpoint = scannedConnection.endpoint {
                pairingSessionID = scannedConnection.pairingSessionID
                pairingCode = Self.makeVerificationCode(
                    macCode: scannedConnection.macCode ?? scannedConnection.pairingCode,
                    sessionID: scannedConnection.pairingSessionID ?? endpoint.key
                )
                verificationCode = pairingCode
                saveCurrentEndpointAsPrevious(beforeConnectingTo: endpoint)
                openConnection(to: endpoint, pairingCode: pairingCode,
                               token: nil, transportSecret: scannedConnection.transportSecret,
                               usesPlainTCP: scannedConnection.usesPlainTCP,
                               usesWindowsTLS: scannedConnection.usesWindowsTLS,
                               certificateFingerprint: scannedConnection.certificateFingerprint)
            } else {
                recordConnectionDiagnostic("QRに接続先情報がありません")
                errorMessage = "接続先情報を読み取れませんでした。Mac 側でQRを表示し直してください。"
                connectionState = .failed
                return false
            }
            return true
        case .failure(let error):
            recordConnectionDiagnostic("QRの読み取り失敗: \(error.localizedDescription)")
            errorMessage = error.localizedDescription
            connectionState = .failed
            return false
        }
    }

    /// QRで切り替えた直前のMacへ、保存済みの認証情報を使って戻ります。
    func connectPreviousMac() {
        guard let previousEndpoint = PreviousMusicDeckStore.load() else {
            recordConnectionDiagnostic("前回のMacに戻れません: 接続先がありません")
            errorMessage = "前回のMacがありません。別のMacの接続QRを読み取ってください。"
            return
        }
        guard let credential = LiteCredentialStore.credential(for: previousEndpoint) else {
            recordConnectionDiagnostic("前回のMacに戻れません: 保存済みの認証情報がありません")
            errorMessage = "前回のMacの認証情報がありません。もう一度そのMacの接続QRを読み取ってください。"
            return
        }

        automaticReconnectEnabled = true
        reconnectAttempt = 0
        saveCurrentEndpointAsPrevious(beforeConnectingTo: previousEndpoint)
        openConnection(to: previousEndpoint, pairingCode: nil, token: credential.token,
                       transportSecret: credential.transportSecret)
    }

    func disconnect() {
        recordConnectionDiagnostic("手動で切断・自動再接続を停止")
        automaticReconnectEnabled = false
        resetTransportMaintenance()
        stopBluetoothConnection()
        attemptedBluetoothFallback = false
        bluetoothFailureMessage = nil
        isTryingNearbyFallback = false
        attemptedNearbyFallback = false
        nearbyInvitation = nil
        nearbySecureChannel = nil
        reconnectTask?.cancel()
        reconnectTask = nil
        connectionTimeoutTask?.cancel()
        connectionTimeoutTask = nil
        authorizationRetryTask?.cancel()
        authorizationRetryTask = nil
        discoveryTimeoutTask?.cancel()
        discoveryTimeoutTask = nil
        connectionGeneration &+= 1
        closeDirectConnection()
        nearbyBrowser.stopBrowsingForPeers()
        nearbySession.disconnect()
        nearbySession.delegate = nil
        nearbySession = makeNearbySession()
        endpoint = nil
        token = nil
        pairingCode = nil
        pairingSessionID = nil
        pairingExpiresAt = nil
        verificationCode = nil
        usesPlainTCP = false
        usesWindowsTLS = false
        certificateFingerprint = nil
        transportSecret = nil
        expectedSession = nil
        nearbyFallbackPeer = nil
        isUsingMultipeer = false
        isCheckingNearbyMac = false
        connectedName = nil
        requestedArtworkKey = nil
        connectionFailureMessage = nil
        connectionState = .disconnected
    }



    func sendCommand(_ command: String, value: Double? = nil, text: String? = nil, target: String? = nil) {
        guard let token, connectionState.isConnected else {
            errorMessage = "Mac との接続が完了していません。"
            return
        }
        let tracksCompletion = !["refresh", "requestLiteAppSlots", "openLiteLauncherCustomizer"].contains(command)
        guard !tracksCompletion || pendingCommand == nil else { return }
        var message = CommandMessage(token: token, command: command, value: value, text: text, target: target)
        if tracksCompletion {
            let requestID = UUID().uuidString
            let expectedIsPlaying = command == "playPause" ? !trackInfo.isPlaying : nil
            // 表示状態を先に更新してから、その操作後の状態を Mac へ送信します。
            pendingCommand = PendingDeckCommand(requestID: requestID, expectedIsPlaying: expectedIsPlaying)
            message.requestID = requestID
            message.isPlaying = expectedIsPlaying
            let timeout = commandTimeout
            commandTimeoutTask = Task { [weak self] in
                try? await Task.sleep(for: timeout)
                guard !Task.isCancelled, let self, self.pendingCommand?.requestID == requestID else { return }
                self.finishPendingCommand()
                self.errorMessage = "Macでの操作完了を確認できませんでした。接続とMacの状態を確認してください。"
            }
        }
        send(message, type: .legacyClientMessage)
    }

    private func finishPendingCommand() {
        commandTimeoutTask?.cancel()
        commandTimeoutTask = nil
        pendingCommand = nil
    }

    /// Hostに保存済みのLite用アプリ起動枠を再送してもらいます。
    func requestLiteAppSlots() {
        sendCommand("requestLiteAppSlots")
    }

    /// HostのLite専用アプリ起動ボタン編集画面を開きます。
    func openLiteLauncherCustomizer() {
        sendCommand("openLiteLauncherCustomizer")
    }

    private func openConnection(
        to endpoint: MusicDeckEndpoint,
        pairingCode: String?,
        token: String?,
        transportSecret: Data,
        usesPlainTCP: Bool = false,
        usesWindowsTLS: Bool = false,
        certificateFingerprint: String? = nil
    ) {
        let selectedPlainTCP = usesPlainTCP || endpoint.usesPlainTCP
        let selectedWindowsTLS = usesWindowsTLS || endpoint.usesWindowsTLS
        let selectedCertificateFingerprint = certificateFingerprint ?? endpoint.certificateFingerprint
        resetTransportMaintenance()
        stopBluetoothConnection()
        attemptedBluetoothFallback = false
        bluetoothFailureMessage = nil
        reconnectTask?.cancel()
        reconnectTask = nil
        connectionTimeoutTask?.cancel()
        connectionTimeoutTask = nil
        connectionGeneration &+= 1
        closeDirectConnection()
        discoveryTimeoutTask?.cancel()
        discoveryTimeoutTask = nil
        nearbyBrowser.stopBrowsingForPeers()
        nearbySession.delegate = nil
        nearbySession.disconnect()
        nearbySession = makeNearbySession()
        isTryingNearbyFallback = false
        attemptedNearbyFallback = false
        nearbyInvitation = nil
        nearbySecureChannel = nil
        expectedSession = nil

        self.endpoint = endpoint
        self.token = token
        self.pairingCode = pairingCode
        if pairingCode == nil { pairingExpiresAt = nil }
        self.transportSecret = transportSecret
        self.usesPlainTCP = selectedPlainTCP
        self.usesWindowsTLS = selectedWindowsTLS
        self.certificateFingerprint = selectedCertificateFingerprint
        self.nearbyFallbackPeer = nil
        self.isUsingMultipeer = false
        self.isCheckingNearbyMac = false
        self.connectedName = endpoint.displayName
        self.errorMessage = nil
        self.connectionFailureMessage = nil
        self.requestedArtworkKey = nil
        self.connectionState = .connecting

        recordConnectionDiagnostic("TCP/TLS接続を試行: \(endpoint.displayName) (\(endpoint.host):\(endpoint.port)) / \(token == nil ? "QRで認証" : "保存済み認証情報を使用")")

        var target = endpoint
        target.usesPlainTCP = selectedPlainTCP
        target.usesWindowsTLS = selectedWindowsTLS
        target.certificateFingerprint = selectedCertificateFingerprint
        startConnectionTimeout(for: connectionGeneration)
        startDirectConnection(to: target, secret: transportSecret)
    }

    private func startDirectConnection(to endpoint: MusicDeckEndpoint, secret: Data) {
        let linkID = UUID()
        directLinkID = linkID
        let connection = directFactory(endpoint, secret)
        connection.onStateChange = { [weak self] state in
            self?.dispatchToMain { [weak self] in
                guard let self, self.directLinkID == linkID else { return }
                if self.directRecoveryEndpoint != nil {
                    if state == .ready { self.authenticateRecoveringDirect() }
                } else {
                    self.handleConnectionState(state)
                }
            }
        }
        connection.onDiagnostic = { [weak self] message in
            self?.dispatchToMain { [weak self] in
                guard let self, self.directLinkID == linkID, self.directRecoveryEndpoint == nil else { return }
                self.recordConnectionDiagnostic(message)
            }
        }
        connection.onMessage = { [weak self] message in
            self?.dispatchToMain { [weak self] in
                guard let self, self.directLinkID == linkID else { return }
                self.lastDirectActivity = .now
                if self.directRecoveryEndpoint != nil {
                    self.handleRecoveringDirectMessage(message)
                } else {
                    self.handleIncomingMessage(message)
                }
            }
        }
        connection.onDisconnect = { [weak self] error in
            self?.dispatchToMain { [weak self] in
                guard let self, self.directLinkID == linkID else { return }
                self.directConnectionLost(error.map { "TCP切断: \($0.localizedDescription)" } ?? "TCP接続が閉じられました")
            }
        }
        self.connection = connection
        connection.start()
    }

    private func closeDirectConnection() {
        directLinkID = nil
        directHeartbeatTask?.cancel()
        directHeartbeatTask = nil
        connection?.cancel()
        connection = nil
    }

    private func directConnectionLost(_ message: String) {
        closeDirectConnection()
        if directRecoveryEndpoint != nil {
            finishDirectRecovery()
            if isUsingBluetooth {
                scheduleTransportRetry()
            } else {
                recoverWithoutLiveConnection()
            }
            return
        }

        recordConnectionDiagnostic(message)
        if pendingCommand != nil {
            finishPendingCommand()
            errorMessage = "切り替え前の操作結果を確認できませんでした。"
        }
        resetTransportRetry()
        if bluetoothConnection != nil {
            isUsingBluetooth = true
            if bluetoothAuthenticated {
                activateBluetooth()
            } else {
                connectionTimeoutTask?.cancel()
                connectionTimeoutTask = nil
                connectionState = bluetoothAuthenticationTimeout == nil ? .connecting : .pairing
            }
            return
        }
        recoverWithoutLiveConnection()
    }

    private func recoverWithoutLiveConnection() {
        if beginBluetoothFallback() || beginNearbyFallback() { return }
        connectionTimeoutTask?.cancel()
        connectionTimeoutTask = nil
        connectionState = .disconnected
        connectionFailureMessage = connectionFailureIncludingBluetooth("Macとの接続が切れました。再接続を試みます。")
        scheduleAutomaticReconnect()
    }

    /// 新形式QRでは、対応する session を広告するMacが見つかるまでTCP接続を開始しない。
    private func beginNearbyDiscovery(for session: String, pairingCode: String, transportSecret: Data) {
        resetTransportMaintenance()
        stopBluetoothConnection()
        attemptedBluetoothFallback = false
        bluetoothFailureMessage = nil
        if connectionState.isConnected, let endpoint {
            PreviousMusicDeckStore.save(endpoint)
            previousMacName = endpoint.displayName
        }

        reconnectTask?.cancel()
        reconnectTask = nil
        connectionTimeoutTask?.cancel()
        connectionTimeoutTask = nil
        discoveryTimeoutTask?.cancel()
        connectionGeneration &+= 1
        closeDirectConnection()
        nearbyBrowser.stopBrowsingForPeers()
        nearbySession.disconnect()
        nearbySession.delegate = nil
        nearbySession = makeNearbySession()

        isTryingNearbyFallback = false
        attemptedNearbyFallback = false
        nearbyInvitation = nil
        nearbySecureChannel = nil
        endpoint = nil
        token = nil
        self.pairingCode = pairingCode
        self.transportSecret = transportSecret
        expectedSession = session
        nearbyFallbackPeer = nil
        isUsingMultipeer = false
        isCheckingNearbyMac = true
        connectedName = nil
        errorMessage = nil
        connectionFailureMessage = nil
        connectionState = .connecting
        recordConnectionDiagnostic("QRに対応する近くのMacを検索（10秒待機）")
        nearbyBrowser.startBrowsingForPeers()
        startDiscoveryTimeout(for: session)
    }

    private func connectionFailureIncludingBluetooth(_ message: String) -> String {
        guard let bluetoothFailureMessage else { return message }
        return message + "\nBluetooth LE: " + bluetoothFailureMessage
    }

    // MARK: - Bluetooth standby and failover

    private func stopBluetoothConnection() {
        bluetoothLinkID = nil
        bluetoothAuthenticationTimeout?.cancel()
        bluetoothAuthenticationTimeout = nil
        bluetoothConnection?.onDisconnect = nil
        bluetoothConnection?.stop()
        bluetoothConnection = nil
        bluetoothAuthenticated = false
        bluetoothEndpoint = nil
        isUsingBluetooth = false
    }

    /// Start BLE after TCP failure, including initial pairing when no token has been issued yet.
    @discardableResult
    private func beginBluetoothFallback() -> Bool {
        guard !attemptedBluetoothFallback, bluetoothConnection == nil,
              let secret = transportSecret, token != nil || pairingCode != nil else { return false }
        attemptedBluetoothFallback = true
        bluetoothFailureMessage = nil
        connectionGeneration &+= 1
        connectionTimeoutTask?.cancel()
        connectionTimeoutTask = nil
        discoveryTimeoutTask?.cancel()
        discoveryTimeoutTask = nil
        closeDirectConnection()
        nearbyBrowser.stopBrowsingForPeers()
        nearbySession.delegate = nil
        nearbySession.disconnect()
        nearbySession = makeNearbySession()
        nearbyFallbackPeer = nil
        nearbySecureChannel = nil
        nearbyInvitation = nil
        expectedSession = nil
        isUsingMultipeer = false
        isTryingNearbyFallback = false
        isCheckingNearbyMac = false
        isUsingBluetooth = true
        connectionState = .connecting
        connectionFailureMessage = nil
        recordConnectionDiagnostic("通常接続に失敗・Bluetooth LEへ切替")
        startBluetoothConnection(secret: secret)
        return true
    }

    private func prepareBluetoothStandby() {
        guard canUseBluetoothStandby, connectionState.isConnected, connection != nil,
              !isUsingBluetooth, bluetoothConnection == nil, token != nil,
              let secret = transportSecret, UIApplication.shared.applicationState != .background else { return }
        resetTransportRetry()
        startBluetoothConnection(secret: secret)
    }

    private var canUseBluetoothStandby: Bool {
        !usesPlainTCP && !usesWindowsTLS
    }

    private func startBluetoothConnection(secret: Data) {
        let linkID = UUID()
        bluetoothLinkID = linkID
        let ble = bluetoothFactory(secret)
        ble.onDiagnostic = { [weak self] message in
            guard let self, self.bluetoothLinkID == linkID, self.isUsingBluetooth else { return }
            self.recordConnectionDiagnostic(message)
        }
        ble.onIdentity = { [weak self] endpoint in
            guard let self, self.bluetoothLinkID == linkID else { return }
            self.bluetoothEndpoint = endpoint
        }
        ble.onReady = { [weak self] in
            guard let self, self.bluetoothLinkID == linkID else { return }
            self.authenticateBluetooth()
        }
        ble.onFrame = { [weak self] frame in
            guard let self, self.bluetoothLinkID == linkID else { return }
            self.handleBluetoothMessage(frame)
        }
        ble.onDisconnect = { [weak self] message in
            guard let self, self.bluetoothLinkID == linkID else { return }
            self.bluetoothConnectionLost(message)
        }
        bluetoothConnection = ble
        ble.start()
    }

    private func authenticateBluetooth() {
        guard let bluetoothConnection else { return }
        if isUsingBluetooth { connectionState = .pairing }
        if pairingCode != nil {
            // Initial pairing can replace this timeout with the QR approval deadline.
            startConnectionTimeout(for: connectionGeneration)
        } else {
            bluetoothAuthenticationTimeout?.cancel()
            bluetoothAuthenticationTimeout = Task { [weak self] in
                try? await Task.sleep(for: .seconds(12))
                guard !Task.isCancelled, let self else { return }
                self.bluetoothConnectionLost("Bluetooth LEの認証がタイムアウトしました。")
            }
        }
        send(HelloPayload(deviceName: deviceName), type: .hello, over: bluetoothConnection.send)
        send(
            AuthRequestPayload(deviceName: deviceName, token: token, pairingCode: pairingCode,
                               pairingSessionID: pairingSessionID, bluetoothStandby: isUsingBluetooth ? nil : true),
            type: .authRequest, over: bluetoothConnection.send
        )
    }

    private func handleBluetoothMessage(_ frame: MusicDeckMessageFrame) {
        if frame.type == .ping {
            bluetoothConnection?.send(Data(), type: .pong)
            return
        }
        if frame.type == .authResult, !bluetoothAuthenticated {
            guard let result = try? decoder.decode(AuthResultPayload.self, from: frame.payload) else {
                bluetoothConnectionLost("Bluetooth LEの認証結果を読み取れませんでした。")
                return
            }
            if pairingCode == nil {
                guard result.success, let token, result.token == nil || result.token == token else {
                    bluetoothConnectionLost("Bluetooth LEの認証に失敗しました。")
                    return
                }
                bluetoothAuthenticationTimeout?.cancel()
                bluetoothAuthenticationTimeout = nil
                bluetoothAuthenticated = true
                resetTransportRetry()
                if isUsingBluetooth { activateBluetooth() }
                else { recordConnectionDiagnostic("Bluetooth LEサブ回線の認証完了") }
                return
            }

            if result.success {
                bluetoothAuthenticated = true
                if endpoint == nil { endpoint = bluetoothEndpoint }
                if let bluetoothEndpoint { connectedName = bluetoothEndpoint.displayName }
            }
            handleAuthentication(result)
            return
        }
        if !bluetoothAuthenticated && frame.type == .error {
            if isUsingBluetooth, pairingCode != nil {
                handleIncomingMessage(.frame(frame))
            } else {
                bluetoothConnectionLost("Bluetooth LEの認証中に通信エラーが発生しました。")
            }
            return
        }
        guard isUsingBluetooth, bluetoothAuthenticated else {
            // A command issued on BLE can finish just after TCP resumes.
            if frame.type == .legacyServerMessage, bluetoothAuthenticated, pendingCommand != nil,
               let result = try? decoder.decode(ServerMessage.self, from: frame.payload),
               result.type == "commandResult", result.requestID == pendingCommand?.requestID {
                handleServerMessage(frame.payload)
                sendCommand("refresh")
            }
            return
        }
        if frame.type != .authResult { handleIncomingMessage(.frame(frame)) }
    }

    private func activateBluetooth() {
        connectionTimeoutTask?.cancel()
        connectionTimeoutTask = nil
        connectionFailureMessage = nil
        connectionState = .connected
        recordConnectionDiagnostic("Bluetooth LEに切替・TCPの復旧を試行")
        if let token, let directHostConnectionID {
            var refresh = CommandMessage(token: token, command: "refresh", value: nil, text: nil, target: nil)
            refresh.replacesDirectConnectionID = directHostConnectionID
            send(refresh, type: .legacyClientMessage)
        } else {
            sendCommand("refresh")
        }
        directHostConnectionID = nil
        syncAfterTransportChange()
        scheduleTransportRetry()
    }

    private func bluetoothConnectionLost(_ message: String) {
        let wasPrimary = isUsingBluetooth
        stopBluetoothConnection()
        bluetoothFailureMessage = message
        if !wasPrimary {
            recordConnectionDiagnostic("Bluetooth LEサブ回線が切断・再確立を試行")
            scheduleTransportRetry()
            return
        }

        resetTransportRetry()
        recordConnectionDiagnostic(message)
        connectionTimeoutTask?.cancel()
        connectionTimeoutTask = nil
        if directRecoveryEndpoint != nil {
            connectionState = .connecting
            return
        }
        recoverWithoutLiveConnection()
    }

    // MARK: - Recovery of the other transport

    private func resetTransportRetry() {
        transportRetryTask?.cancel()
        transportRetryTask = nil
        transportRetryAttempt = 0
    }

    private func resetTransportMaintenance() {
        resetTransportRetry()
        finishDirectRecovery()
        directHostConnectionID = nil
        lastDirectRecovery = nil
        recoveryCandidateIndex = 0
    }

    private func scheduleTransportRetry() {
        guard automaticReconnectEnabled, canUseBluetoothStandby, connectionState.isConnected,
              UIApplication.shared.applicationState != .background, transportRetryTask == nil else { return }
        let recoveringTCP = isUsingBluetooth
        if recoveringTCP {
            guard connection == nil, endpoint != nil || bluetoothEndpoint != nil else { return }
        } else {
            guard connection != nil, bluetoothConnection == nil else { return }
        }
        let backoff = min(transportRetryBaseDelay * pow(2, Double(transportRetryAttempt)), 30)
        let recentlyRecovered = lastDirectRecovery.map { ContinuousClock.now - $0 < .seconds(15) } ?? false
        // A TCP route that dropped again just after recovery should settle before another probe.
        let delay = recoveringTCP && recentlyRecovered ? max(backoff, 5) : backoff
        transportRetryAttempt = min(transportRetryAttempt + 1, 5)
        transportRetryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.transportRetryTask = nil
            guard UIApplication.shared.applicationState != .background,
                  self.connectionState.isConnected,
                  self.isUsingBluetooth == recoveringTCP,
                  let secret = self.transportSecret, self.token != nil else { return }
            if recoveringTCP, self.connection == nil {
                self.startDirectRecovery(secret: secret)
            } else if !recoveringTCP, self.connection != nil, self.bluetoothConnection == nil {
                self.startBluetoothConnection(secret: secret)
            }
        }
    }

    private func startDirectRecovery(secret: Data) {
        var candidates = [endpoint, bluetoothEndpoint].compactMap { $0 }
        if candidates.count > 1, candidates[0].key == candidates[1].key { candidates.removeLast() }
        guard !candidates.isEmpty else { return }
        let target = candidates[recoveryCandidateIndex % candidates.count]
        recoveryCandidateIndex = (recoveryCandidateIndex + 1) % candidates.count
        directRecoveryEndpoint = target
        directRecoveryTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled, let self else { return }
            self.directConnectionLost("TCP再接続がタイムアウト")
        }
        startDirectConnection(to: target, secret: secret)
    }

    private func authenticateRecoveringDirect() {
        guard let connection, let token else { return }
        send(HelloPayload(deviceName: deviceName), type: .hello, over: connection.send)
        send(AuthRequestPayload(deviceName: deviceName, token: token, pairingCode: nil),
             type: .authRequest, over: connection.send)
    }

    private func handleRecoveringDirectMessage(_ message: DirectIncomingMessage) {
        guard case .frame(let frame) = message else { return }
        switch frame.type {
        case .authResult:
            guard let result = try? decoder.decode(AuthResultPayload.self, from: frame.payload),
                  result.success, let token, result.token == nil || result.token == token else {
                directConnectionLost("TCPの再認証に失敗")
                return
            }
            directRecoveryAuthentication = result
            connection?.send(Data(), type: .ping)
        case .pong:
            guard let result = directRecoveryAuthentication,
                  let recoveredEndpoint = directRecoveryEndpoint, let token else { return }
            finishDirectRecovery()
            resetTransportRetry()
            recoveryCandidateIndex = 0
            lastDirectRecovery = .now
            directHostConnectionID = result.connectionID
            attemptedBluetoothFallback = false
            attemptedNearbyFallback = false
            endpoint = recoveredEndpoint
            isUsingBluetooth = false
            completeAuthentication(with: token)
            recordConnectionDiagnostic("TCP/TLSが復旧・切替完了")
        case .ping:
            connection?.send(Data(), type: .pong)
        case .error:
            directConnectionLost("TCPの再接続に失敗")
        default:
            break
        }
    }

    private func finishDirectRecovery() {
        directRecoveryTimeout?.cancel()
        directRecoveryTimeout = nil
        directRecoveryEndpoint = nil
        directRecoveryAuthentication = nil
    }

    private func startDirectHeartbeat() {
        directHeartbeatTask?.cancel()
        guard canUseBluetoothStandby, let linkID = directLinkID else { return }
        lastDirectActivity = .now
        connection?.send(Data(), type: .ping)
        directHeartbeatTask = Task { [weak self] in
            var lastTick = ContinuousClock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, let self, self.directLinkID == linkID else { return }
                let now = ContinuousClock.now
                let timerWasSuspended = now - lastTick >= .seconds(8)
                lastTick = now
                if UIApplication.shared.applicationState == .background || timerWasSuspended {
                    self.lastDirectActivity = now
                }
                guard UIApplication.shared.applicationState != .background else { continue }
                if now - self.lastDirectActivity >= .seconds(10) {
                    self.directConnectionLost("TCPの応答が途絶えました")
                    return
                }
                self.connection?.send(Data(), type: .ping)
            }
        }
    }

    private func syncAfterTransportChange() {
        stopIconUpgrades()
        stopArtworkRequests()
        requestLiteAppSlots()
        requestArtworkIfNeeded()
    }

    /// TCP stays the first choice. Retry over the PSK-authenticated peer-to-peer route only once per attempt.
    @discardableResult
    private func beginNearbyFallback() -> Bool {
        guard !isUsingMultipeer, !attemptedNearbyFallback,
              let secret = transportSecret, token != nil || pairingCode != nil else { return false }
        resetTransportMaintenance()
        stopBluetoothConnection()
        attemptedNearbyFallback = true
        isTryingNearbyFallback = true
        connectionGeneration &+= 1
        connectionTimeoutTask?.cancel()
        connectionTimeoutTask = nil
        discoveryTimeoutTask?.cancel()
        closeDirectConnection()
        nearbySession.delegate = nil
        nearbySession.disconnect()
        nearbySession = makeNearbySession()
        nearbySecureChannel = nil
        nearbyInvitation = nil
        nearbyFallbackPeer = nil
        nearbyBrowser.stopBrowsingForPeers()
        let sessionID = MusicDeckTransportSecurity.discoveryID(for: secret)
        expectedSession = sessionID
        isCheckingNearbyMac = true
        connectionState = .connecting
        connectionFailureMessage = nil
        recordConnectionDiagnostic("通常接続・BLE接続に失敗、端末間Wi-Fiで同じMacを検索")
        nearbyBrowser.startBrowsingForPeers()
        startDiscoveryTimeout(for: sessionID)
        return true
    }

    private func inviteNearbyPeer(_ peer: MCPeerID) {
        guard let secret = transportSecret else { return }
        let invitation = MusicDeckNearbySecurity.Invitation()
        guard let context = try? MusicDeckNearbySecurity.sealInvitation(invitation, secret: secret) else {
            failAuthentication("近距離接続の認証情報を作成できませんでした。")
            return
        }
        nearbyInvitation = invitation
        nearbyFallbackPeer = peer
        isUsingMultipeer = true
        isTryingNearbyFallback = false
        connectionState = .connecting
        recordConnectionDiagnostic("近距離接続を試行: \(peer.displayName)（端末間Wi-Fiなど）")
        nearbyBrowser.invitePeer(peer, to: nearbySession, withContext: context, timeout: 12)
        startConnectionTimeout(for: connectionGeneration)
    }

    private func startDiscoveryTimeout(for session: String) {
        discoveryTimeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled, let self,
                  self.expectedSession == session,
                  self.isCheckingNearbyMac else {
                return
            }

            if !self.isTryingNearbyFallback, self.beginBluetoothFallback() { return }
            self.recordConnectionDiagnostic(self.isTryingNearbyFallback ? "代替経路のMac検索がタイムアウト（10秒）" : "近くのMacの検索がタイムアウト（10秒）")
            self.nearbyBrowser.stopBrowsingForPeers()
            self.isCheckingNearbyMac = false
            self.expectedSession = nil
            self.pairingCode = nil
            self.connectionState = .failed
            self.connectionFailureMessage = self.connectionFailureIncludingBluetooth(self.isTryingNearbyFallback
                ? "端末間Wi-Fiで接続できるMacが見つかりません。Mac版を更新し、両方のWi-Fiをオンにして近づけてください。"
                : "このQRに対応するMacが見つかりません。Mac側でQRを表示したまま、近くにあることを確認してください。")
            self.discoveryTimeoutTask = nil
            self.scheduleAutomaticReconnect()
        }
    }

    private func saveCurrentEndpointAsPrevious(beforeConnectingTo nextEndpoint: MusicDeckEndpoint) {
        guard connectionState.isConnected,
              let endpoint,
              endpoint.key != nextEndpoint.key else {
            return
        }

        PreviousMusicDeckStore.save(endpoint)
        previousMacName = endpoint.displayName
    }

    private nonisolated func dispatchToMain(_ action: @escaping @MainActor () -> Void) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated { action() }
        }
    }

    private func handleConnectionState(_ state: DirectConnectionState) {
        guard state == .ready, connectionState != .connected else { return }
        connectionState = .pairing
        recordConnectionDiagnostic("TCP/TLS接続完了・helloと認証要求を送信、認証結果を待機")
        send(HelloPayload(deviceName: deviceName), type: .hello)
        send(
            AuthRequestPayload(deviceName: deviceName, token: token, pairingCode: pairingCode, pairingSessionID: pairingSessionID),
            type: .authRequest
        )
    }

    /// QRに含まれるMac側3桁と、端末固有IDから得たiPhone側3桁を結合します。
    private static func makeVerificationCode(macCode: String?, sessionID: String) -> String? {
        guard let macCode, macCode.count == 3, macCode.allSatisfy(\.isNumber) else { return nil }
        let identifier = UIDevice.current.identifierForVendor?.uuidString ?? "unknown-device"
        let digest = SHA256.hash(data: Data("musicdeck-auth-v1|\(sessionID)|\(identifier)".utf8))
        let value = digest.prefix(4).reduce(0) { ($0 << 8) | UInt32($1) } % 1000
        return macCode + String(format: "%03d", value)
    }

    private var deviceName: String {
        let name = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "iPhone" : name
    }

    private func send<Payload: Encodable>(_ payload: Payload, type: MusicDeckMessageType) {
        do {
            let data = try encoder.encode(payload)
            if isUsingBluetooth {
                bluetoothConnection?.send(data, type: type)
            } else if isUsingMultipeer, !nearbySession.connectedPeers.isEmpty {
                guard let channel = nearbySecureChannel, let peer = nearbyFallbackPeer else { return }
                try nearbySession.send(channel.seal(data), toPeers: [peer], with: .reliable)
            } else {
                connection?.send(data, type: type)
            }
        } catch {
            finishPendingCommand()
            errorMessage = error.localizedDescription
        }
    }

    private func send<Payload: Encodable>(
        _ payload: Payload, type: MusicDeckMessageType, over transport: (Data, MusicDeckMessageType) -> Void
    ) {
        guard let data = try? encoder.encode(payload) else { return }
        transport(data, type)
    }

    private func handleIncomingMessage(_ message: DirectIncomingMessage) {
        switch message {
        case .legacyJSON(let data):
            handleServerMessage(data)
        case .frame(let frame):
            switch frame.type {
            case .authResult:
                guard let result = try? decoder.decode(AuthResultPayload.self, from: frame.payload) else {
                    failAuthentication("Mac からの認証結果を読み取れませんでした。")
                    return
                }
                if result.success { directHostConnectionID = result.connectionID }
                handleAuthentication(result)
            case .legacyServerMessage:
                handleServerMessage(frame.payload)
            case .artworkData:
                handleArtworkData(frame.payload)
            case .ping:
                if isUsingBluetooth { bluetoothConnection?.send(Data(), type: .pong) }
                else { connection?.send(Data(), type: .pong) }
            case .error:
                let payload = try? decoder.decode(ProtocolErrorPayload.self, from: frame.payload)
                let message = payload?.message ?? payload?.error ?? "Mac との通信でエラーが発生しました。"
                if payload?.code == "artwork_unavailable" {
                    scheduleArtworkRetry(after: artworkRetryDelay)
                    return
                }
                if connectionState == .pairing { failAuthentication(message) } else {
                    finishPendingCommand()
                    errorMessage = message
                }
            default:
                break
            }
        }
    }

    private func handleAuthentication(_ result: AuthResultPayload) {
        guard result.success else {
            if result.code == "approval_required", waitForPairingApproval() { return }
            failAuthentication(result.message ?? result.error ?? "認証に失敗しました。")
            return
        }
        guard let resolvedToken = result.token ?? token else {
            failAuthentication("Mac から接続トークンを受け取れませんでした。")
            return
        }

        completeAuthentication(with: resolvedToken)
    }

    private func waitForPairingApproval() -> Bool {
        guard let pairingCode, connectionState == .pairing else { return false }
        let generation = connectionGeneration
        let expiredMessage = "接続QRの有効期限が切れました。Macの接続QRを読み直してください。"
        if let pairingExpiresAt {
            let remaining = pairingExpiresAt.timeIntervalSinceNow
            guard remaining.isFinite, remaining > 0 else {
                failAuthentication(expiredMessage)
                return true
            }

            // Macで許可を待っている間は、接続確立のタイムアウトをQRの期限に置き換える。
            connectionTimeoutTask?.cancel()
            connectionTimeoutTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(remaining))
                guard let self, !Task.isCancelled, self.connectionGeneration == generation,
                      self.connectionState == .pairing else { return }
                self.failAuthentication(expiredMessage)
            }
        }

        authorizationRetryTask?.cancel()
        authorizationRetryTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard let self, !Task.isCancelled, self.connectionGeneration == generation,
                  self.connectionState == .pairing else { return }
            if self.isUsingMultipeer {
                self.send(
                    LiteNearbyAuthRequest(clientName: self.deviceName, token: self.token,
                                          pairingCode: pairingCode, pairingSessionID: self.pairingSessionID),
                    type: .legacyClientMessage
                )
            } else {
                self.send(
                    AuthRequestPayload(deviceName: self.deviceName, token: self.token,
                                       pairingCode: pairingCode, pairingSessionID: self.pairingSessionID),
                    type: .authRequest
                )
            }
        }
        return true
    }

    private func completeAuthentication(with resolvedToken: String) {
        authorizationRetryTask?.cancel()
        authorizationRetryTask = nil
        token = resolvedToken
        pairingCode = nil
        pairingExpiresAt = nil
        expectedSession = nil
        if !isUsingMultipeer {
            nearbyFallbackPeer = nil
        }
        if let endpoint, let transportSecret {
            do {
                try LiteCredentialStore.save(token: resolvedToken, transportSecret: transportSecret,
                                             for: endpoint)
                LastMusicDeckStore.save(endpoint)
                hasSavedMac = true
            } catch {
                errorMessage = "再接続情報を保存できませんでした。次回はQRを読み直してください。"
            }
        }
        reconnectAttempt = 0
        reconnectTask?.cancel()
        reconnectTask = nil
        connectionTimeoutTask?.cancel()
        connectionTimeoutTask = nil
        discoveryTimeoutTask?.cancel()
        discoveryTimeoutTask = nil
        isCheckingNearbyMac = false
        connectionState = .connected
        let transportName = isUsingBluetooth ? "Bluetooth LE" : (isUsingMultipeer ? "近距離通信" : "TCP/TLS")
        recordConnectionDiagnostic("認証成功・\(transportName)で接続完了、再生情報を要求")
        connectionFailureMessage = nil
        sendCommand("refresh")
        syncAfterTransportChange()
        if isUsingBluetooth {
            scheduleTransportRetry()
        } else if connection != nil {
            startDirectHeartbeat()
            prepareBluetoothStandby()
        }
    }

    private func failAuthentication(_ message: String) {
        resetTransportMaintenance()
        stopBluetoothConnection()
        recordConnectionDiagnostic("認証失敗: \(message)")
        authorizationRetryTask?.cancel()
        authorizationRetryTask = nil
        pairingExpiresAt = nil
        verificationCode = nil
        connectionTimeoutTask?.cancel()
        connectionTimeoutTask = nil
        if let endpoint { LiteCredentialStore.deleteToken(for: endpoint) }
        token = nil
        pairingCode = nil
        connectionGeneration &+= 1
        closeDirectConnection()
        nearbySession.disconnect()
        isUsingMultipeer = false
        nearbyFallbackPeer = nil
        connectionState = .failed
        errorMessage = message
    }

    private func startConnectionTimeout(for generation: UInt64) {
        connectionTimeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(12))
            guard !Task.isCancelled, let self,
                  self.connectionGeneration == generation,
                  self.connectionState == .connecting || self.connectionState == .pairing else {
                return
            }

            self.recordConnectionDiagnostic("接続・認証がタイムアウト（12秒）")
            if self.isUsingBluetooth { self.bluetoothFailureMessage = "Bluetooth LEの認証がタイムアウトしました。MacのQRを読み直してください。" }
            if self.beginBluetoothFallback() || self.beginNearbyFallback() { return }
            self.stopBluetoothConnection()
            self.connectionGeneration &+= 1
            self.closeDirectConnection()
            self.nearbySession.delegate = nil
            self.nearbySession.disconnect()
            self.nearbySession = self.makeNearbySession()
            self.nearbyFallbackPeer = nil
            self.nearbySecureChannel = nil
            self.nearbyInvitation = nil
            self.isUsingMultipeer = false
            self.connectionState = .failed
            self.connectionFailureMessage = self.connectionFailureIncludingBluetooth("通常接続・Bluetooth LE・近距離接続を完了できませんでした。Mac版を更新し、端末を近づけてください。")
            self.connectionTimeoutTask = nil
            self.scheduleAutomaticReconnect()
        }
    }

    private func scheduleAutomaticReconnect() {
        guard automaticReconnectEnabled,
              UIApplication.shared.applicationState != .background,
              reconnectTask == nil,
              connectionState != .connected,
              pairingCode == nil,
              token != nil,
              let endpoint = LastMusicDeckStore.load(),
              let credential = LiteCredentialStore.credential(for: endpoint) else {
            return
        }

        let delay = min(pow(2, Double(reconnectAttempt)), 30)
        reconnectAttempt += 1
        recordConnectionDiagnostic("自動再接続 #\(reconnectAttempt) を\(Int(delay))秒後に予定")
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.reconnectTask = nil
            guard self.automaticReconnectEnabled,
                  UIApplication.shared.applicationState != .background,
                  self.connectionState != .connected,
                  self.connectionState != .connecting,
                  self.connectionState != .pairing else {
                return
            }
            self.openConnection(to: endpoint, pairingCode: nil, token: credential.token,
                                transportSecret: credential.transportSecret)
        }
    }

    private func handleServerMessage(_ data: Data) {
        guard let server = try? decoder.decode(ServerMessage.self, from: data) else { return }
        switch server.type {
        case "pairingSuccess":
            guard connectionState == .pairing else { return }
            guard let token = server.token, !token.isEmpty else {
                failAuthentication("Mac から接続トークンを受け取れませんでした。")
                return
            }
            completeAuthentication(with: token)
        case "commandResult":
            guard let requestID = server.requestID, pendingCommand?.requestID == requestID else { return }
            if let incoming = server.track { applyTrack(incoming) }
            finishPendingCommand()
            if server.success != true { errorMessage = server.message ?? "Macで操作を実行できませんでした。" }
        case "nowPlaying":
            guard let incoming = server.track else { return }
            applyTrack(incoming)
        case "artworkData":
            applyArtwork(
                server.artworkBase64 ?? server.track?.artworkBase64,
                title: server.title ?? server.track?.title,
                artist: server.artist ?? server.track?.artist,
                album: server.album ?? server.track?.album
            )
        case "liteAppSlots":
            stopIconUpgrades()
            liteAppSlots = iconUpgrades.update(server.slots ?? [])
            if server.supportsIconUpgrade == true { startIconUpgrades() }
        case "liteAppIcon":
            guard let pending = pendingIconUpgrade, server.requestID == pending.id,
                  let slot = server.appSlot, slot.slot == pending.source.slot,
                  slot.target == pending.source.target, slot.title == pending.source.title else { return }
            if let image = slot.iconDataBase64, let data = Data(base64Encoded: image),
               let decoded = UIImage(data: data), let cgImage = decoded.cgImage,
               max(cgImage.width, cgImage.height) > iconPixelDimension(pending.source.iconDataBase64) {
                liteAppSlots = iconUpgrades.accept(image, for: pending.source)
            }
            pendingIconUpgrade = nil
        case "error":
            if isUsingMultipeer, server.code == "approval_required", waitForPairingApproval() { return }
            if server.code == "artwork_unavailable" {
                scheduleArtworkRetry(after: artworkRetryDelay)
                return
            }
            let message = server.message ?? "Mac 側でエラーが発生しました。"
            if connectionState == .pairing { failAuthentication(message) } else {
                finishPendingCommand()
                errorMessage = message
            }
        default:
            break
        }
    }


    private func stopIconUpgrades() {
        iconUpgradeTask?.cancel()
        iconUpgradeTask = nil
        pendingIconUpgrade = nil
    }

    private func iconPixelDimension(_ base64: String?) -> Int {
        guard let base64, let data = Data(base64Encoded: base64),
              let image = UIImage(data: data)?.cgImage else { return 0 }
        return max(image.width, image.height)
    }

    private func startIconUpgrades() {
        guard connectionState.isConnected else { return }
        let delay = iconUpgradeDelay
        let timeout = iconUpgradeTimeout
        iconUpgradeTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            while !Task.isCancelled {
                guard let self, self.connectionState.isConnected, let token = self.token else { return }
                if self.pendingCommand != nil || self.artworkRetryTask != nil {
                    try? await Task.sleep(for: .milliseconds(250))
                    continue
                }
                guard let source = self.iconUpgrades.nextRequest(where: { self.iconPixelDimension($0.iconDataBase64) < 192 }) else {
                    self.iconUpgradeTask = nil
                    return
                }
                let id = UUID().uuidString
                self.pendingIconUpgrade = (id, source)
                var request = CommandMessage(token: token, command: "requestLiteAppIcon",
                                             value: Double(source.slot), text: nil, target: source.target)
                request.requestID = id
                self.send(request, type: .legacyClientMessage)
                let deadline = ContinuousClock.now.advanced(by: timeout)
                while !Task.isCancelled, self.pendingIconUpgrade?.id == id, ContinuousClock.now < deadline {
                    try? await Task.sleep(for: .milliseconds(250))
                }
                guard !Task.isCancelled else { return }
                self.pendingIconUpgrade = nil
                try? await Task.sleep(for: delay)
            }
        }
    }

    private func applyTrack(_ incoming: TrackInfo) {
        let sameTrack = trackKey(incoming) == trackKey(trackInfo)
        if !sameTrack { stopArtworkRequests() }
        let preservedArtwork = sameTrack ? trackInfo.artworkBase64 : nil
        trackInfo = TrackInfo(
            title: incoming.title,
            artist: incoming.artist,
            album: incoming.album,
            duration: incoming.duration,
            position: incoming.position,
            isPlaying: incoming.isPlaying,
            volume: incoming.volume,
            brightness: incoming.brightness,
            shuffleEnabled: incoming.shuffleEnabled,
            repeatMode: incoming.repeatMode,
            artworkBase64: validArtwork(incoming.artworkBase64) ?? preservedArtwork
        ).sanitized()
        if trackInfo.artworkBase64 != nil { stopArtworkRequests() }
        requestArtworkIfNeeded()
    }

    private func stopArtworkRequests() {
        artworkRetryTask?.cancel()
        artworkRetryTask = nil
        requestedArtworkKey = nil
        artworkRequestAttempts = 0
    }

    private func requestArtworkIfNeeded() {
        guard let token, connectionState.isConnected, trackInfo.artworkBase64 == nil,
              trackInfo.title != TrackInfo.empty.title else { return }
        let key = trackKey(trackInfo)
        if key != requestedArtworkKey {
            stopArtworkRequests()
            requestedArtworkKey = key
        }
        // 定期的な曲情報の受信では重複送信せず、失敗・応答待ちタイムアウト時だけ再要求します。
        guard artworkRetryTask == nil, artworkRequestAttempts < 4 else { return }
        artworkRequestAttempts += 1
        send(
            ArtworkRequestPayload(token: token, title: trackInfo.title, artist: trackInfo.artist, album: trackInfo.album),
            type: .artworkRequest
        )
        scheduleArtworkRetry(after: artworkResponseTimeout)
    }

    private func scheduleArtworkRetry(after delay: Duration) {
        guard connectionState.isConnected, trackInfo.artworkBase64 == nil,
              let key = requestedArtworkKey, key == trackKey(trackInfo) else { return }
        artworkRetryTask?.cancel()
        artworkRetryTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, self.connectionState.isConnected,
                  self.requestedArtworkKey == key, self.trackKey(self.trackInfo) == key,
                  self.trackInfo.artworkBase64 == nil else { return }
            self.artworkRetryTask = nil
            self.requestArtworkIfNeeded()
        }
    }

    private func validArtwork(_ artwork: String?) -> String? {
        guard let artwork, let data = Data(base64Encoded: artwork), UIImage(data: data) != nil else { return nil }
        return artwork
    }

    private func handleArtworkData(_ data: Data) {
        if let payload = try? decoder.decode(ArtworkDataPayload.self, from: data) {
            applyArtwork(payload.artworkBase64, title: payload.title, artist: payload.artist, album: payload.album)
        } else {
            applyArtwork(data.base64EncodedString(), title: nil, artist: nil, album: nil)
        }
    }

    private func applyArtwork(_ artwork: String?, title: String?, artist: String?, album: String?) {
        if let title, !title.isEmpty, title != trackInfo.title { return }
        if let artist, !artist.isEmpty, artist != trackInfo.artist { return }
        if let album, !album.isEmpty, album != trackInfo.album { return }
        guard let artwork = validArtwork(artwork) else { return }
        trackInfo = trackInfo.replacingArtwork(artwork)
        stopArtworkRequests()
    }

    private func trackKey(_ track: TrackInfo) -> String {
        [track.title, track.artist, track.album]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .joined(separator: "\u{1F}")
    }
}

// MARK: - Session-scoped nearby discovery

extension DeckInteractor: MCNearbyServiceBrowserDelegate {
    nonisolated func browser(
        _ browser: MCNearbyServiceBrowser,
        foundPeer peerID: MCPeerID,
        withDiscoveryInfo info: [String: String]?
    ) {
        dispatchToMain {
            guard let expectedSession = self.expectedSession,
                  let advertisement = MusicDeckNearbyAdvertisement.matching(
                    session: expectedSession,
                    discoveryInfo: info
                  ) else {
                return
            }

            self.recordConnectionDiagnostic("QRに一致するMacを発見: \(peerID.displayName)")
            self.discoveryTimeoutTask?.cancel()
            self.discoveryTimeoutTask = nil
            self.nearbyBrowser.stopBrowsingForPeers()
            self.expectedSession = nil
            self.isCheckingNearbyMac = false
            self.connectedName = peerID.displayName

            if self.isTryingNearbyFallback {
                guard advertisement.supportsSecureNearby else {
                    self.connectionState = .failed
                    self.connectionFailureMessage = self.connectionFailureIncludingBluetooth("Mac版を更新すると、端末間Wi-Fiで接続できます。")
                    self.recordConnectionDiagnostic("Macが安全な近距離通信に未対応")
                    self.scheduleAutomaticReconnect()
                    return
                }
                if let host = advertisement.host, let port = advertisement.port {
                    self.endpoint = MusicDeckEndpoint(host: host, port: port, displayName: peerID.displayName)
                }
                self.inviteNearbyPeer(peerID)
                return
            }

            if let host = advertisement.host,
               let port = advertisement.port,
               let transportSecret = self.transportSecret,
               let pairingCode = self.pairingCode {
                let endpoint = MusicDeckEndpoint(
                    host: host,
                    port: port,
                    displayName: peerID.displayName
                )
                self.openConnection(
                    to: endpoint,
                    pairingCode: pairingCode,
                    token: nil,
                    transportSecret: transportSecret
                )
            } else {
                if self.beginBluetoothFallback() { return }
                self.connectionState = .failed
                self.recordConnectionDiagnostic("Macを発見したが、安全な接続先情報が不足")
                self.connectionFailureMessage = "Macの安全な接続先を取得できませんでした。Mac版を更新してください。"
            }
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {}

    nonisolated func browser(
        _ browser: MCNearbyServiceBrowser,
        didNotStartBrowsingForPeers error: any Error
    ) {
        dispatchToMain {
            guard self.isCheckingNearbyMac else { return }
            if !self.isTryingNearbyFallback, self.beginBluetoothFallback() { return }
            self.recordConnectionDiagnostic("近くのMacの検索開始に失敗: \(error.localizedDescription)")
            self.discoveryTimeoutTask?.cancel()
            self.discoveryTimeoutTask = nil
            self.isCheckingNearbyMac = false
            self.expectedSession = nil
            self.pairingCode = nil
            self.connectionState = .failed
            self.connectionFailureMessage = self.connectionFailureIncludingBluetooth("近くのMacを確認できませんでした。設定でローカルネットワークへのアクセスを許可してください。")
            self.scheduleAutomaticReconnect()
        }
    }
}

extension DeckInteractor: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        dispatchToMain {
            guard session === self.nearbySession,
                  peerID == self.nearbyFallbackPeer else {
                return
            }

            switch state {
            case .connecting:
                self.recordConnectionDiagnostic("近距離接続を試行中")
                self.connectionState = .connecting
            case .connected:
                self.connectionState = .pairing
                self.recordConnectionDiagnostic("近距離接続完了・Macの暗号化チャレンジを待機")
            case .notConnected:
                guard self.connectionState != .failed else { return }
                self.recordConnectionDiagnostic("近距離接続に失敗・切断")
                self.connectionTimeoutTask?.cancel()
                self.connectionTimeoutTask = nil
                self.isUsingMultipeer = false
                self.connectionState = .failed
                self.connectionFailureMessage = self.connectionFailureIncludingBluetooth("端末間Wi-Fiに接続できませんでした。MacとiPhoneを近づけ、両方のWi-Fiをオンにしてください。")
                self.scheduleAutomaticReconnect()
            @unknown default:
                self.connectionState = .failed
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        dispatchToMain {
            guard session === self.nearbySession,
                  peerID == self.nearbyFallbackPeer else {
                return
            }

            guard let secret = self.transportSecret else { return }
            if self.nearbySecureChannel == nil {
                guard let invitation = self.nearbyInvitation,
                      let welcome = try? MusicDeckNearbySecurity.openWelcome(data, secret: secret, clientNonce: invitation.clientNonce) else {
                    self.failAuthentication("近距離接続先の安全性を確認できませんでした。")
                    return
                }
                self.nearbySecureChannel = MusicDeckNearbySecurity.Channel(secret: secret, welcome: welcome, isHost: false)
                self.recordConnectionDiagnostic("MacのPSKを検証・暗号化した認証要求を送信")
                self.send(LiteNearbyAuthRequest(clientName: self.deviceName, token: self.token, pairingCode: self.pairingCode, pairingSessionID: self.pairingSessionID), type: .legacyClientMessage)
                return
            }
            guard let plaintext = try? self.nearbySecureChannel?.open(data) else {
                self.failAuthentication("近距離通信の暗号化メッセージを検証できませんでした。")
                return
            }
            self.handleServerMessage(plaintext)
        }
    }

    nonisolated func session(
        _ session: MCSession,
        didReceive stream: InputStream,
        withName streamName: String,
        fromPeer peerID: MCPeerID
    ) {}

    nonisolated func session(
        _ session: MCSession,
        didStartReceivingResourceWithName resourceName: String,
        fromPeer peerID: MCPeerID,
        with progress: Progress
    ) {}

    nonisolated func session(
        _ session: MCSession,
        didFinishReceivingResourceWithName resourceName: String,
        fromPeer peerID: MCPeerID,
        at localURL: URL?,
        withError error: (any Error)?
    ) {}
}

extension DeckInteractor {
    /// Xcode Canvas専用の表示データ。ネットワーク接続や保存済み設定は変更しない。
    static func preview() -> DeckInteractor {
        let client = DeckInteractor()
        client.connectionState = .connected
        client.connectedName = "Studio Mac"
        client.trackInfo = TrackInfo(
            title: "After Hours",
            artist: "The Midnight",
            album: "Monsters",
            duration: 245,
            position: 96,
            isPlaying: true,
            volume: 62,
            brightness: nil,
            shuffleEnabled: true,
            repeatMode: "all",
            artworkBase64: nil
        )
        client.token = "canvas-preview"
        return client
    }
}
