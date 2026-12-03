import AppKit
import Foundation
import Combine
import OSLog
import ApplicationServices
@preconcurrency import MultipeerConnectivity
@preconcurrency import Network

extension HostInteractor {
    // MARK: - Incoming messages

    /// Multipeer 経由で受け取った JSON を ClientMessage に復元して共通処理へ渡します。
    func handleReceivedData(_ data: Data, from peer: MCPeerID) {
        guard let msg = try? JSONDecoder().decode(ClientMessage.self, from: data) else {
            commLog(
                "receive decode failed: transport=multipeer, peer=\(peer.displayName), " +
                "bytes=\(data.count)"
            )
            send(.error(message: "Invalid JSON"), to: peer)
            return
        }

        commLog(
            "receive: type=\(msg.type), transport=multipeer, " +
            "peer=\(peer.displayName), bytes=\(data.count)"
        )
        handleClientMessage(msg, from: peer)
    }

    /// 直接 TCP の型付きフレームと旧 newline JSON を、それぞれの互換ルールで処理します。
    func handleDirectReceivedMessage(_ incoming: MusicDeckStreamMessage, connectionID: String) {
        guard let connection = directConnections[connectionID],
              let peer = directPeerIDs[connectionID] else { return }

        switch incoming {
        case .frame(let frame):
            commLog("direct frame received <- peer=\(peer.displayName), type=\(frame.type), bytes=\(frame.payload.count)")
            switch frame.type {
            case .hello:
                guard let hello = try? JSONDecoder().decode(MusicDeckHelloPayload.self, from: frame.payload) else {
                    rejectDirectConnection(connection, peer: peer, reason: "invalid hello payload")
                    return
                }
                if hello.protocolVersion >= MusicDeckProtocol.heartbeatVersion {
                    connection.peerCanSuspendHeartbeat = hello.canSuspendHeartbeat
                    heartbeatCapableDirectConnectionIDs.insert(connectionID)
                    connection.prefersFramedServerMessages = true
                }
                sendDirectHello(to: connectionID)
            case .authRequest:
                guard let auth = try? JSONDecoder().decode(MusicDeckAuthRequestPayload.self, from: frame.payload) else {
                    sendDirectAuthResult(
                        success: false,
                        token: nil,
                        message: "The authentication request is invalid.",
                        code: "invalid_request",
                        to: connectionID
                    )
                    rejectDirectConnection(connection, peer: peer, reason: "invalid auth payload")
                    return
                }
                if (auth.protocolVersion ?? 0) >= MusicDeckProtocol.heartbeatVersion {
                    heartbeatCapableDirectConnectionIDs.insert(connectionID)
                    connection.prefersFramedServerMessages = true
                    sendDirectHello(to: connectionID)
                }
                handleDirectAuthRequest(auth, connectionID: connectionID, peer: peer)
            case .artworkRequest:
                handleDirectArtworkRequestData(
                    frame.payload,
                    connectionID: connectionID,
                    peer: peer
                )
            case .legacyClientMessage, .command:
                handleDirectClientMessageData(frame.payload, connectionID: connectionID)
            case .ping:
                connection.sendFrame(type: .pong, payload: Data())
            case .pong:
                break
            default:
                commLog("direct client frame ignored: peer=\(peer.displayName), type=\(frame.type)")
            }
        case .legacyJSON(let data):
            commLog("direct legacy JSON received <- peer=\(peer.displayName), bytes=\(data.count)")
            handleDirectClientMessageData(data, connectionID: connectionID)
        }
    }

    /// 直接 TCP の JSON ペイロードを、認証要求または認証済み ClientMessage として扱います。
    private func handleDirectClientMessageData(_ data: Data, connectionID: String) {
        guard let connection = directConnections[connectionID],
              let peer = directPeerIDs[connectionID] else { return }

        if let auth = try? JSONDecoder().decode(MusicDeckAuthRequestPayload.self, from: data) {
            handleDirectAuthRequest(auth, connectionID: connectionID, peer: peer)
            return
        }

        guard let msg = try? JSONDecoder().decode(ClientMessage.self, from: data) else {
            rejectDirectConnection(connection, peer: peer, reason: "invalid JSON")
            return
        }
        commLog(
            "receive: type=\(msg.type), transport=directTCP, " +
            "peer=\(peer.displayName), bytes=\(data.count)"
        )

        guard msg.type != "pair" else {
            rejectDirectConnection(connection, peer: peer, reason: "legacy direct pair message is disabled")
            return
        }

        guard connection.isAuthenticated else {
            rejectDirectConnection(connection, peer: peer, reason: "direct authRequest required")
            return
        }

        let authenticatedMessage = msg.withTokenIfMissing(connection.authenticatedToken)
        guard let token = authenticatedMessage.token,
              canAssociatePeer(peer, with: token) else {
            rejectDirectConnection(connection, peer: peer, reason: "invalid token")
            return
        }

        let authenticatedPeer = markPeerAuthenticated(peer, token: token, displayName: pairingManager.device(for: token)?.displayName)
        handleClientMessage(authenticatedMessage, from: authenticatedPeer)
    }

    /// type 6 は認証失敗や画像不在でも接続を切らず、専用 error フレームで応答します。
    private func handleDirectArtworkRequestData(
        _ data: Data,
        connectionID: String,
        peer: MCPeerID
    ) {
        guard let connection = directConnections[connectionID],
              connection.isAuthenticated else {
            sendDirectError(
                code: "unauthorized",
                message: "Authentication is required.",
                to: connectionID
            )
            return
        }
        guard let request = try? JSONDecoder().decode(
            MusicDeckArtworkRequestPayload.self,
            from: data
        ) else {
            sendDirectError(
                code: "invalid_request",
                message: "Invalid artwork request payload.",
                to: connectionID
            )
            return
        }
        guard isAuthorized(token: request.token, for: peer) else {
            commLog(
                "artwork request rejected: transport=direct, peer=\(peer.displayName), " +
                "titleLength=\(request.title.count), authorized=false"
            )
            sendDirectError(code: "unauthorized", message: "Unauthorized", to: connectionID)
            return
        }

        handleArtworkRequest(
            request,
            from: peer,
            target: .direct(connectionID: connectionID)
        )
    }

    /// 新しい TCP 認証フレームを固定ポート接続でも受け、Network.framework 経路と同じ結果を返します。
    private func handleDirectAuthRequest(_ auth: MusicDeckAuthRequestPayload, connectionID: String, peer: MCPeerID) {
        let displayName = auth.deviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? peer.displayName
            : auth.deviceName
        let requestPeer = displayName == peer.displayName ? peer : MCPeerID(displayName: displayName)
        directPeerIDs[connectionID] = requestPeer
        commLog("direct auth request: connectionID=\(connectionID), peer=\(peer.displayName), deviceName=\(displayName), hasToken=\(!(auth.token?.isEmpty ?? true)), token=\(debugToken(auth.token)), hasPairingCode=\(!(auth.pairingCode?.isEmpty ?? true))")

        refreshQRConnectionPayload()
        if let token = auth.token,
           !token.isEmpty,
           pairingManager.isValid(token: token) {
            guard let authenticatedPeer = authenticateDirectConnection(
                id: connectionID,
                token: token,
                displayName: displayName
            ) else { return }
            sendDirectAuthResult(success: true, token: token, message: nil, to: connectionID)
            commLog(
                "TCP auth success: method=token, peer=\(authenticatedPeer.displayName), " +
                "token=\(debugToken(token))"
            )
            sendMacVersion(to: authenticatedPeer)
            sendNowPlaying(to: authenticatedPeer)
            return
        }

        if let pairingCode = auth.pairingCode,
           pairingManager.consumeApprovedClientCode(pairingCode, sessionID: auth.pairingSessionID) {
            let token = pairingManager.issueToken(name: displayName)
            guard let authenticatedPeer = authenticateDirectConnection(
                id: connectionID,
                token: token,
                displayName: displayName
            ) else { return }
            pairedDevices = pairingManager.pairedDevices
            sendDirectAuthResult(success: true, token: token, message: nil, to: connectionID)
            regeneratePairingCode()
            commLog(
                "TCP auth success: method=pairingCode, peer=\(authenticatedPeer.displayName), " +
                "issuedToken=\(debugToken(token)), pairedDeviceCount=\(pairedDevices.count)"
            )
            sendMacVersion(to: authenticatedPeer)
            sendNowPlaying(to: authenticatedPeer)
            return
        }

        let failure = authenticationFailure(for: auth)
        sendDirectAuthResult(
            success: false,
            token: nil,
            message: failure.message,
            code: failure.code,
            to: connectionID
        )
        commLog(
            "TCP auth failure: peer=\(requestPeer.displayName), token=\(debugToken(auth.token)), " +
            "hasPairingCode=\(!(auth.pairingCode?.isEmpty ?? true)), code=\(failure.code)"
        )
        if let connection = directConnections[connectionID], auth.pairingSessionID == nil {
            rejectDirectConnection(connection, peer: requestPeer, reason: "direct auth failed: \(failure.code)")
        }
    }

    /// 固定 TCP 接続へ authResult フレームを返します。
    private func sendDirectAuthResult(
        success: Bool,
        token: String?,
        message: String?,
        code: String? = nil,
        to connectionID: String
    ) {
        guard let payload = try? JSONEncoder().encode(
            MusicDeckAuthResultPayload(
                success: success, token: token, message: message, code: code,
                connectionID: success ? connectionID : nil
            )
        ) else { return }
        directConnections[connectionID]?.sendFrame(type: .authResult, payload: payload)
    }

    /// direct TCP の要求失敗を type 11 で返し、接続状態には触れません。
    func sendDirectError(code: String, message: String, to connectionID: String) {
        guard let payload = try? JSONEncoder().encode(
            MusicDeckErrorPayload(code: code, message: message)
        ) else {
            return
        }
        directConnections[connectionID]?.sendFrame(type: .error, payload: payload)
    }

    /// 型付き direct TCP クライアントへ、対応プロトコルバージョンを通知します。
    private func sendDirectHello(to connectionID: String) {
        guard directHelloSentConnectionIDs.insert(connectionID).inserted else { return }
        let versionInfo = MacAppVersionInfo.current()
        let payload = MusicDeckHelloPayload(
            deviceName: Host.current().localizedName ?? "MusicDeckHost",
            platform: "macOS",
            protocolVersion: MusicDeckProtocol.currentVersion,
            macAppVersion: versionInfo?.version,
            macAppVersionCode: versionInfo?.versionCode
        )
        guard let data = try? JSONEncoder().encode(payload) else { return }
        directConnections[connectionID]?.sendFrame(type: .hello, payload: data)
    }

    /// 接続IDを基準に認証を確定し、同じ端末tokenの古い direct 接続を置き換えます。
    private func authenticateDirectConnection(id: String, token: String, displayName: String) -> MCPeerID? {
        guard let connection = directConnections[id],
              let pendingConnectionID = directConnectionIdentifiers[id],
              let deviceIdentity = deviceIdentity(for: token) else {
            return nil
        }
        let normalizedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = normalizedName.isEmpty ? "iPhone" : normalizedName
        let peer = MCPeerID(displayName: resolvedName)

        let staleConnectionIDs = directConnections.compactMap { candidateID, candidate -> String? in
            guard candidateID != id else { return nil }
            return candidate.authenticatedToken == token ? candidateID : nil
        }

        connection.isAuthenticated = true
        connection.authenticatedToken = token
        directPeerIDs[id] = peer
        let authenticatedConnectionID = ClientConnectionID(
            deviceIdentity: deviceIdentity,
            transport: .directTCP,
            generation: pendingConnectionID.generation
        )
        directConnectionIdentifiers[id] = authenticatedConnectionID
        activateConnectionOwnership(authenticatedConnectionID)

        for staleID in staleConnectionIDs {
            let staleConnection = directConnections.removeValue(forKey: staleID)
            directPeerIDs.removeValue(forKey: staleID)
            directConnectionIdentifiers.removeValue(forKey: staleID)
            directLastActivityAt.removeValue(forKey: staleID)
            heartbeatCapableDirectConnectionIDs.remove(staleID)
            directHelloSentConnectionIDs.remove(staleID)
            staleConnection?.cancel()
            commLog("replaced stale direct connection: oldID=\(staleID), newID=\(id), peer=\(resolvedName)")
        }

        refreshConnectedPeers()
        refreshNetworkState()
        commLog(
            "mark authenticated: transport=directTCP, generation=\(authenticatedConnectionID.generation), " +
            "peer=\(resolvedName), token=\(debugToken(token))"
        )
        return peer
    }

    /// 接続だけして認証しないクライアントを期限切れにし、待受枠を占有させません。
    func scheduleDirectAuthenticationTimeout(for connectionID: String) {
        dispatchToMain(after: Self.directAuthenticationTimeout) { [weak self] in
            guard let self,
                  let connection = self.directConnections[connectionID],
                  !connection.isAuthenticated else { return }
            self.commLog("direct authentication timed out: id=\(connectionID)")
            connection.cancel()
        }
    }

    /// protocol v2 対応の認証済み direct 接続だけを heartbeat で監視します。
    func startDirectHeartbeatMonitoring() {
        directHeartbeatTimer?.invalidate()
        directHeartbeatTimer = Timer.scheduledTimer(withTimeInterval: Self.directHeartbeatInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.maintainDirectHeartbeats()
            }
        }
        directHeartbeatTimer?.tolerance = 1
    }

    private func maintainDirectHeartbeats(now: Date = Date()) {
        for connectionID in heartbeatCapableDirectConnectionIDs {
            guard let connection = directConnections[connectionID],
                  connection.isAuthenticated else { continue }

            // Suspended iOS clients cannot answer application pings. TCP keepalive
            // and socket closure still detect a lost transport.
            guard !connection.peerCanSuspendHeartbeat else { continue }
            let lastActivityAt = directLastActivityAt[connectionID] ?? now
            if now.timeIntervalSince(lastActivityAt) > Self.directHeartbeatTimeout {
                commLog("direct heartbeat timed out: id=\(connectionID)")
                connection.cancel()
            } else {
                connection.sendFrame(type: .ping, payload: Data())
            }
        }
    }

    /// 直接 TCP の認証失敗時はエラー送信後に少し待ってから切断します。
    private func rejectDirectConnection(_ connection: DirectHostConnection, peer: MCPeerID, reason: String) {
        commLog("direct authentication failed peer=\(peer.displayName), reason=\(reason)")
        if let payload = try? JSONEncoder().encode(ServerMessage.error(message: "authentication failed")) {
            connection.sendServerMessageJSON(payload)
        }
        presentPairingCodeIfNeeded(reason: "direct authentication failed")
        dispatchToMain(after: 0.15) {
            connection.cancel()
        }
    }

    /// BLE の型付きフレームを direct TCP と同じ認証・ClientMessage 処理へ橋渡しします。
    func handleBluetoothFrame(_ frame: MusicDeckMessageFrame, clientID: String) {
        let peer = bluetoothPeerIDs[clientID] ?? MCPeerID(displayName: "Bluetooth iPhone \(String(clientID.prefix(4)).uppercased())")
        bluetoothPeerIDs[clientID] = peer
        bluetoothClientIDsByPeerName[peer.displayName] = clientID
        commLog("BLE frame received <- peer=\(peer.displayName), type=\(frame.type), bytes=\(frame.payload.count)")

        switch frame.type {
        case .hello:
            if let hello = try? JSONDecoder().decode(MusicDeckHelloPayload.self, from: frame.payload) {
                updateBluetoothPeerName(clientID: clientID, displayName: hello.deviceName)
            }
            sendBluetoothHello(to: clientID)
        case .authRequest:
            guard let auth = try? JSONDecoder().decode(MusicDeckAuthRequestPayload.self, from: frame.payload) else {
                sendBluetoothAuthResult(
                    success: false,
                    token: nil,
                    message: "The authentication request is invalid.",
                    code: "invalid_request",
                    to: clientID
                )
                return
            }
            handleBluetoothAuthRequest(auth, clientID: clientID)
        case .legacyClientMessage, .command:
            handleBluetoothClientMessageData(frame.payload, clientID: clientID)
        case .artworkRequest:
            handleBluetoothArtworkRequestData(frame.payload, clientID: clientID)
        case .ping:
            bluetoothHost.sendFrame(type: .pong, payload: Data(), to: clientID)
        case .pong:
            break
        default:
            commLog("BLE client frame ignored: peer=\(peer.displayName), type=\(frame.type)")
        }
    }

    private func handleBluetoothClientMessageData(_ data: Data, clientID: String) {
        guard let peer = bluetoothPeerIDs[clientID] else { return }

        if let auth = try? JSONDecoder().decode(MusicDeckAuthRequestPayload.self, from: data) {
            handleBluetoothAuthRequest(auth, clientID: clientID)
            return
        }

        guard let msg = try? JSONDecoder().decode(ClientMessage.self, from: data) else {
            sendBluetoothError(code: "invalid_json", message: "Invalid JSON", to: clientID)
            return
        }

        commLog(
            "receive: type=\(msg.type), transport=bluetoothLE, " +
            "peer=\(peer.displayName), bytes=\(data.count)"
        )

        if msg.type == "artworkRequest" {
            handleBluetoothArtworkRequestMessage(msg, from: peer, clientID: clientID)
            return
        }

        guard bluetoothAuthenticatedTokensByPeerName[peer.displayName] != nil else {
            sendBluetoothError(code: "unauthorized", message: "Authentication is required.", to: clientID)
            return
        }

        let authenticatedMessage = msg.withTokenIfMissing(bluetoothAuthenticatedTokensByPeerName[peer.displayName])
        guard let token = authenticatedMessage.token,
              canAssociatePeer(peer, with: token) else {
            sendBluetoothError(code: "unauthorized", message: "Unauthorized", to: clientID)
            return
        }

        let authenticatedPeer = markPeerAuthenticated(
            peer,
            token: token,
            displayName: pairingManager.device(for: token)?.displayName
        )
        // A half-open TCP socket may still be listed on the Mac after the iPhone loses the path.
        // Retire only the exact connection reported by this authenticated BLE client.
        if authenticatedMessage.type == "command", authenticatedMessage.command == "refresh",
           let id = authenticatedMessage.replacesDirectConnectionID,
           let direct = directConnections[id], direct.authenticatedToken == token {
            direct.cancel()
        }
        handleClientMessage(authenticatedMessage, from: authenticatedPeer)
    }

    private func handleBluetoothArtworkRequestData(_ data: Data, clientID: String) {
        guard let request = try? JSONDecoder().decode(MusicDeckArtworkRequestPayload.self, from: data),
              let peer = bluetoothPeerIDs[clientID] else {
            sendBluetoothError(code: "invalid_request", message: "Invalid artwork request payload.", to: clientID)
            return
        }
        handleBluetoothArtworkRequest(request, from: peer, clientID: clientID)
    }

    private func handleBluetoothArtworkRequestMessage(_ msg: ClientMessage, from peer: MCPeerID, clientID: String) {
        guard let request = msg.artworkRequestPayload else {
            sendBluetoothError(code: "invalid_request", message: "Invalid artwork request payload.", to: clientID)
            return
        }
        handleBluetoothArtworkRequest(request, from: peer, clientID: clientID)
    }

    private func handleBluetoothArtworkRequest(
        _ request: MusicDeckArtworkRequestPayload,
        from peer: MCPeerID,
        clientID: String
    ) {
        guard isAuthorized(token: request.token, for: peer) else {
            sendBluetoothError(code: "unauthorized", message: "Unauthorized", to: clientID)
            return
        }
        handleArtworkRequest(request, from: peer, target: .serverMessage(peer: peer))
    }

    private func handleBluetoothAuthRequest(_ auth: MusicDeckAuthRequestPayload, clientID: String) {
        let displayName = auth.deviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "iPhone"
            : auth.deviceName
        updateBluetoothPeerName(clientID: clientID, displayName: displayName)
        let peer = bluetoothPeerIDs[clientID] ?? MCPeerID(displayName: displayName)
        commLog("BLE auth request: clientID=\(clientID), peer=\(peer.displayName), hasToken=\(!(auth.token?.isEmpty ?? true)), token=\(debugToken(auth.token)), hasPairingCode=\(!(auth.pairingCode?.isEmpty ?? true))")

        if let token = auth.token,
           !token.isEmpty,
           pairingManager.isValid(token: token) {
            guard let authenticatedPeer = authenticateBluetoothClient(
                clientID: clientID,
                token: token,
                displayName: displayName
            ) else { return }
            sendBluetoothAuthResult(success: true, token: token, message: nil, to: clientID)
            commLog("BLE auth success: method=token, peer=\(authenticatedPeer.displayName), token=\(debugToken(token))")
            sendMacVersion(to: authenticatedPeer)
            if auth.bluetoothStandby != true {
                sendNowPlaying(to: authenticatedPeer)
            }
            return
        }

        if let pairingCode = auth.pairingCode,
           pairingManager.consumeApprovedClientCode(pairingCode, sessionID: auth.pairingSessionID) {
            let token = pairingManager.issueToken(name: displayName)
            guard let authenticatedPeer = authenticateBluetoothClient(
                clientID: clientID,
                token: token,
                displayName: displayName
            ) else { return }
            pairedDevices = pairingManager.pairedDevices
            sendBluetoothAuthResult(success: true, token: token, message: nil, to: clientID)
            regeneratePairingCode()
            commLog("BLE auth success: method=pairingCode, peer=\(authenticatedPeer.displayName), issuedToken=\(debugToken(token)), pairedDeviceCount=\(pairedDevices.count)")
            sendMacVersion(to: authenticatedPeer)
            sendNowPlaying(to: authenticatedPeer)
            return
        }

        let failure = authenticationFailure(for: auth)
        sendBluetoothAuthResult(
            success: false,
            token: nil,
            message: failure.message,
            code: failure.code,
            to: clientID
        )
        commLog("BLE auth failure: peer=\(peer.displayName), token=\(debugToken(auth.token)), hasPairingCode=\(!(auth.pairingCode?.isEmpty ?? true)), code=\(failure.code)")
        if failure.code != "approval_required", auth.bluetoothStandby != true {
            presentPairingCodeIfNeeded(reason: "bluetooth authentication failed")
        }
    }

    private func authenticateBluetoothClient(
        clientID: String,
        token: String,
        displayName: String
    ) -> MCPeerID? {
        guard let deviceIdentity = deviceIdentity(for: token) else { return nil }
        let normalizedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = normalizedName.isEmpty ? "iPhone" : normalizedName

        let staleClientIDs = bluetoothPeerIDs.compactMap { candidateID, peer -> String? in
            guard candidateID != clientID,
                  bluetoothAuthenticatedTokensByPeerName[peer.displayName] == token else {
                return nil
            }
            return candidateID
        }
        staleClientIDs.forEach {
            removeBluetoothClient($0, reason: "replaced stale bluetooth connection")
        }

        updateBluetoothPeerName(clientID: clientID, displayName: resolvedName)
        let peer = bluetoothPeerIDs[clientID] ?? MCPeerID(displayName: resolvedName)
        bluetoothAuthenticatedTokensByPeerName[peer.displayName] = token
        let existingConnectionID = bluetoothConnectionIdentifiersByClientID[clientID]
        let connectionID = existingConnectionID?.deviceIdentity == deviceIdentity
            ? existingConnectionID!
            : makeConnectionID(deviceIdentity: deviceIdentity, transport: .bluetoothLE)
        bluetoothConnectionIdentifiersByClientID[clientID] = connectionID
        activateConnectionOwnership(connectionID)
        refreshConnectedPeers()
        refreshNetworkState()
        commLog(
            "mark authenticated: transport=bluetoothLE, generation=\(connectionID.generation), " +
            "peer=\(peer.displayName), token=\(debugToken(token))"
        )
        return peer
    }

    private func updateBluetoothPeerName(clientID: String, displayName: String) {
        let normalizedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = normalizedName.isEmpty ? "iPhone" : normalizedName
        if let oldPeer = bluetoothPeerIDs[clientID] {
            bluetoothClientIDsByPeerName.removeValue(forKey: oldPeer.displayName)
            if let token = bluetoothAuthenticatedTokensByPeerName.removeValue(forKey: oldPeer.displayName) {
                bluetoothAuthenticatedTokensByPeerName[resolvedName] = token
            }
        }
        let peer = MCPeerID(displayName: resolvedName)
        bluetoothPeerIDs[clientID] = peer
        bluetoothClientIDsByPeerName[peer.displayName] = clientID
    }

    func removeBluetoothClient(_ clientID: String, reason: String) {
        if let connectionID = bluetoothConnectionIdentifiersByClientID.removeValue(forKey: clientID),
           connectionOwnership.isCurrent(connectionID) {
            removeConnectionOwnership(connectionID)
        }
        if let peer = bluetoothPeerIDs.removeValue(forKey: clientID) {
            bluetoothClientIDsByPeerName.removeValue(forKey: peer.displayName)
            bluetoothAuthenticatedTokensByPeerName.removeValue(forKey: peer.displayName)
            commLog("BLE client removed: id=\(clientID), peer=\(peer.displayName), reason=\(reason)")
        } else {
            commLog("BLE client removed: id=\(clientID), reason=\(reason)")
        }
        bluetoothHost.invalidateClient(clientID)
        refreshConnectedPeers()
        refreshNetworkState()
    }

    func scheduleBluetoothAuthenticationTimeout(for clientID: String) {
        dispatchToMain(after: Self.directAuthenticationTimeout) { [weak self] in
            guard let self,
                  let peer = self.bluetoothPeerIDs[clientID],
                  self.bluetoothAuthenticatedTokensByPeerName[peer.displayName] == nil else {
                return
            }
            self.commLog("BLE authentication timed out: id=\(clientID)")
            self.removeBluetoothClient(clientID, reason: "authentication timed out")
        }
    }

    func sendBluetoothHello(to clientID: String) {
        let versionInfo = MacAppVersionInfo.current()
        let payload = MusicDeckHelloPayload(
            deviceName: Host.current().localizedName ?? "MusicDeckHost",
            platform: "macOS",
            protocolVersion: MusicDeckProtocol.currentVersion,
            macAppVersion: versionInfo?.version,
            macAppVersionCode: versionInfo?.versionCode
        )
        guard let data = try? JSONEncoder().encode(payload) else { return }
        bluetoothHost.sendFrame(type: .hello, payload: data, to: clientID)
    }

    private func sendBluetoothAuthResult(
        success: Bool,
        token: String?,
        message: String?,
        code: String? = nil,
        to clientID: String
    ) {
        guard let payload = try? JSONEncoder().encode(
            MusicDeckAuthResultPayload(success: success, token: token, message: message, code: code)
        ) else {
            return
        }
        bluetoothHost.sendFrame(type: .authResult, payload: payload, to: clientID)
    }

    private func sendBluetoothError(code: String, message: String, to clientID: String) {
        guard let payload = try? JSONEncoder().encode(
            MusicDeckErrorPayload(code: code, message: message)
        ) else {
            return
        }
        bluetoothHost.sendFrame(type: .error, payload: payload, to: clientID)
    }
}
