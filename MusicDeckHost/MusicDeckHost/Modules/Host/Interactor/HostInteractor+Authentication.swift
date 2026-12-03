import AppKit
import Foundation
import Combine
import OSLog
import ApplicationServices
@preconcurrency import MultipeerConnectivity
@preconcurrency import Network

extension HostInteractor {
    // MARK: - Peer identity and authorization

    func makeConnectionID(
        deviceIdentity: String,
        transport: TransportKind
    ) -> ClientConnectionID {
        nextConnectionGeneration &+= 1
        return ClientConnectionID(
            deviceIdentity: deviceIdentity,
            transport: transport,
            generation: nextConnectionGeneration
        )
    }

    func deviceIdentity(for token: String) -> String? {
        pairingManager.device(for: token)?.id.uuidString
    }

    func activateConnectionOwnership(_ connectionID: ClientConnectionID) {
        if let change = connectionOwnership.activate(connectionID) {
            logPrimaryTransportChange(change)
        }
    }

    func removeConnectionOwnership(_ connectionID: ClientConnectionID) {
        let result = connectionOwnership.remove(connectionID)
        guard result.removed else {
            commLog(
                "stale generation callback ignored: transport=\(connectionID.transport.rawValue), " +
                "generation=\(connectionID.generation)"
            )
            return
        }
        if let change = result.primaryChange {
            logPrimaryTransportChange(change)
        }
    }

    private func logPrimaryTransportChange(_ change: PrimaryTransportChange) {
        let previous = change.previous?.rawValue ?? "none"
        let current = change.current?.rawValue ?? "none"
        commLog(
            "primary transport changed: device=\(change.deviceIdentity), " +
            "\(previous) -> \(current)"
        )
    }

    /// いずれかの接続方式で認証済みクライアントが存在するかを返します。
    var hasConnectedClients: Bool {
        !authenticatedMultipeerPeers.isEmpty
            || directConnections.values.contains(where: \.isAuthenticated)
            || !authenticatedBluetoothPeers.isEmpty
    }

    /// 認証済み peer を端末ごとの primary transport に絞って UI へ反映します。
    func refreshConnectedPeers() {
        var entries: [(peer: MCPeerID, summary: ConnectedDeviceSummary)] = directPeerIDs.compactMap { element in
            let (id, peer) = element
            guard directConnections[id]?.isAuthenticated == true,
                  let connectionID = directConnectionIdentifiers[id],
                  connectionOwnership.isPrimary(connectionID) else {
                return nil
            }
            return (
                peer,
                ConnectedDeviceSummary(
                    deviceIdentity: connectionID.deviceIdentity,
                    displayName: peer.displayName,
                    transport: .directTCP
                )
            )
        }
        entries += authenticatedMultipeerPeers.compactMap { peer in
            guard let connectionID = multipeerConnectionIdentifiersByPeerName[peer.displayName] else {
                return nil
            }
            guard connectionOwnership.isPrimary(connectionID) else { return nil }
            return (
                peer,
                ConnectedDeviceSummary(
                    deviceIdentity: connectionID.deviceIdentity,
                    displayName: peer.displayName,
                    transport: .multipeer
                )
            )
        }
        entries += bluetoothPeerIDs.compactMap { clientID, peer in
            guard bluetoothAuthenticatedTokensByPeerName[peer.displayName] != nil,
                  let connectionID = bluetoothConnectionIdentifiersByClientID[clientID],
                  connectionOwnership.isPrimary(connectionID) else {
                return nil
            }
            return (
                peer,
                ConnectedDeviceSummary(
                    deviceIdentity: connectionID.deviceIdentity,
                    displayName: peer.displayName,
                    transport: .bluetoothLE
                )
            )
        }

        entries.sort {
            if $0.summary.displayName == $1.summary.displayName {
                return $0.summary.deviceIdentity < $1.summary.deviceIdentity
            }
            return $0.summary.displayName.localizedCaseInsensitiveCompare($1.summary.displayName) == .orderedAscending
        }
        var seenDeviceIdentities = Set<String>()
        entries = entries.filter { seenDeviceIdentities.insert($0.summary.deviceIdentity).inserted }
        connectedPeers = entries.map(\.peer)
        connectedDevices = entries.map(\.summary)
    }

    /// 疑似 peer から対応する直接 TCP 接続を探します。
    func directConnection(matching peer: MCPeerID) -> DirectHostConnection? {
        guard let id = directConnectionID(matching: peer) else { return nil }
        return directConnections[id]
    }

    /// Multipeer セッション上で認証済みとして扱える peer だけを返します。
    var authenticatedMultipeerPeers: [MCPeerID] {
        session.connectedPeers.filter { authenticatedMultipeerPeerNames.contains($0.displayName) }
    }

    /// Bluetooth LE 上で認証済みとして扱える peer だけを返します。
    var authenticatedBluetoothPeers: [MCPeerID] {
        bluetoothPeerIDs.compactMap { clientID, peer in
            guard bluetoothAuthenticatedTokensByPeerName[peer.displayName] != nil,
                  let connectionID = bluetoothConnectionIdentifiersByClientID[clientID],
                  connectionOwnership.isPrimary(connectionID) else {
                return nil
            }
            return peer
        }
    }

    /// 直接 TCP の疑似 peer と接続 ID の対応を探します。
    func directConnectionID(matching peer: MCPeerID) -> String? {
        directPeerIDs.first(where: { _, directPeer in
            directPeer == peer
        })?.key
    }

    /// 接続方式をまたいで、peer に紐づく認証トークンを取得します。
    func authenticatedToken(for peer: MCPeerID) -> String? {
        if let directConnection = directConnection(matching: peer) {
            return directConnection.authenticatedToken
        }
        if let token = bluetoothAuthenticatedTokensByPeerName[peer.displayName] {
            return token
        }
        return authenticatedMultipeerTokensByPeerName[peer.displayName]
    }

    /// 認証済み iOS が互換性を判定できるよう、現在の Mac アプリ版を共通 JSON で通知します。
    func sendMacVersion(to peer: MCPeerID) {
        guard let versionInfo = MacAppVersionInfo.current() else {
            commLog("mac version notification skipped: invalid bundle version")
            return
        }
        send(
            .macVersion(
                version: versionInfo.version,
                versionCode: versionInfo.versionCode,
                downloadURL: nil
            ),
            to: peer
        )
    }

    /// 既に別トークンで認証済みの peer が、別端末として乗っ取られないように検証します。
    func canAssociatePeer(_ peer: MCPeerID, with token: String) -> Bool {
        let tokenIsValid = pairingManager.isValid(token: token)
        guard tokenIsValid else {
            commLog("canAssociatePeer failed: stored token not found. peer=\(peer.displayName), token=\(debugToken(token))")
            return false
        }

        guard let authenticatedToken = authenticatedToken(for: peer) else {
            commLog("canAssociatePeer accepted: no token bound to peer yet. peer=\(peer.displayName), token=\(debugToken(token))")
            return true
        }

        let matches = authenticatedToken == token
        if !matches {
            commLog("canAssociatePeer failed: peer token mismatch. peer=\(peer.displayName), messageToken=\(debugToken(token)), authenticatedToken=\(debugToken(authenticatedToken))")
        }
        return matches
    }

    /// メッセージに含まれるトークンが、その peer の認証済みトークンと一致するか確認します。
    func isAuthorized(token: String?, for peer: MCPeerID) -> Bool {
        let authenticatedToken = authenticatedToken(for: peer)
        let tokenIsValid = token.map { pairingManager.isValid(token: $0) } ?? false
        let matchesPeer = token != nil && authenticatedToken == token
        let directPeerNamesByID = directPeerIDs.mapValues { $0.displayName }
        let bluetoothPeerNames = bluetoothAuthenticatedTokensByPeerName.keys.sorted()
        let multipeerNames = authenticatedMultipeerPeerNames.sorted()

        guard token != nil, tokenIsValid, matchesPeer else {
            commLog("authorization failed: peer=\(peer.displayName), messageToken=\(debugToken(token)), storedTokenValid=\(tokenIsValid), authenticatedToken=\(debugToken(authenticatedToken)), matchesPeer=\(matchesPeer), directIDs=\(directPeerNamesByID), bluetoothNames=\(bluetoothPeerNames), multipeerNames=\(multipeerNames)")
            return false
        }

        commLog("authorization ok: peer=\(peer.displayName), token=\(debugToken(token))")
        return true
    }

    /// Multipeer 招待時に、認証済み・ペアリング・旧形式・拒否を判定します。
    enum InvitationDecision {
        case authenticated(
            clientName: String,
            token: String,
            requiredMacVersionCode: Int?,
            requirementIsInvalid: Bool
        )
        case pairing(
            clientName: String,
            requiredMacVersionCode: Int?,
            requirementIsInvalid: Bool
        )
        case rejected(
            requiredMacVersionCode: Int?,
            requirementIsInvalid: Bool
        )
    }

    /// 切断済みセッションの状態を掃除し、次の招待を受けやすい状態に戻します。
    func resetSessionForNextInvitation(reason: String) {
        guard session.connectedPeers.isEmpty else { return }
        commLog("resetting session for next invitation: \(reason)")
        for connectionID in multipeerConnectionIdentifiersByPeerName.values
        where connectionOwnership.isCurrent(connectionID) {
            removeConnectionOwnership(connectionID)
        }
        nearbySecureChannels.removeAll()
        nearbyWelcomes.removeAll()
        multipeerConnectionIdentifiersByPeerName.removeAll()
        pendingInvitationPeers.removeAll()
        authenticatedMultipeerPeerNames.removeAll()
        authenticatedMultipeerTokensByPeerName.removeAll()
        session.delegate = nil
        session.disconnect()
        session = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self
    }

    /// 同じ peer から複数の招待が来ても、処理中は同じ MCSession を返します。
    func sessionForInvitation(from peerName: String) -> MCSession {
        if session.connectedPeers.contains(where: { $0.displayName == peerName }) {
            commLog("invitation received from=\(peerName), accepting with existing session: already connected")
            return session
        }

        if pendingInvitationPeers.contains(peerName) {
            commLog("invitation received from=\(peerName), accepting with existing session: invitation already pending")
            return session
        }

        if session.connectedPeers.isEmpty, pendingInvitationPeers.isEmpty {
            resetSessionForNextInvitation(reason: "new invitation from \(peerName)")
        }

        pendingInvitationPeers.insert(peerName)
        commLog("invitation received from=\(peerName), accepting")
        dispatchToMain(after: 15) { [weak self] in
            self?.pendingInvitationPeers.remove(peerName)
        }
        return session
    }

    /// Multipeer 招待コンテキストから、受け入れ可否と認証方式を決めます。
    func invitationDecision(context: Data?) -> InvitationDecision {
        Self.invitationDecision(
            context: context,
            isValidToken: { pairingManager.isValid(token: $0) },
            isValidPairingCode: { pairingManager.verify(code: $0) }
        )
    }

    static func invitationDecision(
        context: Data?,
        isValidToken: (String) -> Bool,
        isValidPairingCode: (String) -> Bool
    ) -> InvitationDecision {
        guard let context else {
            return .rejected(requiredMacVersionCode: nil, requirementIsInvalid: false)
        }

        guard let decoded = try? JSONDecoder().decode(MusicDeckInvitationContext.self, from: context) else {
            return .rejected(requiredMacVersionCode: nil, requirementIsInvalid: false)
        }
        guard decoded.v == 1 else {
            return .rejected(
                requiredMacVersionCode: decoded.requiredMacVersionCode,
                requirementIsInvalid: decoded.requiredMacVersionCodeIsInvalid
            )
        }

        if let token = decoded.token, !token.isEmpty {
            if isValidToken(token) {
                return .authenticated(
                    clientName: decoded.clientName,
                    token: token,
                    requiredMacVersionCode: decoded.requiredMacVersionCode,
                    requirementIsInvalid: decoded.requiredMacVersionCodeIsInvalid
                )
            }
        }

        if let pairingCode = decoded.pairingCode,
           isValidPairingCode(pairingCode) {
            return .pairing(
                clientName: decoded.clientName,
                requiredMacVersionCode: decoded.requiredMacVersionCode,
                requirementIsInvalid: decoded.requiredMacVersionCodeIsInvalid
            )
        }

        return .rejected(
            requiredMacVersionCode: decoded.requiredMacVersionCode,
            requirementIsInvalid: decoded.requiredMacVersionCodeIsInvalid
        )
    }

    #if DEBUG
    static func invitationAuthenticationMethodForTesting(
        context: Data?,
        validToken: String?,
        validPairingCode: String?
    ) -> String {
        switch invitationDecision(
            context: context,
            isValidToken: { $0 == validToken },
            isValidPairingCode: { $0 == validPairingCode }
        ) {
        case .authenticated:
            return "token"
        case .pairing:
            return "pairingCode"
        case .rejected:
            return "rejected"
        }
    }
    #endif

    /// すべての接続待機・ポーリング・認証状態を停止状態へ戻します。
    func stopAdvertising() {
        commLog("stopAdvertising requested")
        pairingManager.endConnectionSession()
        // 非同期 listener callback が来ても再起動しないよう、先に停止意図を反映する。
        isAdvertising = false
        connectionRouteRefreshTask?.cancel()
        connectionRouteRefreshTask = nil
        hostingRecoveryTask?.cancel()
        hostingRecoveryTask = nil
        timer?.invalidate(); timer = nil
        directHeartbeatTimer?.invalidate(); directHeartbeatTimer = nil
        stopPeerAdvertiser(reason: "user requested stop")
        bluetoothHost.stop()
        bluetoothPeerIDs.removeAll()
        bluetoothClientIDsByPeerName.removeAll()
        bluetoothAuthenticatedTokensByPeerName.removeAll()
        bluetoothConnectionIdentifiersByClientID.removeAll()
        refreshNetworkState()
        stopDirectListener(reason: "user requested stop")
        session.disconnect()
        authenticatedMultipeerPeerNames.removeAll()
        authenticatedMultipeerTokensByPeerName.removeAll()
        directConnectionIdentifiers.removeAll()
        nearbySecureChannels.removeAll()
        nearbyWelcomes.removeAll()
        multipeerConnectionIdentifiersByPeerName.removeAll()
        connectionOwnership.removeAll()
        pendingArtworkRequests.removeAll()
        connectedPeers = []
        connectedDevices = []
        commLog("advertising stopped and session disconnected")
    }

    func regeneratePairingCode() {
        let shouldRestartDiscovery = advertiser != nil
        pairingManager.regenerateCode()
        refreshQRConnectionPayload()
        if shouldRestartDiscovery {
            stopPeerAdvertiser(reason: "pairing session refreshed")
            startPeerAdvertiserIfNeeded()
        }
    }

    /// 保存済み端末を削除し、次回以降は再ペアリングを必要にします。
    func removeDevice(_ device: PairedDevice) {
        pairingManager.removeDevice(device)
        pairedDevices = pairingManager.pairedDevices
    }

    /// ServerMessage を接続方式ごとの送信先へ振り分けます。
    ///
}
