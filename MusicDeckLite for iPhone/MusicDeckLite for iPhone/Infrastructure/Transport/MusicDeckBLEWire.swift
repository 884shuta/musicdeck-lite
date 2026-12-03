import Foundation

/// Shared bounded framing for CoreBluetooth notifications and acknowledged writes.
enum MusicDeckBLEWire {
    // Separate from the old, unprotected Remote BLE service.
    static let serviceUUID = "A6F0D5C4-B3E2-4D81-9C7A-1B2C3D4E5F70"
    static let txUUID = "A6F0D5C4-B3E2-4D81-9C7A-1B2C3D4E5F71"
    static let rxUUID = "A6F0D5C4-B3E2-4D81-9C7A-1B2C3D4E5F72"
    static let identityUUID = "A6F0D5C4-B3E2-4D81-9C7A-1B2C3D4E5F73"
    static let maxPayloadLength = 256 * 1024
    static let maxWirePayloadLength = maxPayloadLength + 41
    static let maxQueuedBytes = 512 * 1024

    enum Failure: Error { case invalidFrame, oversizedMessage, queueFull }
    struct Identity: Codable, Equatable {
        let session: String
        let host: String
        let port: UInt16
        let displayName: String
    }

    static func chunks(_ data: Data, mtu: Int) throws -> [Data] {
        guard mtu > 0 else { throw Failure.invalidFrame }
        return stride(from: 0, to: data.count, by: mtu).map {
            Data(data[data.index(data.startIndex, offsetBy: $0)..<data.index(data.startIndex, offsetBy: min($0 + mtu, data.count))])
        }
    }
    static func protectedFrame(_ frame: MusicDeckMessageFrame, channel: MusicDeckNearbySecurity.Channel, isHost: Bool) throws -> Data {
        guard frame.payload.count <= maxPayloadLength else { throw Failure.oversizedMessage }
        let sealed = try channel.seal(frame.encoded())
        return try MusicDeckMessageFrame(type: isHost ? .legacyServerMessage : .legacyClientMessage, payload: sealed).encoded()
    }
    static func openProtectedFrame(_ frame: MusicDeckMessageFrame, channel: MusicDeckNearbySecurity.Channel, isHost: Bool) throws -> MusicDeckMessageFrame {
        guard frame.type == (isHost ? .legacyClientMessage : .legacyServerMessage) else { throw Failure.invalidFrame }
        var decoder = Decoder()
        let frames = try decoder.append(channel.open(frame.payload))
        guard frames.count == 1, decoder.isEmpty, frames[0].payload.count <= maxPayloadLength else { throw Failure.invalidFrame }
        return frames[0]
    }
    /// Sends exactly one chunk until CoreBluetooth acknowledges it.
    struct AcknowledgedWriteQueue {
        private var pending: [Data] = []
        private var head = 0
        private var inFlight = false
        private(set) var queuedBytes = 0
        mutating func enqueue(_ data: Data, mtu: Int) throws {
            guard queuedBytes + data.count <= maxQueuedBytes else { throw Failure.queueFull }
            let pieces = try chunks(data, mtu: mtu)
            pending.append(contentsOf: pieces)
            queuedBytes += data.count
        }
        mutating func next() -> Data? {
            guard !inFlight, head < pending.count else { return nil }
            inFlight = true
            return pending[head]
        }
        mutating func acknowledge() throws {
            guard inFlight, head < pending.count else { throw Failure.invalidFrame }
            queuedBytes -= pending[head].count
            head += 1
            inFlight = false
            if head == pending.count { pending.removeAll(); head = 0 }
            else if head >= 128 { pending.removeFirst(head); head = 0 }
        }
    }

    struct Decoder {
        private var buffer = Data()
        var isEmpty: Bool { buffer.isEmpty }
        mutating func append(_ data: Data) throws -> [MusicDeckMessageFrame] {
            guard buffer.count + data.count <= maxWirePayloadLength + 1024 else { throw Failure.oversizedMessage }
            buffer.append(data)
            var frames: [MusicDeckMessageFrame] = []
            while buffer.count >= 4 {
                let length = buffer.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
                guard length > 0, length <= UInt32(maxWirePayloadLength + 1) else { throw Failure.oversizedMessage }
                let total = Int(length) + 4
                guard buffer.count >= total else { break }
                let typeIndex = buffer.index(buffer.startIndex, offsetBy: 4)
                guard let type = MusicDeckMessageType(rawValue: buffer[typeIndex]) else { throw Failure.invalidFrame }
                let start = buffer.index(buffer.startIndex, offsetBy: 5)
                let end = buffer.index(buffer.startIndex, offsetBy: total)
                frames.append(MusicDeckMessageFrame(type: type, payload: Data(buffer[start..<end])))
                buffer.removeSubrange(buffer.startIndex..<end)
            }
            return frames
        }
    }
}
