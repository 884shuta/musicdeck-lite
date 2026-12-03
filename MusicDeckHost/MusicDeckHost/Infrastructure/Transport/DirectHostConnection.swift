import AppKit
import Foundation
import Combine
import OSLog
import ApplicationServices
@preconcurrency import MultipeerConnectivity
@preconcurrency import Network

///
/// 新しい length-prefixed フレームと、古い newline 区切り JSON の両方を受け取れます。
final class DirectHostConnection {
    let id: String
    var isAuthenticated = false
    var authenticatedToken: String?
    var prefersFramedServerMessages = false
    var peerCanSuspendHeartbeat = false
    var onReceive: ((MusicDeckStreamMessage) -> Void)?
    var onStateChange: ((NWConnection.State) -> Void)?
    var onError: ((String) -> Void)?

    let queue: DispatchQueue
    let connection: NWConnection
    private var streamDecoder = MusicDeckStreamDecoder()

    /// 接続ごとに専用キューを作り、Network.framework のコールバックを分離します。
    init(id: String, connection: NWConnection) {
        self.id = id
        self.connection = connection
        self.queue = DispatchQueue(label: "MusicDeckHost.directConnection.\(id)", qos: .userInitiated)
    }

    /// 状態監視と受信ループを開始します。
    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            self?.onStateChange?(state)
        }
        receiveNext()
        connection.start(queue: queue)
    }

    /// 旧形式クライアント向けに JSON の末尾へ改行を付けて送ります。
    func sendLegacyJSON(_ data: Data) {
        var framed = data
        framed.append(0x0A)
        send(framed)
    }

    /// protocol v2 合意後だけ通常メッセージも型付きにし、旧クライアントには newline JSON を保ちます。
    @discardableResult
    func sendServerMessageJSON(_ data: Data) -> Bool {
        if prefersFramedServerMessages {
            return sendFrame(type: .legacyServerMessage, payload: data)
        } else {
            guard data.count <= MusicDeckMessageFrame.maxPayloadLength else {
                onError?("send failed: legacy JSON payload too large")
                return false
            }
            sendLegacyJSON(data)
            return true
        }
    }

    /// 新しい length-prefixed フレームをそのまま送ります。
    @discardableResult
    func sendFrame(type: MusicDeckMessageType, payload: Data) -> Bool {
        guard let frame = try? MusicDeckMessageFrame(type: type, payload: payload).encoded() else {
            return false
        }
        send(frame)
        return true
    }

    func cancel() {
        connection.cancel()
    }

    /// Network.framework の送信完了エラーを切断へ反映します。
    func send(_ data: Data) {
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            guard let self, let error else { return }
            self.onError?("send failed: \(error.localizedDescription)")
            self.cancel()
        })
    }

    private func receiveNext() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                do {
                    try self.streamDecoder.append(data).forEach { self.onReceive?($0) }
                } catch {
                    self.onError?("frame decode failed: \(error.localizedDescription)")
                    self.cancel()
                    return
                }
            }
            if let error {
                self.onError?("receive failed: \(error.localizedDescription)")
                self.cancel()
                return
            }
            if isComplete {
                self.cancel()
                return
            }
            self.receiveNext()
        }
    }
}
