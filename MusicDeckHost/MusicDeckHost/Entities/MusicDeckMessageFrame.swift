import Foundation

/// TCP ストリーム上でメッセージ境界を復元するための length-prefixed フレームです。
struct MusicDeckMessageFrame {
    /// 4 バイトのペイロード長と 1 バイトのメッセージ種別で構成されます。
    static let headerLength = 5
    /// 不正または過大な入力でメモリを消費しすぎないようにする上限です。
    static let maxPayloadLength = 8 * 1024 * 1024

    let type: MusicDeckMessageType
    let payload: Data

    /// `length + type + payload` の順にエンコードします。length には type の 1 バイトも含めます。
    func encoded() throws -> Data {
        guard payload.count <= Self.maxPayloadLength else {
            throw MusicDeckFrameError.payloadTooLarge
        }

        var length = UInt32(payload.count + 1).bigEndian
        var data = Data(bytes: &length, count: MemoryLayout<UInt32>.size)
        data.append(type.rawValue)
        data.append(payload)
        return data
    }

    /// TCP の分割・結合に対応するため、受信バッファから完成済みフレームだけを取り出します。
    static func extractFrames(from buffer: inout Data) throws -> [MusicDeckMessageFrame] {
        var frames: [MusicDeckMessageFrame] = []

        while buffer.count >= Self.headerLength {
            let lengthBytes = buffer.prefix(4)
            let payloadLength = lengthBytes.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            guard payloadLength > 0 else {
                throw MusicDeckFrameError.invalidLength
            }
            guard payloadLength <= UInt32(Self.maxPayloadLength + 1) else {
                throw MusicDeckFrameError.payloadTooLarge
            }

            let totalLength = Int(payloadLength) + 4
            guard buffer.count >= totalLength else { break }

            guard let type = MusicDeckMessageType(rawValue: buffer[4]) else {
                throw MusicDeckFrameError.unknownMessageType(buffer[4])
            }

            let payloadStart = buffer.index(buffer.startIndex, offsetBy: Self.headerLength)
            let payloadEnd = buffer.index(buffer.startIndex, offsetBy: totalLength)
            frames.append(MusicDeckMessageFrame(type: type, payload: Data(buffer[payloadStart..<payloadEnd])))
            buffer.removeSubrange(buffer.startIndex..<payloadEnd)
        }

        return frames
    }
}

/// 固定ポート TCP が受け取った、新形式フレームまたは旧 newline JSON です。
enum MusicDeckStreamMessage {
    case frame(MusicDeckMessageFrame)
    case legacyJSON(Data)
}

/// TCP の分割受信を吸収し、接続ごとに新旧どちらの形式かを一度だけ判定します。
struct MusicDeckStreamDecoder {
    private enum Mode {
        case framed
        case legacyJSON
    }

    private var mode: Mode?
    private var buffer = Data()
    private let frameDelimiter = Data([0x0A])

    var usesFramedProtocol: Bool {
        mode == .framed
    }

    mutating func append(_ data: Data) throws -> [MusicDeckStreamMessage] {
        guard !data.isEmpty else { return [] }
        buffer.append(data)
        try detectModeIfNeeded()

        switch mode {
        case .framed:
            return try MusicDeckMessageFrame.extractFrames(from: &buffer).map(MusicDeckStreamMessage.frame)
        case .legacyJSON:
            guard buffer.count <= MusicDeckMessageFrame.maxPayloadLength else {
                throw MusicDeckFrameError.payloadTooLarge
            }

            var messages: [MusicDeckStreamMessage] = []
            while let range = buffer.firstRange(of: frameDelimiter) {
                let payload = Data(buffer[..<range.lowerBound])
                buffer.removeSubrange(buffer.startIndex..<range.upperBound)
                if !payload.isEmpty {
                    messages.append(.legacyJSON(payload))
                }
            }
            return messages
        case nil:
            return []
        }
    }

    private mutating func detectModeIfNeeded() throws {
        guard mode == nil else { return }
        guard let firstMeaningfulByte = buffer.first(where: { !Self.isJSONWhitespace($0) }) else {
            return
        }

        if firstMeaningfulByte == 0 {
            mode = .framed
            return
        }
        if firstMeaningfulByte == 0x7B || firstMeaningfulByte == 0x5B {
            mode = .legacyJSON
            return
        }
        if buffer.count >= MusicDeckMessageFrame.headerLength {
            throw MusicDeckFrameError.invalidStreamPrefix
        }
    }

    private static func isJSONWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x09 || byte == 0x0A || byte == 0x0D || byte == 0x20
    }
}

/// フレーム境界や種別を復元できない場合に返す通信層のエラーです。
enum MusicDeckFrameError: Error, LocalizedError {
    case invalidLength
    case invalidStreamPrefix
    case payloadTooLarge
    case unknownMessageType(UInt8)

    var errorDescription: String? {
        switch self {
        case .invalidLength:
            return "Invalid MusicDeck frame length."
        case .invalidStreamPrefix:
            return "Invalid MusicDeck stream prefix."
        case .payloadTooLarge:
            return "MusicDeck frame payload is too large."
        case .unknownMessageType(let rawValue):
            return "Unknown MusicDeck message type: \(rawValue)."
        }
    }
}
