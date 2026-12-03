import AppKit
import Foundation
import Combine
import OSLog
import ApplicationServices
@preconcurrency import MultipeerConnectivity
@preconcurrency import Network

extension HostInteractor {

    /// すべての接続方式から来る Lite メッセージを振り分けます。
    func handleClientMessage(_ message: ClientMessage, from peer: MCPeerID) {
        if message.type == "nearbyAuth" {
            authenticateNearbyClient(message, peer: peer)
            return
        }

        let message = message.withTokenIfMissing(authenticatedToken(for: peer))
        guard isAuthorized(token: message.token, for: peer) else {
            send(.codedError(message: "Unauthorized", code: "unauthorized"), to: peer)
            return
        }
        switch message.type {
        case "command":
            handleCommandMessage(message, from: peer)
        case "artworkRequest":
            handleArtworkRequestMessage(message, from: peer)
        case "macUpdateRequirement":
            // 既存の Lite クライアントが通知するバージョン情報を受理します。
            break
        default:
            send(.codedError(message: "Unsupported message type", code: "invalid_request"), to: peer)
        }
    }

    private func authenticateNearbyClient(_ msg: ClientMessage, peer: MCPeerID) {
        guard nearbySecureChannels[peer] != nil,
              session.connectedPeers.contains(peer),
              !authenticatedMultipeerPeerNames.contains(peer.displayName) else { return }
        if let token = msg.token, pairingManager.isValid(token: token) {
            let authenticatedPeer = markPeerAuthenticated(peer, token: token)
            send(.pairingSuccess(token: token), to: authenticatedPeer)
            sendMacVersion(to: authenticatedPeer)
            sendNowPlaying(to: authenticatedPeer)
        } else if let code = msg.pairingCode,
                  msg.pairingSessionID != nil
                    ? pairingManager.consumeApprovedClientCode(code, sessionID: msg.pairingSessionID)
                    : pairingManager.verify(code: code) {
            completePairing(for: peer, clientName: msg.clientName)
        } else if let code = msg.pairingCode,
                  msg.pairingSessionID == pairingManager.connectionSessionID,
                  pairingManager.isConnectionSessionActive,
                  pairingManager.isValidClientCode(code) {
            send(.codedError(message: "Mac側で6桁コードを入力して許可してください。", code: "approval_required"), to: peer)
            return
        } else {
            send(.codedError(message: "認証に失敗しました。MacのQRを読み直してください。", code: "unauthorized"), to: peer)
            return
        }
    }

    /// Multipeer と legacy JSON の artworkRequest を typed TCP と同じ共通処理へ渡します。
    func handleArtworkRequestMessage(_ msg: ClientMessage, from peer: MCPeerID) {
        guard let request = msg.artworkRequestPayload else {
            send(
                .codedError(
                    message: "Invalid artwork request payload.",
                    code: "invalid_request"
                ),
                to: peer
            )
            return
        }
        handleArtworkRequest(request, from: peer, target: .serverMessage(peer: peer))
    }

    /// 認証と現在曲照合を行い、同じ曲への並行要求を一つの画像取得へまとめます。
    func handleArtworkRequest(
        _ request: MusicDeckArtworkRequestPayload,
        from peer: MCPeerID,
        target: ArtworkResponseTarget
    ) {
        guard isAuthorized(token: request.token, for: peer) else {
            commLog(
                "artwork request rejected: peer=\(peer.displayName), " +
                "titleLength=\(request.title.count), authorized=false"
            )
            sendArtworkError(
                code: "unauthorized",
                message: "Unauthorized",
                request: request,
                target: target
            )
            return
        }
        guard let identity = MusicDeckArtworkTrackIdentity(track: currentTrackInfo),
              identity.matches(request) else {
            commLog(
                "artwork request unavailable: peer=\(peer.displayName), " +
                "titleLength=\(request.title.count), currentTrackMatches=false"
            )
            sendArtworkUnavailable(for: request, target: target)
            return
        }

        let recipient = PendingArtworkRecipient(request: request, target: target)
        let shouldStartArtworkFetch = pendingArtworkRequests.enqueue(recipient, for: identity)
        if !shouldStartArtworkFetch {
            commLog(
                "artwork request coalesced: peer=\(peer.displayName), " +
                "titleLength=\(request.title.count)"
            )
            return
        }

        let expectedTrack = currentTrackInfo
        commLog(
            "artwork request started: peer=\(peer.displayName), " +
            "titleLength=\(request.title.count), artistLength=\(request.artist.count), " +
            "albumLength=\(request.album.count)"
        )
        music.requestArtwork(
            for: expectedTrack,
            preferredArtworkBase64: expectedTrack.artworkBase64
        ) { [weak self] imageData in
            self?.dispatchToMain {
                self?.completeArtworkRequest(identity: identity, imageData: imageData)
            }
        }
    }

    /// 取得完了時の現在曲が要求開始時と同じ場合だけ、待機中の全要求へ同じ画像を返します。
    private func completeArtworkRequest(
        identity: MusicDeckArtworkTrackIdentity,
        imageData: Data?
    ) {
        guard let recipients = pendingArtworkRequests.takeRecipients(for: identity) else {
            return
        }
        guard identity.matches(currentTrackInfo),
              let imageData,
              !imageData.isEmpty,
              imageData.count <= MusicDeckArtworkLimits.maxImageDataLength else {
            commLog(
                "artwork request completed: titleLength=\(identity.title.count), " +
                "imageBytes=\(imageData?.count ?? 0), success=false"
            )
            recipients.forEach {
                sendArtworkUnavailable(for: $0.request, target: $0.target)
            }
            return
        }

        let artworkBase64 = imageData.base64EncodedString()
        currentTrackInfo.artworkBase64 = artworkBase64
        var successCount = 0
        for recipient in recipients {
            let payload = MusicDeckArtworkDataPayload(
                title: recipient.request.title,
                artist: recipient.request.artist,
                album: recipient.request.album,
                artworkBase64: artworkBase64
            )
            if sendArtworkData(
                payload,
                imageByteCount: imageData.count,
                requestToken: recipient.request.token,
                target: recipient.target
            ) {
                successCount += 1
            } else {
                sendArtworkUnavailable(for: recipient.request, target: recipient.target)
            }
        }
        commLog(
            "artwork request completed: titleLength=\(identity.title.count), " +
            "imageBytes=\(imageData.count), success=\(successCount == recipients.count), " +
            "responses=\(successCount)/\(recipients.count)"
        )
    }

    /// 接続方式ごとの artworkData wire 形式を選び、送信直前にも認証状態を確認します。
    @discardableResult
    private func sendArtworkData(
        _ payload: MusicDeckArtworkDataPayload,
        imageByteCount: Int,
        requestToken: String,
        target: ArtworkResponseTarget
    ) -> Bool {
        switch target {
        case .direct(let connectionID):
            guard let connection = directConnections[connectionID],
                  connection.isAuthenticated,
                  connection.authenticatedToken == requestToken,
                  let data = try? JSONEncoder().encode(payload),
                  data.count <= MusicDeckMessageFrame.maxPayloadLength else {
                return false
            }
            let sent = connection.sendFrame(type: .artworkData, payload: data)
            commLog(
                "artwork response: transport=direct, titleLength=\(payload.title.count), " +
                "imageBytes=\(imageByteCount), payloadBytes=\(data.count), success=\(sent)"
            )
            return sent
        case .serverMessage(let peer):
            guard isAuthorized(token: requestToken, for: peer) else { return false }
            let message = ServerMessage.artworkData(payload: payload)
            guard let encoded = try? JSONEncoder().encode(message),
                  encoded.count <= MusicDeckMessageFrame.maxPayloadLength else {
                return false
            }
            return send(message, to: peer)
        }
    }

    /// 画像不在・取得失敗・曲変更では接続を維持し、再要求可能なエラーだけを返します。
    private func sendArtworkUnavailable(
        for request: MusicDeckArtworkRequestPayload,
        target: ArtworkResponseTarget
    ) {
        sendArtworkError(
            code: "artwork_unavailable",
            message: "Artwork is unavailable for the requested track.",
            request: request,
            target: target
        )
    }

    private func sendArtworkError(
        code: String,
        message: String,
        request: MusicDeckArtworkRequestPayload,
        target: ArtworkResponseTarget
    ) {
        switch target {
        case .direct(let connectionID):
            sendDirectError(code: code, message: message, to: connectionID)
        case .serverMessage(let peer):
            send(.codedError(message: message, code: code), to: peer)
        }
    }
}
