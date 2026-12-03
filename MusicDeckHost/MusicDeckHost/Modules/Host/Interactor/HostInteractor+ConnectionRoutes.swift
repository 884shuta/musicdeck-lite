import AppKit
import Foundation
import Combine
import OSLog
import ApplicationServices
@preconcurrency import MultipeerConnectivity
@preconcurrency import Network

extension HostInteractor {
    /// 表示中の QR が期限切れの場合だけ、認証セッションごと再発行します。
    func refreshExpiredQRConnectionPayload(now: Date = Date()) {
        guard now >= pairingManager.connectionSessionExpiresAt else { return }
        pendingAuthorizationCode = ""
        regeneratePairingCode()
    }

    func refreshQRConnectionPayload() {
        let candidates = LocalIPAddressProvider.candidates()
        let host = candidates.first?.host ?? LocalIPAddressProvider.fetch()
        let port = directTCPPort
        let code = pairingManager.currentMacCode
        let payload = Self.makeQRConnectionPayload(
            host: host,
            port: port,
            code: code,
            transportSecret: pairingManager.connectionTransportSecret,
            peerName: stablePeerName,
            hostCandidates: candidates,
            authSession: pairingManager.connectionSessionID,
            macCode: pairingManager.currentMacCode,
            expiresAt: pairingManager.connectionSessionExpiresAt
        )

        if qrConnectionHost != host {
            qrConnectionHost = host
        }
        if qrConnectionPort != port {
            qrConnectionPort = port
        }
        if pairingCode != code {
            pairingCode = code
        }
        if qrConnectionPayload != payload {
            qrConnectionPayload = payload
        }
        if availableConnectionRoutes != candidates {
            availableConnectionRoutes = candidates
        }
    }

    /// Wi-Fi の切替や Ethernet / USB の抜き差しを検出し、表示中の QR 候補を自動更新します。
    func startNetworkPathMonitoring() {
        let refreshHandler: @Sendable (NWPath) -> Void = { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.commLog("network path change detected")
                self?.scheduleConnectionRouteRefresh()
            }
        }
        networkPathMonitor.pathUpdateHandler = refreshHandler
        wiredPathMonitor.pathUpdateHandler = refreshHandler
        networkPathMonitor.start(queue: networkPathMonitorQueue)
        wiredPathMonitor.start(queue: networkPathMonitorQueue)
    }

    /// 複数 monitor の連続通知をまとめ、インターフェースに IP が付与された後で再取得します。
    private func scheduleConnectionRouteRefresh() {
        connectionRouteRefreshTask?.cancel()
        connectionRouteRefreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            guard let self else { return }
            self.refreshQRConnectionPayload()
            self.revalidateConnectionHosting(reason: "network path changed")
        }
    }

    /// スリープ復帰・IP 変更後に、待受は生きているか、広告は新しいネットワークに出ているかを確認します。
    /// TCP listener は wildcard bind のため ready なら維持し、失われた場合だけ作り直します。
    private func revalidateConnectionHosting(reason: String) {
        guard isAdvertising else { return }

        commLog("connection hosting revalidation: reason=\(reason), peer=\(stablePeerName)")
        if directListener == nil {
            commLog("TCP listener restart requested: reason=\(reason)")
            startDirectListenerIfNeeded()
        } else if !directListenerIsReady {
            commLog("TCP listener is not ready; waiting for current listener state: reason=\(reason)")
        } else {
            commLog("TCP listener remains ready after network change")
        }

        bluetoothHost.updateIdentity(localName: stablePeerName, host: qrConnectionHost, port: qrConnectionPort)

        // IP/インターフェース切替後に接続先の広告を更新する。
        if advertiser != nil {
            stopPeerAdvertiser(reason: "revalidate after \(reason)")
        }
        startPeerAdvertiserIfNeeded()
        refreshQRConnectionPayload()
    }

    /// listener/advertiser の非同期失敗後に、Host がまだ動作中なら再開を試みます。
    func scheduleHostingRecovery(reason: String, delay: TimeInterval = 1) {
        hostingRecoveryTask?.cancel()
        hostingRecoveryTask = Task { @MainActor [weak self] in
            let nanoseconds = UInt64(max(delay, 0) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanoseconds)
            guard !Task.isCancelled, let self, self.isAdvertising else { return }
            self.commLog("connection hosting recovery: reason=\(reason)")
            self.revalidateConnectionHosting(reason: reason)
        }
    }

    #if DEBUG
    /// テストから QR payload の形式を検証するための入口です。
    static func makeQRConnectionPayloadForTesting(
        host: String,
        port: UInt16,
        code: String,
        peerName: String,
        hostCandidates: [LocalIPAddressProvider.Candidate] = []
    ) -> String {
        makeQRConnectionPayload(
            host: host,
            port: port,
            code: code,
            transportSecret: Data(repeating: 0x42, count: MusicDeckTransportSecurity.keyLength),
            peerName: peerName,
            hostCandidates: hostCandidates
        )
    }

    #endif

}
