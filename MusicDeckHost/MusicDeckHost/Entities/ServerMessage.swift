import Foundation

/// Mac から iPhone へ送る JSON メッセージです。
///
/// enum にすることで、送信箇所では用途だけを選び、実際の `type` 文字列はここで一元管理します。
enum ServerMessage: Encodable {
    case pairingSuccess(token: String)
    case error(message: String)
    case codedError(message: String, code: String)
    case commandResult(requestID: String, success: Bool, track: TrackInfo?, message: String?)
    case nowPlaying(track: TrackInfo)
    case artworkData(payload: MusicDeckArtworkDataPayload)
    case liteAppSlots(slots: [LiteAppSlot])
    case liteAppIcon(slot: LiteAppSlot, requestID: String)
    /// 認証完了後、iOS が互換性を判断するために現在の Mac アプリ版を送ります。
    case macVersion(version: String, versionCode: Int, downloadURL: String?)

    private enum CodingKeys: String, CodingKey {
        case type
        case requestID
        case token
        case message
        case code
        case success
        case track
        case title
        case artist
        case album
        case artworkBase64
        case version
        case slots
        case appSlot
        case supportsIconUpgrade
        case versionCode
        case downloadURL
    }

    /// iPhone 側の既存プロトコルに合わせて、各 case を `type` 付き JSON に変換します。
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .pairingSuccess(let token):
            try container.encode("pairingSuccess", forKey: .type)
            try container.encode(token, forKey: .token)
        case .error(let message):
            try container.encode("error", forKey: .type)
            try container.encode(message, forKey: .message)
        case .codedError(let message, let code):
            try container.encode("error", forKey: .type)
            try container.encode(message, forKey: .message)
            try container.encode(code, forKey: .code)
        case .commandResult(let requestID, let success, let track, let message):
            try container.encode("commandResult", forKey: .type)
            try container.encode(requestID, forKey: .requestID)
            try container.encode(success, forKey: .success)
            try container.encodeIfPresent(track, forKey: .track)
            try container.encodeIfPresent(message, forKey: .message)
        case .nowPlaying(let track):
            try container.encode("nowPlaying", forKey: .type)
            try container.encode(track, forKey: .track)
        case .artworkData(let payload):
            try container.encode("artworkData", forKey: .type)
            try container.encode(payload.title, forKey: .title)
            try container.encode(payload.artist, forKey: .artist)
            try container.encode(payload.album, forKey: .album)
            try container.encode(payload.artworkBase64, forKey: .artworkBase64)
        case .liteAppSlots(let slots):
            try container.encode("liteAppSlots", forKey: .type)
            try container.encode(slots, forKey: .slots)
            try container.encode(true, forKey: .supportsIconUpgrade)
        case .liteAppIcon(let slot, let requestID):
            try container.encode("liteAppIcon", forKey: .type)
            try container.encode(slot, forKey: .appSlot)
            try container.encode(requestID, forKey: .requestID)
        case .macVersion(let version, let versionCode, let downloadURL):
            try container.encode("macVersion", forKey: .type)
            try container.encode(version, forKey: .version)
            try container.encode(versionCode, forKey: .versionCode)
            try container.encodeIfPresent(downloadURL, forKey: .downloadURL)
        }
    }
}
