import Foundation
import Testing
@testable import MusicDeckLite_for_iPhone

@MainActor
struct BLEWireTests {
    @Test func handshakeAndCommandsSurviveSmallMTUAndStayEncrypted() throws {
        let secret = Data(repeating: 0x42, count: 32)
        let invitation = MusicDeckNearbySecurity.Invitation()
        let invitePacket = try MusicDeckMessageFrame(type: .hello, payload: MusicDeckNearbySecurity.sealInvitation(invitation, secret: secret, transport: "ble")).encoded()
        var hostDecoder = MusicDeckBLEWire.Decoder()
        var invites: [MusicDeckMessageFrame] = []
        for chunk in try MusicDeckBLEWire.chunks(invitePacket, mtu: 20) { invites += try hostDecoder.append(chunk) }
        #expect(invites.count == 1)
        let accepted = try MusicDeckNearbySecurity.openInvitation(invites[0].payload, secret: secret, transport: "ble")
        let welcome = MusicDeckNearbySecurity.Welcome(clientNonce: accepted.clientNonce, hostNonce: UUID())
        let welcomeData = try MusicDeckNearbySecurity.sealWelcome(welcome, secret: secret, transport: "ble")
        let confirmed = try MusicDeckNearbySecurity.openWelcome(welcomeData, secret: secret, clientNonce: invitation.clientNonce, transport: "ble")
        let client = MusicDeckNearbySecurity.Channel(secret: secret, welcome: confirmed, isHost: false, transport: "ble")
        let host = MusicDeckNearbySecurity.Channel(secret: secret, welcome: welcome, isHost: true, transport: "ble")
        let payload = Data(#"{"token":"private-token","command":"playPause"}"#.utf8)
        let packet = try MusicDeckBLEWire.protectedFrame(MusicDeckMessageFrame(type: .command, payload: payload), channel: client, isHost: false)
        #expect(packet.range(of: Data("private-token".utf8)) == nil)
        var frames: [MusicDeckMessageFrame] = []
        for chunk in try MusicDeckBLEWire.chunks(packet, mtu: 20) { frames += try hostDecoder.append(chunk) }
        let opened = try MusicDeckBLEWire.openProtectedFrame(frames[0], channel: host, isHost: true)
        #expect(opened.type == .command)
        #expect(opened.payload == payload)
        #expect(throws: (any Error).self) { try MusicDeckBLEWire.openProtectedFrame(frames[0], channel: host, isHost: true) }
    }

    @Test func bluetoothKeysAndInvitationsCannotBeReusedOnMultipeer() throws {
        let secret = Data(repeating: 2, count: 32)
        let invitation = MusicDeckNearbySecurity.Invitation()
        let data = try MusicDeckNearbySecurity.sealInvitation(invitation, secret: secret, transport: "ble")
        #expect(throws: (any Error).self) { try MusicDeckNearbySecurity.openInvitation(data, secret: secret) }
        let welcome = MusicDeckNearbySecurity.Welcome(clientNonce: UUID(), hostNonce: UUID())
        let ble = MusicDeckNearbySecurity.Channel(secret: secret, welcome: welcome, isHost: false, transport: "ble")
        let nearby = MusicDeckNearbySecurity.Channel(secret: secret, welcome: welcome, isHost: true)
        let packet = try ble.seal(Data("command".utf8))
        #expect(throws: (any Error).self) { try nearby.open(packet) }
    }

    @Test func malformedLengthIsRejectedBeforePayloadAccumulates() {
        var decoder = MusicDeckBLEWire.Decoder()
        #expect(throws: (any Error).self) { try decoder.append(Data([0x7F, 0xFF, 0xFF, 0xFF])) }
    }

    @Test func splitHeaderAndJoinedFramesAreDecodedInOrder() throws {
        let first = try MusicDeckMessageFrame(type: .ping, payload: Data()).encoded()
        let second = try MusicDeckMessageFrame(type: .command, payload: Data([1, 2])).encoded()
        var decoder = MusicDeckBLEWire.Decoder()
        #expect(try decoder.append(Data(first.prefix(2))).isEmpty)
        let frames = try decoder.append(Data(first.dropFirst(2)) + second)
        #expect(frames.map(\.type) == [.ping, .command])
        #expect(decoder.isEmpty)
    }

    @Test func writeQueueWaitsForAcknowledgementAndPreservesOrder() throws {
        var queue = MusicDeckBLEWire.AcknowledgedWriteQueue()
        try queue.enqueue(Data([1, 2, 3, 4, 5]), mtu: 2)
        #expect(queue.next() == Data([1, 2]))
        #expect(queue.next() == nil)
        try queue.enqueue(Data([6]), mtu: 2)
        try queue.acknowledge()
        #expect(queue.next() == Data([3, 4]))
        try queue.acknowledge()
        #expect(queue.next() == Data([5]))
        try queue.acknowledge()
        #expect(queue.next() == Data([6]))
        try queue.acknowledge()
        #expect(queue.queuedBytes == 0)
        #expect(queue.next() == nil)
        #expect(throws: (any Error).self) { try queue.acknowledge() }
    }

    @Test func writeQueueRejectsOverflowWithoutLosingPendingData() throws {
        var queue = MusicDeckBLEWire.AcknowledgedWriteQueue()
        try queue.enqueue(Data(repeating: 1, count: MusicDeckBLEWire.maxQueuedBytes), mtu: 182)
        #expect(throws: (any Error).self) { try queue.enqueue(Data([2]), mtu: 182) }
        #expect(queue.queuedBytes == MusicDeckBLEWire.maxQueuedBytes)
        #expect(queue.next()?.count == 182)
    }

    @Test func plaintextOuterFrameCannotBypassTheProtectedChannel() throws {
        let welcome = MusicDeckNearbySecurity.Welcome(clientNonce: UUID(), hostNonce: UUID())
        let host = MusicDeckNearbySecurity.Channel(secret: Data(repeating: 1, count: 32), welcome: welcome, isHost: true, transport: "ble")
        #expect(throws: (any Error).self) {
            try MusicDeckBLEWire.openProtectedFrame(MusicDeckMessageFrame(type: .command, payload: Data("plaintext".utf8)), channel: host, isHost: true)
        }
    }
}
