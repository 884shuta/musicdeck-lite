import CryptoKit
import Foundation

/// PSK-authenticated Multipeer fallback. No credential is sent in discovery or plaintext.
enum MusicDeckNearbySecurity {
    enum Failure: Error { case invalidMessage, expiredInvitation, replay, oversizedMessage }
    struct Invitation: Codable {
        let version: Int
        let clientNonce: UUID
        let createdAt: Date
        init() { version = 1; clientNonce = UUID(); createdAt = Date() }
    }
    struct Welcome: Codable {
        let clientNonce: UUID
        let hostNonce: UUID
    }
    static let invitationHeader = Data("MDN1".utf8)
    static let maximumMessageSize = 5 * 1024 * 1024

    static func sealInvitation(_ invitation: Invitation, secret: Data, transport: String = "nearby") throws -> Data {
        try invitationHeader + seal(JSONEncoder().encode(invitation), secret: secret, purpose: transport == "nearby" ? "invitation-v1" : "\(transport)-invitation-v1")
    }
    static func openInvitation(_ data: Data, secret: Data, now: Date = Date(), transport: String = "nearby") throws -> Invitation {
        guard data.count <= 1024, data.starts(with: invitationHeader) else { throw Failure.invalidMessage }
        let value = try JSONDecoder().decode(Invitation.self, from: open(Data(data.dropFirst(invitationHeader.count)), secret: secret, purpose: transport == "nearby" ? "invitation-v1" : "\(transport)-invitation-v1"))
        guard value.version == 1 else { throw Failure.invalidMessage }
        guard abs(now.timeIntervalSince(value.createdAt)) <= 60 else { throw Failure.expiredInvitation }
        return value
    }
    static func sealWelcome(_ value: Welcome, secret: Data, transport: String = "nearby") throws -> Data {
        try seal(JSONEncoder().encode(value), secret: secret, purpose: transport == "nearby" ? "welcome-v1" : "\(transport)-welcome-v1")
    }
    static func openWelcome(_ data: Data, secret: Data, clientNonce: UUID, transport: String = "nearby") throws -> Welcome {
        guard data.count <= 1024 else { throw Failure.oversizedMessage }
        let value = try JSONDecoder().decode(Welcome.self, from: open(data, secret: secret, purpose: transport == "nearby" ? "welcome-v1" : "\(transport)-welcome-v1"))
        guard value.clientNonce == clientNonce else { throw Failure.invalidMessage }
        return value
    }
    private static func seal(_ data: Data, secret: Data, purpose: String) throws -> Data {
        guard secret.count == 32 else { throw Failure.invalidMessage }
        return try AES.GCM.seal(data, using: SymmetricKey(data: secret), authenticating: Data(purpose.utf8)).combined!
    }
    private static func open(_ data: Data, secret: Data, purpose: String) throws -> Data {
        guard secret.count == 32 else { throw Failure.invalidMessage }
        return try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: SymmetricKey(data: secret), authenticating: Data(purpose.utf8))
    }

    /// Each host challenge produces fresh directional keys. Reliable packets reject repeats and reordering.
    final class Channel: @unchecked Sendable {
        private let outgoingKey: SymmetricKey
        private let incomingKey: SymmetricKey
        private var outgoingCounter: UInt64 = 0
        private var incomingCounter: UInt64 = 0
        private let lock = NSLock()

        init(secret: Data, welcome: Welcome, isHost: Bool, transport: String = "nearby") {
            let salt = Data((welcome.clientNonce.uuidString + welcome.hostNonce.uuidString).utf8)
            func key(_ direction: String) -> SymmetricKey {
                HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), salt: salt,
                                      info: Data(("musicdeck-\(transport)-v1-" + direction).utf8), outputByteCount: 32)
            }
            outgoingKey = key(isHost ? "host-to-client" : "client-to-host")
            incomingKey = key(isHost ? "client-to-host" : "host-to-client")
        }
        func seal(_ plaintext: Data) throws -> Data {
            lock.lock(); defer { lock.unlock() }
            guard plaintext.count <= MusicDeckNearbySecurity.maximumMessageSize else { throw Failure.oversizedMessage }
            guard outgoingCounter < UInt64.max else { throw Failure.invalidMessage }
            let next = outgoingCounter + 1
            let header = withUnsafeBytes(of: next.bigEndian) { Data($0) }
            let box = try AES.GCM.seal(plaintext, using: outgoingKey, authenticating: header)
            outgoingCounter = next
            return header + box.combined!
        }
        func open(_ packet: Data) throws -> Data {
            lock.lock(); defer { lock.unlock() }
            guard packet.count >= 36, packet.count <= MusicDeckNearbySecurity.maximumMessageSize + 36 else { throw Failure.oversizedMessage }
            let header = Data(packet.prefix(8))
            let counter = header.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
            guard incomingCounter < UInt64.max, counter == incomingCounter + 1 else { throw Failure.replay }
            let plaintext = try AES.GCM.open(AES.GCM.SealedBox(combined: Data(packet.dropFirst(8))), using: incomingKey, authenticating: header)
            incomingCounter = counter
            return plaintext
        }
    }
}
