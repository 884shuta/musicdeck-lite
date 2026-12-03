import CryptoKit
import Foundation
@preconcurrency import Network
import Security

enum DirectConnectionState {
    case preparing
    case ready
}

enum DirectIncomingMessage {
    case frame(MusicDeckMessageFrame)
    case legacyJSON(Data)
}

/// Remote と同じく、旧 newline JSON と protocol v2 の frame を両方受信できるようにする。
struct MusicDeckStreamDecoder {
    private enum Mode {
        case undetermined
        case framed
        case newlineJSON
    }

    private var mode = Mode.undetermined
    private var buffer = Data()
    private let newline = Data([0x0A])

    mutating func append(_ data: Data) throws -> [DirectIncomingMessage] {
        buffer.append(data)
        determineModeIfPossible()

        switch mode {
        case .undetermined:
            return []
        case .framed:
            return try MusicDeckMessageFrame.extractFrames(from: &buffer).map(DirectIncomingMessage.frame)
        case .newlineJSON:
            var messages: [DirectIncomingMessage] = []
            while let range = buffer.firstRange(of: newline) {
                let payload = Data(buffer[..<range.lowerBound])
                buffer.removeSubrange(buffer.startIndex..<range.upperBound)
                if !payload.isEmpty {
                    guard payload.count <= MusicDeckMessageFrame.maxPayloadLength else {
                        throw MusicDeckFrameError.payloadTooLarge
                    }
                    messages.append(.legacyJSON(payload))
                }
            }
            guard buffer.count <= MusicDeckMessageFrame.maxPayloadLength else {
                throw MusicDeckFrameError.payloadTooLarge
            }
            return messages
        }
    }

    private mutating func determineModeIfPossible() {
        guard mode == .undetermined else { return }
        if buffer.count >= 4 {
            let length = buffer.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            mode = (length > 0 && length <= UInt32(MusicDeckMessageFrame.maxPayloadLength + 1))
                ? .framed
                : .newlineJSON
        } else if buffer.contains(0x0A) {
            mode = .newlineJSON
        }
    }
}

protocol DirectRemoteConnecting: AnyObject {
    var onStateChange: ((DirectConnectionState) -> Void)? { get set }
    var onDiagnostic: ((String) -> Void)? { get set }
    var onMessage: ((DirectIncomingMessage) -> Void)? { get set }
    var onDisconnect: ((Error?) -> Void)? { get set }
    func start()
    func send(_ data: Data, type: MusicDeckMessageType)
    func cancel()
}

/// Remote の DirectRemoteConnection を Lite 用に切り出した TCP ラッパー。
final class DirectRemoteConnection: DirectRemoteConnecting {
    var onStateChange: ((DirectConnectionState) -> Void)?
    var onDiagnostic: ((String) -> Void)?
    var onMessage: ((DirectIncomingMessage) -> Void)?
    var onDisconnect: ((Error?) -> Void)?

    private let queue = DispatchQueue(label: "MusicDeckLite.DirectConnection", qos: .userInitiated)
    private let connection: NWConnection
    private var streamDecoder = MusicDeckStreamDecoder()
    private var isTerminated = false
    private var didBecomeReady = false
    private var pathLossCheck: DispatchWorkItem?

    init(host: String, port: UInt16, transportSecret: Data, usesPlainTCP: Bool = false, usesWindowsTLS: Bool = false, certificateFingerprint: String? = nil) {
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        tcpOptions.enableKeepalive = true
        tcpOptions.keepaliveIdle = 30
        tcpOptions.keepaliveInterval = 10
        tcpOptions.keepaliveCount = 3

        let parameters: NWParameters = usesPlainTCP
            ? NWParameters(tls: nil, tcp: tcpOptions)
            : usesWindowsTLS
            ? Self.windowsTLSParameters(tcp: tcpOptions, expectedFingerprint: certificateFingerprint)
            : MusicDeckTransportSecurity.parameters(secret: transportSecret, tcp: tcpOptions)
        parameters.includePeerToPeer = true
        connection = NWConnection(
            host: NWEndpoint.Host(host),
            port: NWEndpoint.Port(rawValue: port) ?? 17650,
            using: parameters
        )
    }

    private static func windowsTLSParameters(tcp: NWProtocolTCP.Options, expectedFingerprint: String?) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        guard let expectedFingerprint, expectedFingerprint.count == 64 else {
            return NWParameters(tls: tls, tcp: tcp)
        }
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trust, complete in
            let trust = sec_trust_copy_ref(trust).takeRetainedValue()
            guard let certificates = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
                  let certificate = certificates.first,
                  let data = SecCertificateCopyData(certificate) as Data? else {
                complete(false)
                return
            }
            let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            complete(actual.caseInsensitiveCompare(expectedFingerprint) == .orderedSame)
        }, DispatchQueue.global(qos: .userInitiated))
        return NWParameters(tls: tls, tcp: tcp)
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            self?.handleStateChange(state)
        }
        connection.viabilityUpdateHandler = { [weak self] viable in
            self?.updateViability(viable)
        }
        connection.start(queue: queue)
        receiveNext()
    }

    func send(_ data: Data, type: MusicDeckMessageType) {
        let encoded: Data
        do {
            encoded = try MusicDeckMessageFrame(type: type, payload: data).encoded()
        } catch {
            terminate(with: error)
            return
        }

        connection.send(content: encoded, completion: .contentProcessed { [weak self] error in
            guard let self, let error else { return }
            self.queue.async { self.terminate(with: error) }
        })
    }

    func cancel() {
        queue.async {
            self.terminate(with: nil)
        }
    }

    private func handleStateChange(_ state: NWConnection.State) {
        guard !isTerminated else { return }
        switch state {
        case .setup:
            onDiagnostic?("ネットワーク接続を初期化")
            onStateChange?(.preparing)
        case .preparing:
            onDiagnostic?("TCP/TLS接続を準備中")
            onStateChange?(.preparing)
        case .waiting(let error):
            onDiagnostic?("ネットワーク接続を待機: \(error.localizedDescription)")
            onStateChange?(.preparing)
        case .ready:
            didBecomeReady = true
            onStateChange?(.ready)
        case .failed(let error):
            terminate(with: error)
        case .cancelled:
            terminate(with: nil)
        @unknown default:
            break
        }
    }

    private func updateViability(_ viable: Bool) {
        guard !isTerminated, didBecomeReady else { return }
        if viable {
            pathLossCheck?.cancel()
            pathLossCheck = nil
        } else if pathLossCheck == nil {
            let check = DispatchWorkItem { [weak self] in
                self?.terminate(with: NWError.posix(.ENETDOWN))
            }
            pathLossCheck = check
            queue.asyncAfter(deadline: .now() + .milliseconds(750), execute: check)
        }
    }

    private func receiveNext() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            self.queue.async {
                guard !self.isTerminated else { return }
                if let data, !data.isEmpty {
                    do {
                        try self.streamDecoder.append(data).forEach { self.onMessage?($0) }
                    } catch {
                        self.terminate(with: error)
                        return
                    }
                }
                if let error {
                    self.terminate(with: error)
                } else if isComplete {
                    self.terminate(with: nil)
                } else {
                    self.receiveNext()
                }
            }
        }
    }

    private func terminate(with error: Error?) {
        guard !isTerminated else { return }
        isTerminated = true
        pathLossCheck?.cancel()
        pathLossCheck = nil
        connection.cancel()
        onDisconnect?(error)
    }
}
