import AppKit
import Foundation
import Combine
import OSLog
import ApplicationServices
@preconcurrency import MultipeerConnectivity
@preconcurrency import Network

/// Multipeer の招待受付と advertiser 失敗を MainActor 側へ橋渡しします。
extension HostInteractor: MCNearbyServiceAdvertiserDelegate {
    /// Only a fresh encrypted PSK invitation can enter the encrypted nearby channel.
    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peer: MCPeerID, withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        guard let context, context.starts(with: MusicDeckNearbySecurity.invitationHeader) else {
            invitationHandler(false, nil)
            return
        }
        dispatchToMain {
            guard self.isAdvertising, advertiser === self.advertiser,
                  let secret = Optional(self.pairingManager.connectionTransportSecret),
                  let invitation = try? MusicDeckNearbySecurity.openInvitation(context, secret: secret),
                  !self.pendingInvitationPeers.contains(peer.displayName),
                  !self.session.connectedPeers.contains(where: { $0.displayName == peer.displayName }) else {
                invitationHandler(false, nil)
                self.commLog("Untrusted or duplicate nearby invitation rejected")
                return
            }
            let session = self.sessionForInvitation(from: peer.displayName)
            let welcome = MusicDeckNearbySecurity.Welcome(clientNonce: invitation.clientNonce, hostNonce: UUID())
            let channel = MusicDeckNearbySecurity.Channel(secret: secret, welcome: welcome, isHost: true)
            self.nearbySecureChannels[peer] = channel
            self.nearbyWelcomes[peer] = welcome
            self.multipeerConnectionIdentifiersByPeerName[peer.displayName] = self.makeConnectionID(
                deviceIdentity: invitation.clientNonce.uuidString, transport: .multipeer
            )
            session.delegate = self
            invitationHandler(true, session)
            self.commLog("PSK-authenticated nearby invitation accepted: peer=\(peer.displayName)")
            self.dispatchToMain(after: 15) {
                guard self.session === session, self.nearbySecureChannels[peer] === channel,
                      !self.authenticatedMultipeerPeerNames.contains(peer.displayName) else { return }
                session.cancelConnectPeer(peer)
                self.nearbySecureChannels.removeValue(forKey: peer)
                self.nearbyWelcomes.removeValue(forKey: peer)
                self.pendingInvitationPeers.remove(peer.displayName)
            }
        }
    }

    /// advertiser 開始に失敗した場合は UI にエラーを表示します。
    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: any Error) {
        dispatchToMain {
            guard advertiser === self.advertiser else { return }
            self.lastErrorMessage = L10n.tr("接続待機状態開始失敗: %@", error.localizedDescription)
            self.commLog("advertiser failed: reason=\(error.localizedDescription)")
            self.advertiser = nil
            if self.isAdvertising {
                self.dispatchToMain(after: 3) {
                    guard self.isAdvertising, self.advertiser == nil else { return }
                    self.startPeerAdvertiserIfNeeded()
                }
            }
        }
    }
}

/// Multipeer セッションの接続状態と受信データをホストサービスへ戻します。
extension HostInteractor: MCSessionDelegate {
    /// 接続完了時に初回同期を送り、切断時には再広告を予約します。
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        dispatchToMain {
            guard session === self.session else {
                self.commLog(
                    "stale generation callback ignored: transport=multipeer, " +
                    "peer=\(peerID.displayName), state=\(state.rawValue)"
                )
                return
            }
            if state != .connecting { self.pendingInvitationPeers.remove(peerID.displayName) }
            let connectionID = self.multipeerConnectionIdentifiersByPeerName[peerID.displayName]
            self.commLog(
                "MCSession state: peer=\(peerID.displayName), state=\(state.rawValue), " +
                "generation=\(connectionID?.generation.description ?? "unknown")"
            )
            if state == .connected {
                guard let welcome = self.nearbyWelcomes[peerID],
                      let secret = Optional(self.pairingManager.connectionTransportSecret),
                      let packet = try? MusicDeckNearbySecurity.sealWelcome(welcome, secret: secret) else {
                    session.cancelConnectPeer(peerID)
                    return
                }
                self.outgoingSendQueue.async {
                    try? session.send(packet, toPeers: [peerID], with: .reliable)
                }
            } else if state == .notConnected {
                self.nearbySecureChannels.removeValue(forKey: peerID)
                self.nearbyWelcomes.removeValue(forKey: peerID)
                if let connectionID {
                    self.removeConnectionOwnership(connectionID)
                    if self.multipeerConnectionIdentifiersByPeerName[peerID.displayName] == connectionID {
                        self.multipeerConnectionIdentifiersByPeerName.removeValue(forKey: peerID.displayName)
                    }
                } else {
                    self.commLog(
                        "stale generation callback ignored: transport=multipeer, " +
                        "peer=\(peerID.displayName)"
                    )
                }
                self.authenticatedMultipeerPeerNames.remove(peerID.displayName)
                self.authenticatedMultipeerTokensByPeerName.removeValue(forKey: peerID.displayName)
                self.refreshConnectedPeers()
                if self.isAdvertising, self.session.connectedPeers.isEmpty {
                    self.dispatchToMain(after: 0.7) {
                        guard self.isAdvertising,
                              self.session.connectedPeers.isEmpty,
                              self.pendingInvitationPeers.isEmpty else { return }
                        self.resetSessionForNextInvitation(reason: "peer not connected")
                    }
                }
            }
        }
    }

    /// 受信 JSON を MainActor 側で ClientMessage として処理します。
    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        dispatchToMain {
            guard session === self.session else {
                self.commLog(
                    "stale generation callback ignored: transport=multipeer, " +
                    "peer=\(peerID.displayName), bytes=\(data.count)"
                )
                return
            }
            self.commLog(
                "receive: transport=multipeer, peer=\(peerID.displayName), bytes=\(data.count)"
            )
            guard let channel = self.nearbySecureChannels[peerID],
                  let plaintext = try? channel.open(data) else {
                self.commLog("Invalid or replayed nearby packet rejected")
                session.cancelConnectPeer(peerID)
                return
            }
            self.handleReceivedData(plaintext, from: peerID)
        }
    }

    /// このアプリでは stream/resource 転送は使わないため、delegate 要件だけ満たします。
    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: (any Error)?) {}
}
