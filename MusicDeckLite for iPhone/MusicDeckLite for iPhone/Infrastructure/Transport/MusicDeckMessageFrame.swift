import Foundation

enum MusicDeckMessageType: UInt8 {
    case hello = 1
    case authRequest = 2
    case authResponse = 3
    case authResult = 4
    case nowPlayingState = 5
    case artworkRequest = 6
    case artworkData = 7
    case command = 8
    case ping = 9
    case pong = 10
    case error = 11
    case legacyServerMessage = 100
    case legacyClientMessage = 101
}

/// `[payload length + type][type][payload]` で TCP ストリームを区切る。
struct MusicDeckMessageFrame {
    static let headerLength = 5
    static let maxPayloadLength = 8 * 1024 * 1024

    let type: MusicDeckMessageType
    let payload: Data

    func encoded() throws -> Data {
        guard payload.count <= Self.maxPayloadLength else { throw MusicDeckFrameError.payloadTooLarge }
        var length = UInt32(payload.count + 1).bigEndian
        var data = Data(bytes: &length, count: MemoryLayout<UInt32>.size)
        data.append(type.rawValue)
        data.append(payload)
        return data
    }

    static func extractFrames(from buffer: inout Data) throws -> [MusicDeckMessageFrame] {
        var frames: [MusicDeckMessageFrame] = []

        while buffer.count >= headerLength {
            let frameLength = buffer.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            guard frameLength > 0 else { throw MusicDeckFrameError.invalidLength }
            guard frameLength <= UInt32(maxPayloadLength + 1) else { throw MusicDeckFrameError.payloadTooLarge }

            let totalLength = Int(frameLength) + 4
            guard buffer.count >= totalLength else { break }
            guard let type = MusicDeckMessageType(rawValue: buffer[4]) else {
                throw MusicDeckFrameError.unknownMessageType(buffer[4])
            }

            let payloadStart = buffer.index(buffer.startIndex, offsetBy: headerLength)
            let payloadEnd = buffer.index(buffer.startIndex, offsetBy: totalLength)
            frames.append(MusicDeckMessageFrame(type: type, payload: Data(buffer[payloadStart..<payloadEnd])))
            buffer.removeSubrange(buffer.startIndex..<payloadEnd)
        }

        return frames
    }
}

enum MusicDeckFrameError: LocalizedError {
    case invalidLength
    case payloadTooLarge
    case unknownMessageType(UInt8)

    var errorDescription: String? {
        switch self {
        case .invalidLength: "無効な MusicDeck メッセージです。"
        case .payloadTooLarge: "MusicDeck メッセージが大きすぎます。"
        case .unknownMessageType: "未対応の MusicDeck メッセージです。"
        }
    }
}
