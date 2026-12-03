import AppKit
import Foundation
import Combine
import OSLog
import ApplicationServices
@preconcurrency import MultipeerConnectivity
@preconcurrency import Network

extension HostInteractor {
    // MARK: - Now playing broadcasts

    /// Music の現在状態を取得し、必要に応じて対象 peer または全接続へ送ります。
    func sendNowPlaying(to peer: MCPeerID? = nil) {
        commLog("sendNowPlaying requested to=\(peer?.displayName ?? "all connected peers")")
        guard !isSendingNowPlaying else {
            enqueuePendingNowPlaying(to: peer)
            commLog("sendNowPlaying queued while refresh is already in progress")
            return
        }

        isSendingNowPlaying = true
        performSendNowPlaying(to: peer)
    }

    /// 実際の Now Playing 取得と送信を行います。重複する全体配信は差分がない場合に省略します。
    private func performSendNowPlaying(to peer: MCPeerID?) {
        let shouldPrompt = !hasPromptedMusicAutomation
        music.fetchNowPlayingAsync(previousTrackID: lastTrackID, promptIfNeeded: shouldPrompt) { [weak self] track, error in
            self?.dispatchToMain { [weak self] in
                guard let self else { return }
                self.applyNowPlaying(track, error: error, to: peer)
                self.isSendingNowPlaying = false
                if self.pendingNowPlayingBroadcast {
                    self.pendingNowPlayingBroadcast = false
                    self.sendNowPlaying(to: nil)
                } else if !self.pendingNowPlayingPeers.isEmpty {
                    let next = self.pendingNowPlayingPeers.removeFirst()
                    self.sendNowPlaying(to: next)
                }
            }
        }
    }

    private func applyNowPlaying(_ fetchedTrack: TrackInfo, error: String?, to peer: MCPeerID?) {
        guard isAdvertising else { return }
        let trackInfo = fetchedTrack
        if let trackID = trackInfo.trackID, !trackID.isEmpty {
            lastTrackID = trackID
        }
        currentTrackInfo = trackInfo
        hasPromptedMusicAutomation = true
        if currentTrackInfo.isEmpty, let msg = error {
            if lastErrorMessage != msg {
                lastErrorMessage = msg
            }
        } else {
            lastErrorMessage = nil
        }

        if peer == nil, let lastBroadcastTrackInfo, lastBroadcastTrackInfo == currentTrackInfo {
            commLog("sendNowPlaying skipped: track unchanged for broadcast")
            return
        }

        let outboundTrackInfo = nowPlayingPayload(for: currentTrackInfo, peer: peer)
        send(.nowPlaying(track: outboundTrackInfo), to: peer)
        if peer == nil, currentTrackInfo.artworkBase64?.isEmpty == false {
            sendLightweightNowPlayingToBluetoothPeers(trackInfo: currentTrackInfo)
        }

        if peer == nil {
            lastBroadcastTrackInfo = currentTrackInfo
        }
    }

    /// BLE は低帯域のため、broadcast に artwork が含まれる場合は曲情報だけを別送します。
    private func sendLightweightNowPlayingToBluetoothPeers(trackInfo: TrackInfo) {
        guard !authenticatedBluetoothPeers.isEmpty else { return }
        var lightweight = trackInfo
        lightweight.artworkBase64 = nil
        authenticatedBluetoothPeers.forEach {
            send(.nowPlaying(track: lightweight), to: $0)
        }
    }

    /// 定期ブロードキャストでは、同じ曲の同じジャケットを毎回再送しないようにします。
    private func nowPlayingPayload(for trackInfo: TrackInfo, peer: MCPeerID?) -> TrackInfo {
        if let peer, bluetoothClientIDsByPeerName[peer.displayName] != nil {
            var lightweight = trackInfo
            lightweight.artworkBase64 = nil
            return lightweight
        }

        guard peer == nil,
              let lastBroadcastTrackInfo,
              lastBroadcastTrackInfo.trackID == trackInfo.trackID,
              lastBroadcastTrackInfo.title == trackInfo.title,
              lastBroadcastTrackInfo.artist == trackInfo.artist,
              lastBroadcastTrackInfo.album == trackInfo.album,
              lastBroadcastTrackInfo.artworkBase64 == trackInfo.artworkBase64,
              trackInfo.artworkBase64 != nil else {
            return trackInfo
        }
        var lightweight = trackInfo
        lightweight.artworkBase64 = nil
        return lightweight
    }

    /// Now Playing 取得中に追加要求が来た場合、完了後にもう一度処理するためキューへ積みます。
    private func enqueuePendingNowPlaying(to peer: MCPeerID?) {
        guard let peer else {
            pendingNowPlayingBroadcast = true
            return
        }

        if !pendingNowPlayingPeers.contains(where: { $0.displayName == peer.displayName }) {
            pendingNowPlayingPeers.append(peer)
        }
    }

    func broadcastNowPlaying() { sendNowPlaying(to: nil) }

}
