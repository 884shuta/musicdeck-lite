import Foundation

/// Queue whole plaintext messages so replacements and priority never skip encrypted counters
/// or interleave chunks from different frames. A frame already in flight must finish first.
struct BLEOutboundQueue {
    private struct Item {
        let frame: MusicDeckMessageFrame?
        let handshake: Data?
        let key: String?
        let priority: Int
        let bytes: Int
    }
    private var pending: [Item] = []
    private var active: [Data] = []
    private var activeIndex = 0
    private(set) var queuedBytes = 0

    mutating func enqueue(_ frame: MusicDeckMessageFrame, kind: String? = nil) throws {
        guard frame.payload.count <= MusicDeckBLEWire.maxPayloadLength else { throw MusicDeckBLEWire.Failure.oversizedMessage }
        let replaceable = ["nowPlaying", "artworkData", "liteAppSlots"].contains(kind ?? "")
        let key = replaceable ? kind : nil
        let priority = frame.type == .pong ? -1 : (kind == "liteAppIcon" ? 3 : (["artworkData", "liteAppSlots"].contains(kind ?? "") ? 2 : 0))
        try append(Item(frame: frame, handshake: nil, key: key, priority: priority, bytes: frame.payload.count + 46))
    }

    mutating func enqueueHandshake(_ packet: Data) throws {
        try append(Item(frame: nil, handshake: packet, key: nil, priority: -2, bytes: packet.count))
    }

    private mutating func append(_ item: Item) throws {
        let removedBytes = item.key.map { key in pending.filter { $0.key == key }.reduce(0) { $0 + $1.bytes } } ?? 0
        guard queuedBytes - removedBytes + item.bytes <= MusicDeckBLEWire.maxQueuedBytes else { throw MusicDeckBLEWire.Failure.queueFull }
        if let key = item.key { pending.removeAll { $0.key == key } }
        pending.append(item)
        queuedBytes += item.bytes - removedBytes
    }

    mutating func nextChunk(channel: MusicDeckNearbySecurity.Channel, mtu: Int) throws -> Data? {
        if activeIndex == active.count {
            guard let index = pending.indices.min(by: { pending[$0].priority < pending[$1].priority }) else { return nil }
            let item = pending[index]
            // Validate the MTU before sealing, which advances the channel counter.
            guard mtu > 0 else { throw MusicDeckBLEWire.Failure.invalidFrame }
            let packet: Data
            if let handshake = item.handshake { packet = handshake }
            else if let frame = item.frame { packet = try MusicDeckBLEWire.protectedFrame(frame, channel: channel, isHost: true) }
            else { throw MusicDeckBLEWire.Failure.invalidFrame }
            active = try MusicDeckBLEWire.chunks(packet, mtu: mtu)
            activeIndex = 0
            pending.remove(at: index)
        }
        return activeIndex < active.count ? active[activeIndex] : nil
    }

    mutating func acceptChunk() {
        guard activeIndex < active.count else { return }
        queuedBytes -= active[activeIndex].count
        activeIndex += 1
        if activeIndex == active.count { active.removeAll(); activeIndex = 0 }
    }
}
