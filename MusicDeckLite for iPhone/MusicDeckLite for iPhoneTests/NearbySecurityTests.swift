import Foundation
import Testing
@testable import MusicDeckLite_for_iPhone

@MainActor
struct NearbySecurityTests {
    private let secret = Data(repeating: 0x42, count: 32)

    @Test func invitationRequiresCorrectSecretAndExpires() throws {
        let invitation = MusicDeckNearbySecurity.Invitation()
        let sealed = try MusicDeckNearbySecurity.sealInvitation(invitation, secret: secret)
        #expect(try MusicDeckNearbySecurity.openInvitation(sealed, secret: secret).clientNonce == invitation.clientNonce)
        #expect(throws: (any Error).self) {
            try MusicDeckNearbySecurity.openInvitation(sealed, secret: Data(repeating: 0x43, count: 32))
        }
        #expect(throws: (any Error).self) {
            try MusicDeckNearbySecurity.openInvitation(sealed, secret: secret, now: invitation.createdAt.addingTimeInterval(61))
        }
        #expect(throws: (any Error).self) {
            try MusicDeckNearbySecurity.openInvitation(Data(#"{"v":1,"token":"plaintext"}"#.utf8), secret: secret)
        }
    }

    @Test func welcomeIsBoundToTheClientsAttempt() throws {
        let welcome = MusicDeckNearbySecurity.Welcome(clientNonce: UUID(), hostNonce: UUID())
        let sealed = try MusicDeckNearbySecurity.sealWelcome(welcome, secret: secret)
        #expect(try MusicDeckNearbySecurity.openWelcome(sealed, secret: secret, clientNonce: welcome.clientNonce).hostNonce == welcome.hostNonce)
        #expect(throws: (any Error).self) {
            try MusicDeckNearbySecurity.openWelcome(sealed, secret: secret, clientNonce: UUID())
        }
    }

    @Test func protectedTrafficRejectsTamperingReplayAndReflection() throws {
        let welcome = MusicDeckNearbySecurity.Welcome(clientNonce: UUID(), hostNonce: UUID())
        let client = MusicDeckNearbySecurity.Channel(secret: secret, welcome: welcome, isHost: false)
        let host = MusicDeckNearbySecurity.Channel(secret: secret, welcome: welcome, isHost: true)
        let payload = Data("secret-command-token".utf8)
        let packet = try client.seal(payload)
        #expect(packet.range(of: payload) == nil)
        var corrupted = packet
        corrupted[corrupted.count - 1] ^= 1
        #expect(throws: (any Error).self) { try host.open(corrupted) }
        #expect(throws: (any Error).self) { try client.open(packet) }
        #expect(try host.open(packet) == payload)
        #expect(throws: (any Error).self) { try host.open(packet) }
        #expect(try client.open(host.seal(Data("reply".utf8))) == Data("reply".utf8))
    }

    @Test func freshHostChallengePreventsCrossConnectionReplay() throws {
        let clientNonce = UUID()
        let old = MusicDeckNearbySecurity.Welcome(clientNonce: clientNonce, hostNonce: UUID())
        let fresh = MusicDeckNearbySecurity.Welcome(clientNonce: clientNonce, hostNonce: UUID())
        let client = MusicDeckNearbySecurity.Channel(secret: secret, welcome: old, isHost: false)
        let host = MusicDeckNearbySecurity.Channel(secret: secret, welcome: fresh, isHost: true)
        let packet = try client.seal(Data("replayed command".utf8))
        #expect(throws: (any Error).self) { try host.open(packet) }
    }

    @Test func reliablePacketsMustArriveInOrder() throws {
        let welcome = MusicDeckNearbySecurity.Welcome(clientNonce: UUID(), hostNonce: UUID())
        let client = MusicDeckNearbySecurity.Channel(secret: secret, welcome: welcome, isHost: false)
        let host = MusicDeckNearbySecurity.Channel(secret: secret, welcome: welcome, isHost: true)
        let first = try client.seal(Data([1]))
        let second = try client.seal(Data([2]))
        #expect(throws: (any Error).self) { try host.open(second) }
        #expect(try host.open(first) == Data([1]))
        #expect(try host.open(second) == Data([2]))
    }
}
