import Foundation
import Testing
@testable import MusicDeckHost

@MainActor
struct BLEOutboundQueueTests {
    private func channels() -> (MusicDeckNearbySecurity.Channel, MusicDeckNearbySecurity.Channel) {
        let secret = Data(repeating: 3, count: 32)
        let welcome = MusicDeckNearbySecurity.Welcome(clientNonce: UUID(), hostNonce: UUID())
        return (MusicDeckNearbySecurity.Channel(secret: secret, welcome: welcome, isHost: true, transport: "ble"),
                MusicDeckNearbySecurity.Channel(secret: secret, welcome: welcome, isHost: false, transport: "ble"))
    }

    private func drain(_ queue: inout BLEOutboundQueue, host: MusicDeckNearbySecurity.Channel, client: MusicDeckNearbySecurity.Channel,
                       decoder: inout MusicDeckBLEWire.Decoder) throws -> [MusicDeckMessageFrame] {
        var received: [MusicDeckMessageFrame] = []
        while let chunk = try queue.nextChunk(channel: host, mtu: 20) {
            // A full CoreBluetooth buffer must retry the same chunk without resealing.
            #expect(try queue.nextChunk(channel: host, mtu: 20) == chunk)
            for frame in try decoder.append(chunk) { received.append(try MusicDeckBLEWire.openProtectedFrame(frame, channel: client, isHost: false)) }
            queue.acceptChunk()
        }
        return received
    }

    @Test func rapidTrackChangesReplaceUnsentImagesWithoutBreakingEncryption() throws {
        let (host, client) = channels()
        var queue = BLEOutboundQueue()
        var decoder = MusicDeckBLEWire.Decoder()
        for index in 0..<100 {
            try queue.enqueue(MusicDeckMessageFrame(type: .legacyServerMessage, payload: Data("track-\(index)".utf8)), kind: "nowPlaying")
            try queue.enqueue(MusicDeckMessageFrame(type: .legacyServerMessage, payload: Data(repeating: UInt8(index), count: 32 * 1024)), kind: "artworkData")
        }
        #expect(queue.queuedBytes < 34 * 1024)
        try queue.enqueue(MusicDeckMessageFrame(type: .pong, payload: Data()))
        let received = try drain(&queue, host: host, client: client, decoder: &decoder)
        #expect(received.map(\.type) == [.pong, .legacyServerMessage, .legacyServerMessage])
        #expect(received[1].payload == Data("track-99".utf8))
        #expect(received[2].payload == Data(repeating: 99, count: 32 * 1024))
        #expect(queue.queuedBytes == 0)
    }

    @Test func inFlightArtworkFinishesBeforePongAndNewTrack() throws {
        let (host, client) = channels()
        var queue = BLEOutboundQueue()
        var decoder = MusicDeckBLEWire.Decoder()
        let oldImage = Data(repeating: 1, count: 200)
        try queue.enqueue(MusicDeckMessageFrame(type: .legacyServerMessage, payload: oldImage), kind: "artworkData")
        let firstChunk = try queue.nextChunk(channel: host, mtu: 20)
        let first = try #require(firstChunk)
        #expect(try decoder.append(first).isEmpty)
        queue.acceptChunk()
        try queue.enqueue(MusicDeckMessageFrame(type: .legacyServerMessage, payload: Data([2])), kind: "artworkData")
        try queue.enqueue(MusicDeckMessageFrame(type: .pong, payload: Data()))
        let received = try drain(&queue, host: host, client: client, decoder: &decoder)
        #expect(received.map(\.type) == [.legacyServerMessage, .pong, .legacyServerMessage])
        #expect(received[0].payload == oldImage)
        #expect(received[2].payload == Data([2]))
        #expect(decoder.isEmpty)
    }

    @Test func iconUpgradesYieldToPlaybackAndDoNotReplaceOtherSlots() throws {
        let (host, client) = channels()
        var queue = BLEOutboundQueue()
        var decoder = MusicDeckBLEWire.Decoder()
        try queue.enqueue(MusicDeckMessageFrame(type: .legacyServerMessage, payload: Data([1])), kind: "liteAppIcon")
        try queue.enqueue(MusicDeckMessageFrame(type: .legacyServerMessage, payload: Data([2])), kind: "liteAppIcon")
        try queue.enqueue(MusicDeckMessageFrame(type: .legacyServerMessage, payload: Data([3])), kind: "nowPlaying")
        try queue.enqueue(MusicDeckMessageFrame(type: .pong, payload: Data()))
        let received = try drain(&queue, host: host, client: client, decoder: &decoder)
        #expect(received.map(\.payload) == [Data(), Data([3]), Data([1]), Data([2])])
    }

    @Test func rejectedMessageDoesNotCreateAnEncryptedCounterGap() throws {
        let (host, client) = channels()
        var queue = BLEOutboundQueue()
        var decoder = MusicDeckBLEWire.Decoder()
        let large = MusicDeckMessageFrame(type: .command, payload: Data(repeating: 1, count: 256 * 1024))
        try queue.enqueue(large)
        #expect(throws: (any Error).self) { try queue.enqueue(large) }
        let first = try drain(&queue, host: host, client: client, decoder: &decoder)
        #expect(first.count == 1)
        try queue.enqueue(MusicDeckMessageFrame(type: .pong, payload: Data()))
        #expect(try drain(&queue, host: host, client: client, decoder: &decoder).first?.type == .pong)
    }
}
