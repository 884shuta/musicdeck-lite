import AppKit
import Foundation
import Combine
import OSLog
import ApplicationServices
@preconcurrency import MultipeerConnectivity
@preconcurrency import Network

extension HostInteractor {
    /// 認証に成功した peer を接続方式ごとの管理表へ登録します。
    @discardableResult
    func markPeerAuthenticated(_ peer: MCPeerID, token: String?, displayName: String? = nil) -> MCPeerID {
        let preferredName = displayName?.trimmingCharacters(in: .whitespacesAndNewlines)

        if let directID = directConnectionID(matching: peer),
           let connection = directConnections[directID] {
            connection.isAuthenticated = true
            connection.authenticatedToken = token
            if let preferredName, !preferredName.isEmpty, preferredName != peer.displayName {
                let updatedPeer = MCPeerID(displayName: preferredName)
                directPeerIDs[directID] = updatedPeer
                commLog("mark authenticated: transport=direct, id=\(directID), peer=\(updatedPeer.displayName), token=\(debugToken(token))")
                refreshConnectedPeers()
                return updatedPeer
            }
            commLog("mark authenticated: transport=direct, id=\(directID), peer=\(peer.displayName), token=\(debugToken(token))")
            refreshConnectedPeers()
            return peer
        }

        if let clientID = bluetoothClientIDsByPeerName[peer.displayName] {
            if let token {
                bluetoothAuthenticatedTokensByPeerName[peer.displayName] = token
                if let deviceIdentity = deviceIdentity(for: token) {
                    let existingConnectionID = bluetoothConnectionIdentifiersByClientID[clientID]
                    let connectionID = existingConnectionID?.deviceIdentity == deviceIdentity
                        ? existingConnectionID!
                        : makeConnectionID(deviceIdentity: deviceIdentity, transport: .bluetoothLE)
                    bluetoothConnectionIdentifiersByClientID[clientID] = connectionID
                    activateConnectionOwnership(connectionID)
                }
            }
            commLog("mark authenticated: transport=bluetoothLE, peer=\(peer.displayName), token=\(debugToken(token))")
            refreshConnectedPeers()
            return peer
        }

        if session.connectedPeers.contains(where: { $0 == peer || $0.displayName == peer.displayName }) {
            authenticatedMultipeerPeerNames.insert(peer.displayName)
            if let token {
                authenticatedMultipeerTokensByPeerName[peer.displayName] = token
                if let deviceIdentity = deviceIdentity(for: token),
                   let existingConnectionID = multipeerConnectionIdentifiersByPeerName[peer.displayName] {
                    let authenticatedConnectionID = ClientConnectionID(
                        deviceIdentity: deviceIdentity,
                        transport: .multipeer,
                        generation: existingConnectionID.generation
                    )
                    multipeerConnectionIdentifiersByPeerName[peer.displayName] = authenticatedConnectionID
                    activateConnectionOwnership(authenticatedConnectionID)
                }
            }
            commLog(
                "mark authenticated: transport=multipeer, peer=\(peer.displayName), " +
                "token=\(debugToken(token))"
            )
            refreshConnectedPeers()
        }
        return peer
    }

    /// ペアリングコード認証に成功した peer へ新しいトークンを発行します。
    func completePairing(for peer: MCPeerID, clientName: String? = nil) {
        let displayName: String
        if let trimmedClientName = clientName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedClientName.isEmpty {
            displayName = trimmedClientName
        } else {
            displayName = peer.displayName
        }
        let token = pairingManager.issueToken(name: displayName)
        let authenticatedPeer = markPeerAuthenticated(peer, token: token, displayName: displayName)
        commLog("pairing success for peer=\(authenticatedPeer.displayName), issuedToken=\(debugToken(token))")
        pairedDevices = pairingManager.pairedDevices
        send(.pairingSuccess(token: token), to: authenticatedPeer)
        regeneratePairingCode()
        sendMacVersion(to: authenticatedPeer)
        sendNowPlaying(to: authenticatedPeer)
    }

    /// 認証済みの Lite クライアントから届いた操作だけを扱います。
    func handleCommandMessage(_ msg: ClientMessage, from peer: MCPeerID) {
        guard let token = msg.token, isAuthorized(token: token, for: peer) else {
            send(.codedError(message: "Unauthorized", code: "unauthorized"), to: peer)
            return
        }
        guard let command = msg.command else {
            send(.codedError(message: "Missing command", code: "invalid_request"), to: peer)
            return
        }

        switch command {
        case "refresh":
            sendNowPlaying(to: peer)
        case "requestLiteAppSlots":
            sendLiteAppSlots(to: peer)
        case "requestLiteAppIcon":
            sendLiteAppIcon(for: msg, to: peer)
        case "openLiteLauncherCustomizer":
            openLiteLauncherCustomizer(token: token, peer: peer)
        default:
            guard let requestID = msg.requestID else {
                send(.codedError(message: "Unsupported command", code: "invalid_request"), to: peer)
                return
            }
            executeLiteCommand(msg, command: command, requestID: requestID, peer: peer)
        }
    }

    /// 操作の実行後に要求 ID を返し、定期配信と完了通知を区別します。
    private func executeLiteCommand(_ msg: ClientMessage, command: String, requestID: String, peer: MCPeerID) {
        let playbackCommands = ["playPause", "nextTrack", "previousTrack", "seek", "setVolume", "volumeUp", "volumeDown"]
        if playbackCommands.contains(command) {
            if command == "playPause", let isPlaying = msg.isPlaying {
                music.execute(command: "setPlayback", value: isPlaying ? 1 : 0)
            } else {
                music.execute(command: command, value: msg.value)
            }
            // 同じ直列キューで実行後の状態を取得します。処理中の古い取得結果では完了にしません。
            music.fetchNowPlayingAsync(previousTrackID: lastTrackID, promptIfNeeded: false) { [weak self] track, error in
                self?.dispatchToMain { [weak self] in
                    guard let self else { return }
                    let matchesPlayback = msg.isPlaying.map { $0 == track.isPlaying } ?? true
                    self.send(.commandResult(requestID: requestID, success: error == nil && matchesPlayback,
                                             track: track, message: error ?? (matchesPlayback ? nil : "再生状態を変更できませんでした。")), to: peer)
                    self.sendNowPlaying(to: peer)
                }
            }
        } else {
            // スロットに設定されたアプリだけを起動候補にします。
            let target = liteAppSlots.first { $0.isConfigured && $0.target == msg.target }?.target
            buttons.executeLiteCommand(command, target: target) { [weak self] success in
                self?.dispatchToMain { [weak self] in
                    self?.send(.commandResult(requestID: requestID, success: success, track: nil,
                                              message: success ? nil : "Macで操作を実行できませんでした。"), to: peer)
                }
            }
        }
    }

    /// 接続中は 1 秒ごとに Now Playingを更新します。
    func startPolling() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refreshNetworkState()
                guard self.hasConnectedClients else {
                    let now = Date()
                    if self.lastNoPeersPollLogAt.map({ now.timeIntervalSince($0) >= 10 }) ?? true {
                        self.commLog("poll tick skipped: no connected peers")
                        self.lastNoPeersPollLogAt = now
                    }
                    return
                }
                self.lastNoPeersPollLogAt = nil
                self.commLog("poll tick -> broadcastNowPlaying")
                self.broadcastNowPlaying()
            }
        }
    }

    /// 必須権限の実行時エラーを受け取り、専用の権限画面を前面に出します。
    @objc func handleRequiredPermissionRequest(_ notification: Notification) {
        refreshSystemPermissionStatus()
        requestConnectionSettingsWindow()
    }

    @objc func handleApplicationDidBecomeActive() {
        refreshSystemPermissionStatus()
        scheduleHostingRecovery(reason: "application became active", delay: 0.25)
    }

    @objc func handleSystemDidWake() {
        commLog("system wake detected")
        scheduleHostingRecovery(reason: "system wake", delay: 0.5)
    }

    @objc func handleSystemWillSleep() {
        commLog("system sleep detected")
    }
}
