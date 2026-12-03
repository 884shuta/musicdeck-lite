import AppKit
import Foundation
import Combine
import OSLog
import ApplicationServices
@preconcurrency import MultipeerConnectivity
@preconcurrency import Network

extension HostInteractor {
    // MARK: - Advertising lifecycle

    /// TLS direct TCP と、安全な近距離フォールバックの広告を開始します。
    func startAdvertising() {
        guard !isAdvertising else {
            commLog("startAdvertising ignored: already advertising")
            return
        }
        commLog("startAdvertising requested. peer=\(peerID.displayName), serviceType=\(serviceType)")
        isAdvertising = true
        pairingManager.beginConnectionSession()
        hostingRecoveryTask?.cancel()
        hostingRecoveryTask = nil
        isBonjourPublished = false
        networkPort = directTCPPort
        networkConnectionState = .starting
        refreshQRConnectionPayload()
        lastErrorMessage = nil
        bluetoothHost.updateIdentity(localName: stablePeerName, host: qrConnectionHost, port: qrConnectionPort)
        bluetoothHost.startAdvertising(localName: stablePeerName)
        startDirectListenerIfNeeded()
        startPeerAdvertiserIfNeeded()
        startDirectHeartbeatMonitoring()
        startPolling()
    }

    /// 初回接続や認証失敗時に、ユーザーが QR を確認できるよう設定画面を開きます。
    func presentPairingCodeIfNeeded(reason: String, force: Bool = true) {
        guard force else { return }
        commLog("presenting connection QR: \(reason)")
        requestConnectionSettingsWindow()
    }

    /// direct TCP listener の状態をトップレベルの Published プロパティへ反映します。
    func refreshNetworkState() {
        networkPort = directTCPPort
        isBonjourPublished = directListenerIsReady
        if directListener == nil {
            networkConnectionState = .stopped
        } else {
            networkConnectionState = hasConnectedClients ? .connected : .advertising
        }
        refreshQRConnectionPayload()
    }

    /// Lite の探索とPSK認証済み近距離招待のための広告を維持します。
    func startPeerAdvertiserIfNeeded() {
        guard isAdvertising, advertiser == nil else { return }
        let transportSecret = pairingManager.connectionTransportSecret
        var discoveryInfo = [
            "session": MusicDeckTransportSecurity.discoveryID(for: transportSecret),
            "host": qrConnectionHost,
            "port": String(qrConnectionPort),
            "nearbySecure": "1"
        ]
        if let versionInfo = MacAppVersionInfo.current() {
            discoveryInfo["macVersion"] = versionInfo.version
            discoveryInfo["macVersionCode"] = String(versionInfo.versionCode)
        }
        let advertiser = MCNearbyServiceAdvertiser(
            peer: peerID,
            discoveryInfo: discoveryInfo,
            serviceType: serviceType
        )
        advertiser.delegate = self
        self.advertiser = advertiser
        advertiser.startAdvertisingPeer()
        commLog("advertiser start: peer=\(stablePeerName), serviceType=\(serviceType)")
    }

    /// Multipeer advertiser だけを停止します。接続済みセッションは別管理です。
    func stopPeerAdvertiser(reason: String) {
        guard let advertiser else { return }
        advertiser.stopAdvertisingPeer()
        self.advertiser = nil
        commLog("advertiser stop: reason=\(reason)")
    }

}
