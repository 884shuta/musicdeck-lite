import AppKit
import Foundation
import Combine
import OSLog
import ApplicationServices
@preconcurrency import MultipeerConnectivity
@preconcurrency import Network

extension HostInteractor {
    /// TCP、Bluetooth LE、暗号化された Multipeer セッションへ Lite の JSON を送ります。
    @discardableResult
    func send(_ message: ServerMessage, to peer: MCPeerID? = nil) -> Bool {
        let directTargets: [DirectHostConnection]
        let bluetoothTargetIDs: [String]
        let hasDeferredBluetoothBroadcast: Bool
        let targets: [MCPeerID]
        if let peer {
            if let directConnection = directConnection(matching: peer) {
                guard directConnection.isAuthenticated || message.canSendWithoutAuthentication else {
                    commLog("send skipped: direct peer unauthenticated. peer=\(peer.displayName), message=\(message.logName)")
                    return false
                }
                directTargets = [directConnection]
                bluetoothTargetIDs = []
                hasDeferredBluetoothBroadcast = false
                targets = []
            } else if let clientID = bluetoothClientIDsByPeerName[peer.displayName] {
                guard bluetoothAuthenticatedTokensByPeerName[peer.displayName] != nil || message.canSendWithoutAuthentication else {
                    commLog("send skipped: bluetooth peer unauthenticated. peer=\(peer.displayName), message=\(message.logName)")
                    return false
                }
                directTargets = []
                bluetoothTargetIDs = [clientID]
                hasDeferredBluetoothBroadcast = false
                targets = []
            } else {
                guard let connectedPeer = session.connectedPeers.first(where: { $0 == peer || $0.displayName == peer.displayName }) else {
                    commLog("send skipped: peer not connected. peer=\(peer.displayName), message=\(message.logName)")
                    return false
                }
                guard authenticatedMultipeerPeerNames.contains(connectedPeer.displayName) || message.canSendWithoutAuthentication else {
                    commLog("send skipped: multipeer peer unauthenticated. peer=\(peer.displayName), message=\(message.logName)")
                    return false
                }
                directTargets = []
                bluetoothTargetIDs = []
                hasDeferredBluetoothBroadcast = false
                targets = [connectedPeer]
            }
        } else {
            let authenticatedDirectIDs = directConnections.compactMap { id, connection -> String? in
                guard connection.isAuthenticated,
                      let connectionID = directConnectionIdentifiers[id],
                      connectionOwnership.isPrimary(connectionID) else {
                    return nil
                }
                return id
            }
            directTargets = authenticatedDirectIDs.compactMap { directConnections[$0] }
            let bluetoothPeers = authenticatedBluetoothPeers
            hasDeferredBluetoothBroadcast = message.requiresLightweightBluetoothBroadcastForBLE && !bluetoothPeers.isEmpty
            bluetoothTargetIDs = hasDeferredBluetoothBroadcast
                ? []
                : bluetoothPeers.compactMap { bluetoothClientIDsByPeerName[$0.displayName] }
            targets = authenticatedMultipeerPeers.filter { peer in
                guard let connectionID = multipeerConnectionIdentifiersByPeerName[peer.displayName] else {
                    return false
                }
                return connectionOwnership.isPrimary(connectionID)
            }
        }
        guard !targets.isEmpty || !directTargets.isEmpty || !bluetoothTargetIDs.isEmpty || hasDeferredBluetoothBroadcast else {
            commLog("send skipped: no connected peers. message=\(message.logName)")
            return false
        }

        let session = session
        let messageName = message.logName
        let bluetoothTargetNames = bluetoothTargetIDs.compactMap { bluetoothPeerIDs[$0]?.displayName }
        let targetNames = targets.map(\.displayName) + directTargets.compactMap { directPeerIDs[$0.id]?.displayName } + bluetoothTargetNames
        let modeDescription = "reliable"
        let data: Data
        do {
            data = try JSONEncoder().encode(message)
        } catch {
            lastErrorMessage = L10n.tr("送信データ作成失敗: %@", error.localizedDescription)
            commLog("send encoding failed: \(error.localizedDescription)")
            return false
        }
        guard data.count <= MusicDeckMessageFrame.maxPayloadLength else {
            lastErrorMessage = L10n.tr("送信データが大きすぎます: %d bytes", data.count)
            commLog(
                "send skipped: type=\(message.logName), bytes=\(data.count), " +
                "limit=\(MusicDeckMessageFrame.maxPayloadLength)"
            )
            return false
        }

        let directSendResults = directTargets.map { $0.sendServerMessageJSON(data) }
        if !directTargets.isEmpty {
            let succeeded = directSendResults.filter { $0 }.count
            commLog(
                "send: type=\(message.logName), transport=directTCP, " +
                "bytes=\(data.count), targets=\(directTargets.count), success=\(succeeded)/\(directTargets.count)"
            )
        }
        let bluetoothData: Data? = bluetoothTargetIDs.isEmpty ? nil : message.bluetoothRepresentation.flatMap { try? JSONEncoder().encode($0) }
        let bluetoothTargetIDsWithinLimit: [String]
        if let bluetoothData, bluetoothData.count <= BluetoothMusicDeckHostService.maxPayloadLength {
            bluetoothTargetIDsWithinLimit = bluetoothTargetIDs
        } else {
            bluetoothTargetIDsWithinLimit = []
            if !bluetoothTargetIDs.isEmpty { commLog("BLE message could not fit the transfer limit: \(message.logName)") }
        }
        let bluetoothSendResults = bluetoothTargetIDsWithinLimit.map {
            bluetoothHost.sendEncodedServerMessage(bluetoothData ?? Data(), to: $0, kind: message.logName)
        }
        if !bluetoothTargetIDsWithinLimit.isEmpty {
            let succeeded = bluetoothSendResults.filter { $0 }.count
            commLog(
                "send: type=\(message.logName), transport=bluetoothLE, " +
                "bytes=\(bluetoothData?.count ?? 0), targets=\(bluetoothTargetIDsWithinLimit.count), " +
                "success=\(succeeded)/\(bluetoothTargetIDsWithinLimit.count)"
            )
        }

        guard !targets.isEmpty else {
            let immediateTransportsSucceeded = directSendResults.allSatisfy { $0 }
                && bluetoothSendResults.count == bluetoothTargetIDs.count
                && bluetoothSendResults.allSatisfy { $0 }
            return immediateTransportsSucceeded || hasDeferredBluetoothBroadcast
        }

        let secureTargets = targets.compactMap { peer -> (MCPeerID, MusicDeckNearbySecurity.Channel)? in
            guard let channel = nearbySecureChannels[peer] else { return nil }
            return (peer, channel)
        }
        guard secureTargets.count == targets.count else { return false }
        outgoingSendQueue.async { [weak self] in
            do {
                for (peer, channel) in secureTargets {
                    try session.send(channel.seal(data), toPeers: [peer], with: .reliable)
                }
                Task { @MainActor [weak self] in
                    self?.commLog(
                        "send: type=\(messageName), transport=multipeer, " +
                        "bytes=\(data.count), mode=\(modeDescription), peers=\(targetNames)"
                    )
                }
            } catch {
                Task { @MainActor [weak self] in
                    self?.lastErrorMessage = L10n.tr("送信失敗: %@", error.localizedDescription)
                    self?.commLog(
                        "send failed: type=\(messageName), transport=multipeer, " +
                        "reason=\(error.localizedDescription)"
                    )
                }
            }
        }
        return true
    }

}
