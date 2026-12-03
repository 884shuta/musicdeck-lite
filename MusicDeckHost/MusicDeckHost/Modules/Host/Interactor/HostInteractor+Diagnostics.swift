import AppKit
import Foundation
import Combine
import OSLog
import ApplicationServices
@preconcurrency import MultipeerConnectivity
@preconcurrency import Network

extension HostInteractor {
    /// 通信ログを unified logging へ出します。秘密値は存在と長さだけを記録します。
    func commLog(_ message: @autoclosure () -> String) {
        let value = message()
        communicationLogger.info("\(value, privacy: .public)")
    }

    /// カスタマイズ周りの動作を Console ではなく標準出力にも必ず出します。
    func debugToken(_ token: String?) -> String {
        guard let token, !token.isEmpty else { return "nil" }
        return "present(len:\(token.count))"
    }

    /// 全 transport で同じ失敗コードを返すための認証エラー分類です。
    func authenticationFailure(for auth: MusicDeckAuthRequestPayload) -> (code: String, message: String) {
        if auth.token?.isEmpty == false {
            return (
                "token_invalid",
                "The saved pairing token is no longer valid. Scan the connection QR code to pair again."
            )
        }
        if auth.pairingCode?.isEmpty == false {
            if auth.pairingSessionID != nil {
                return ("approval_required", "Mac側で6桁コードを入力して許可してください。")
            }
            return ("pairing_code_invalid", "The pairing code is invalid or has expired.")
        }
        return ("authentication_required", "A pairing code or saved pairing token is required.")
    }

    /// カスタマイズ関連の iPhone 受信メッセージを、token/Base64 全文を出さずに構造化して表示します。
    nonisolated func dispatchToMain(_ action: @escaping @MainActor () -> Void) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                action()
            }
        }
    }

    /// 少し待ってから MainActor で処理したい場面に使います。
    nonisolated func dispatchToMain(after delay: TimeInterval, _ action: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            MainActor.assumeIsolated {
                action()
            }
        }
    }

    /// QR は公開探索 ID、認証コード、TLS 事前共有鍵を別々に載せます。
    static func makeQRConnectionPayload(
        host: String,
        port: UInt16,
        code: String,
        transportSecret: Data?,
        peerName: String,
        hostCandidates: [LocalIPAddressProvider.Candidate],
        authSession: String? = nil,
        macCode: String? = nil,
        expiresAt: Date? = nil
    ) -> String {
        // 接続先は Multipeer discoveryInfo から取得します。引数は呼び出し元との互換のため維持します。
        _ = (host, port, peerName, hostCandidates)
        var components = URLComponents()
        components.scheme = "musicdeck"
        components.host = "connect"
        guard let transportSecret else { return "" }
        components.queryItems = [
            URLQueryItem(name: "session", value: MusicDeckTransportSecurity.discoveryID(for: transportSecret)),
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "psk", value: MusicDeckTransportSecurity.urlSafeBase64(transportSecret)),
            URLQueryItem(name: "authSession", value: authSession),
            URLQueryItem(name: "macCode", value: macCode),
            URLQueryItem(name: "expires", value: expiresAt.map { String(Int($0.timeIntervalSince1970)) })
        ]

        if let url = components.url {
            return url.absoluteString
        }

        return ""
    }

    /// 接続方式ごとのコールバックを束ね、保存済みレイアウトと通知監視を初期化します。
}
