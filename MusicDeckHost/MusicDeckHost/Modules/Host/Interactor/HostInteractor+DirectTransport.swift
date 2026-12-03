import AppKit
import Foundation
import Combine
import OSLog
import ApplicationServices
@preconcurrency import MultipeerConnectivity
@preconcurrency import Network

extension HostInteractor {
    // MARK: - Direct TCP transport

    /// QR に埋め込んだ固定ポートで direct TCP 待受を開始します。
    func startDirectListenerIfNeeded() {
        guard isAdvertising, directListener == nil else { return }
        let transportSecret = pairingManager.connectionTransportSecret
        guard transportSecret.count == MusicDeckTransportSecurity.keyLength else {
            lastErrorMessage = "通信鍵を作成できませんでした。アプリの保存先を確認してください。"
            networkConnectionState = .failed(lastErrorMessage ?? "")
            return
        }
        guard let port = NWEndpoint.Port(rawValue: directTCPPort) else {
            lastErrorMessage = L10n.tr("直接接続ポートが不正です: %d", directTCPPort)
            networkConnectionState = .failed(lastErrorMessage ?? "")
            return
        }

        do {
            let tcpOptions = NWProtocolTCP.Options()
            tcpOptions.noDelay = true
            tcpOptions.enableKeepalive = true
            tcpOptions.keepaliveIdle = 15
            tcpOptions.keepaliveInterval = 5
            tcpOptions.keepaliveCount = 3
            let parameters = MusicDeckTransportSecurity.parameters(secret: transportSecret, tcp: tcpOptions)
            parameters.includePeerToPeer = true
            let listener = try NWListener(using: parameters, on: port)
            listener.service = NWListener.Service(
                name: stablePeerName,
                type: "_\(serviceType)._tcp"
            )
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor [weak self] in
                    self?.acceptDirectConnection(connection)
                }
            }
            let listenerID = ObjectIdentifier(listener)
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor [weak self] in
                    self?.handleDirectListenerStateChange(state, listenerID: listenerID)
                }
            }
            directListener = listener
            directListenerIsReady = false
            networkConnectionState = .starting
            networkPort = directTCPPort
            refreshQRConnectionPayload()
            commLog("TCP listener starting: port=\(directTCPPort)")
            listener.start(queue: directListenerQueue)
        } catch {
            lastErrorMessage = L10n.tr("直接接続開始失敗: %@", error.localizedDescription)
            networkConnectionState = .failed(error.localizedDescription)
            commLog("TCP listener failed to initialize: reason=\(error.localizedDescription)")
            requestConnectionSettingsWindow()
            scheduleHostingRecovery(reason: "TCP listener initialization failed")
        }
    }

    /// 直接 TCP 待受の失敗やキャンセルを UI エラーに反映します。
    private func handleDirectListenerStateChange(_ state: NWListener.State, listenerID: ObjectIdentifier) {
        guard let listener = directListener, ObjectIdentifier(listener) == listenerID else {
            commLog("stale TCP listener state ignored")
            return
        }
        switch state {
        case .ready:
            directListenerIsReady = true
            if lastErrorMessage?.contains("直接接続") == true {
                lastErrorMessage = nil
            }
            commLog("TCP listener state: ready port=\(directTCPPort)")
            refreshNetworkState()
        case .failed(let error):
            directListenerIsReady = false
            lastErrorMessage = L10n.tr("直接接続待受失敗: %@", error.localizedDescription)
            networkConnectionState = .failed(error.localizedDescription)
            commLog("TCP listener state: failed reason=\(error.localizedDescription)")
            requestConnectionSettingsWindow()
            directListener?.cancel()
            directListener = nil
            scheduleHostingRecovery(reason: "TCP listener failed")
        case .cancelled:
            directListenerIsReady = false
            directListener = nil
            commLog("TCP listener state: cancelled")
            refreshNetworkState()
            scheduleHostingRecovery(reason: "TCP listener cancelled")
        case .waiting(let error):
            commLog("TCP listener state: waiting reason=\(error.localizedDescription)")
            // ネットワーク切替後に waiting のまま戻らない listener は、既存接続を切らず
            // 待受だけを作り直す。cancelled callback は上の identity check で無視される。
            listener.cancel()
            directListener = nil
            directListenerIsReady = false
            scheduleHostingRecovery(reason: "TCP listener waiting")
        default:
            break
        }
    }

    /// 直接 TCP 接続と対応する疑似 peer 情報をすべて破棄します。
    func stopDirectListener(reason: String) {
        directConnections.values.forEach { $0.cancel() }
        directConnections.removeAll()
        directPeerIDs.removeAll()
        directConnectionIdentifiers.removeAll()
        directLastActivityAt.removeAll()
        heartbeatCapableDirectConnectionIDs.removeAll()
        directHelloSentConnectionIDs.removeAll()
        pendingArtworkRequests.removeAll()
        directListener?.cancel()
        directListener = nil
        directListenerIsReady = false
        refreshConnectedPeers()
        refreshNetworkState()
        commLog("direct listener stopped: \(reason)")
    }

    /// 固定ポートへ入ってきた NWConnection を DirectHostConnection と疑似 peer に結び付けます。
    private func acceptDirectConnection(_ nwConnection: NWConnection) {
        let id = UUID().uuidString
        let shortID = String(id.prefix(4)).uppercased()
        let peer = MCPeerID(displayName: "Direct iPhone \(shortID)")
        let connection = DirectHostConnection(id: id, connection: nwConnection)
        let connectionIdentifier = makeConnectionID(
            deviceIdentity: "pending:\(id)",
            transport: .directTCP
        )

        connection.onStateChange = { [weak self, weak connection] state in
            self?.dispatchToMain {
                guard let connection else { return }
                self?.handleDirectClientStateChange(state, id: connection.id)
            }
        }
        connection.onReceive = { [weak self, weak connection] message in
            self?.dispatchToMain {
                guard let self, let connection else { return }
                self.directLastActivityAt[connection.id] = Date()
                self.handleDirectReceivedMessage(message, connectionID: connection.id)
            }
        }
        connection.onError = { [weak self, weak connection] message in
            self?.dispatchToMain {
                guard let self, let connection else { return }
                self.commLog("direct connection error: id=\(connection.id), error=\(message)")
            }
        }

        directPeerIDs[id] = peer
        directConnections[id] = connection
        directConnectionIdentifiers[id] = connectionIdentifier
        directLastActivityAt[id] = Date()
        commLog(
            "TCP connection accepted: generation=\(connectionIdentifier.generation), " +
            "remote=\(nwConnection.endpoint)"
        )
        connection.start()
    }

    /// 直接 TCP クライアントの接続・切断を connectedPeers に反映します。
    private func handleDirectClientStateChange(_ state: NWConnection.State, id: String) {
        guard let connectionIdentifier = directConnectionIdentifiers[id] else {
            commLog("stale generation callback ignored: transport=directTCP id=\(id)")
            return
        }

        switch state {
        case .ready:
            commLog("TCP connection state: ready generation=\(connectionIdentifier.generation)")
            scheduleDirectAuthenticationTimeout(for: id)
            refreshConnectedPeers()
            refreshNetworkState()
        case .failed(let error):
            commLog(
                "TCP connection state: failed generation=\(connectionIdentifier.generation), " +
                "reason=\(error.localizedDescription)"
            )
            removeDirectConnection(id: id, connectionIdentifier: connectionIdentifier)
        case .cancelled:
            commLog("TCP connection state: cancelled generation=\(connectionIdentifier.generation)")
            removeDirectConnection(id: id, connectionIdentifier: connectionIdentifier)
        case .waiting(let error):
            commLog(
                "TCP connection state: waiting generation=\(connectionIdentifier.generation), " +
                "reason=\(error.localizedDescription)"
            )
        default:
            break
        }
    }

    private func removeDirectConnection(
        id: String,
        connectionIdentifier: ClientConnectionID
    ) {
        if connectionOwnership.isCurrent(connectionIdentifier) {
            removeConnectionOwnership(connectionIdentifier)
        }
        guard directConnectionIdentifiers[id] == connectionIdentifier else {
            commLog(
                "stale generation callback ignored: transport=directTCP " +
                "generation=\(connectionIdentifier.generation)"
            )
            return
        }

        directConnectionIdentifiers.removeValue(forKey: id)
        directConnections.removeValue(forKey: id)
        directPeerIDs.removeValue(forKey: id)
        directLastActivityAt.removeValue(forKey: id)
        heartbeatCapableDirectConnectionIDs.remove(id)
        directHelloSentConnectionIDs.remove(id)
        refreshConnectedPeers()
        refreshNetworkState()
    }

}
