import Foundation

/// Mac/iPhone 間の型付き TCP プロトコルで現在利用するバージョンです。
enum MusicDeckProtocol {
    static let currentVersion = 2
    static let heartbeatVersion = 2
}

/// ジャケット画像応答が TCP フレーム上限内に収まるようにする共通制限です。
enum MusicDeckArtworkLimits {
    static let maxImageDataLength = 5 * 1024 * 1024
    static let maxPixelDimension = 1_200
    static let minimumPixelDimension = 300
}

/// 接続直後に相手へ端末名と対応プロトコルを知らせる挨拶ペイロードです。
struct MusicDeckHelloPayload: Codable {
    let deviceName: String
    let platform: String
    let protocolVersion: Int
    let canSuspendHeartbeat: Bool
    let requiredMacVersionCode: Int?
    let requiredMacVersionCodeIsInvalid: Bool
    let macAppVersion: String?
    let macAppVersionCode: Int?

    init(
        deviceName: String,
        platform: String,
        protocolVersion: Int,
        requiredMacVersionCode: Int? = nil,
        macAppVersion: String? = nil,
        macAppVersionCode: Int? = nil,
        canSuspendHeartbeat: Bool = false
    ) {
        self.deviceName = deviceName
        self.platform = platform
        self.protocolVersion = protocolVersion
        self.canSuspendHeartbeat = canSuspendHeartbeat
        self.requiredMacVersionCode = requiredMacVersionCode
        self.requiredMacVersionCodeIsInvalid = false
        self.macAppVersion = macAppVersion
        self.macAppVersionCode = macAppVersionCode
    }

    private enum CodingKeys: String, CodingKey {
        case deviceName
        case platform
        case protocolVersion
        case canSuspendHeartbeat
        case requiredMacVersionCode
        case macAppVersion
        case macAppVersionCode
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        deviceName = try container.decode(String.self, forKey: .deviceName)
        platform = try container.decode(String.self, forKey: .platform)
        protocolVersion = try container.decode(Int.self, forKey: .protocolVersion)
        canSuspendHeartbeat = try container.decodeIfPresent(Bool.self, forKey: .canSuspendHeartbeat) ?? false
        let decodedRequirement = container.decodeLossyOptionalInt(forKey: .requiredMacVersionCode)
        requiredMacVersionCode = decodedRequirement.value
        requiredMacVersionCodeIsInvalid = decodedRequirement.isInvalid
        macAppVersion = try container.decodeIfPresent(String.self, forKey: .macAppVersion)
        macAppVersionCode = try container.decodeIfPresent(Int.self, forKey: .macAppVersionCode)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(deviceName, forKey: .deviceName)
        try container.encode(platform, forKey: .platform)
        try container.encode(protocolVersion, forKey: .protocolVersion)
        if canSuspendHeartbeat { try container.encode(true, forKey: .canSuspendHeartbeat) }
        try container.encodeIfPresent(requiredMacVersionCode, forKey: .requiredMacVersionCode)
        try container.encodeIfPresent(macAppVersion, forKey: .macAppVersion)
        try container.encodeIfPresent(macAppVersionCode, forKey: .macAppVersionCode)
    }
}

/// iPhone 側が QR に含まれるペアリングコードで認証を要求するペイロードです。
struct MusicDeckAuthRequestPayload: Codable {
    let deviceName: String
    let token: String?
    let pairingCode: String?
    let pairingSessionID: String?
    let bluetoothStandby: Bool?
    let protocolVersion: Int?
    let requiredMacVersionCode: Int?
    let requiredMacVersionCodeIsInvalid: Bool
    let iosAppVersionCode: Int?

    init(
        deviceName: String,
        token: String?,
        pairingCode: String?,
        protocolVersion: Int?,
        pairingSessionID: String? = nil,
        bluetoothStandby: Bool? = nil,
        requiredMacVersionCode: Int? = nil,
        iosAppVersionCode: Int? = nil
    ) {
        self.deviceName = deviceName
        self.token = token
        self.pairingCode = pairingCode
        self.pairingSessionID = pairingSessionID
        self.bluetoothStandby = bluetoothStandby
        self.protocolVersion = protocolVersion
        self.requiredMacVersionCode = requiredMacVersionCode
        self.requiredMacVersionCodeIsInvalid = false
        self.iosAppVersionCode = iosAppVersionCode
    }

    private enum CodingKeys: String, CodingKey {
        case deviceName
        case token
        case pairingCode
        case pairingSessionID
        case bluetoothStandby
        case protocolVersion
        case requiredMacVersionCode
        case iosAppVersionCode
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        deviceName = try container.decode(String.self, forKey: .deviceName)
        token = try container.decodeIfPresent(String.self, forKey: .token)
        pairingCode = try container.decodeIfPresent(String.self, forKey: .pairingCode)
        pairingSessionID = try container.decodeIfPresent(String.self, forKey: .pairingSessionID)
        bluetoothStandby = try container.decodeIfPresent(Bool.self, forKey: .bluetoothStandby)
        protocolVersion = try container.decodeIfPresent(Int.self, forKey: .protocolVersion)
        let decodedRequirement = container.decodeLossyOptionalInt(forKey: .requiredMacVersionCode)
        requiredMacVersionCode = decodedRequirement.value
        requiredMacVersionCodeIsInvalid = decodedRequirement.isInvalid
        iosAppVersionCode = try container.decodeIfPresent(Int.self, forKey: .iosAppVersionCode)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(deviceName, forKey: .deviceName)
        try container.encodeIfPresent(token, forKey: .token)
        try container.encodeIfPresent(pairingCode, forKey: .pairingCode)
        try container.encodeIfPresent(pairingSessionID, forKey: .pairingSessionID)
        try container.encodeIfPresent(bluetoothStandby, forKey: .bluetoothStandby)
        try container.encodeIfPresent(protocolVersion, forKey: .protocolVersion)
        try container.encodeIfPresent(requiredMacVersionCode, forKey: .requiredMacVersionCode)
        try container.encodeIfPresent(iosAppVersionCode, forKey: .iosAppVersionCode)
    }
}

/// 認証の成否と、初回ペアリング時に発行するトークンを返すペイロードです。
struct MusicDeckAuthResultPayload: Codable {
    let success: Bool
    let token: String?
    let message: String?
    /// 認証失敗を Remote が機械判定するための安定したエラーコードです。
    let code: String?
    let connectionID: String?

    init(success: Bool, token: String?, message: String?, code: String? = nil, connectionID: String? = nil) {
        self.success = success
        self.token = token
        self.message = message
        self.code = code
        self.connectionID = connectionID
    }
}

/// iPhone が現在曲のジャケット画像だけを再要求するときのペイロードです。
struct MusicDeckArtworkRequestPayload: Codable {
    let token: String
    let title: String
    let artist: String
    let album: String

    func isAuthorized(authenticatedToken: String?, tokenIsValid: Bool) -> Bool {
        tokenIsValid && authenticatedToken == token
    }
}

/// Mac がジャケット画像を返すときのペイロードです。
struct MusicDeckArtworkDataPayload: Codable {
    let title: String
    let artist: String
    let album: String
    let artworkBase64: String
}

/// 型付き TCP の error フレームで返すペイロードです。
struct MusicDeckErrorPayload: Codable {
    let code: String
    let message: String
}

/// Lite の固定8枠に表示する、Macアプリ起動ボタンの設定です。
///
/// `target` にはアプリバンドルの絶対パスを保存し、`iconDataBase64` にはHostが取得したPNGを入れます。
/// title と target がない枠は未設定としてLiteに枠線だけ表示させます。
struct LiteAppSlot: Codable, Equatable, Identifiable {
    let slot: Int
    let title: String?
    let target: String?
    let iconDataBase64: String?

    var id: Int { slot }

    var isConfigured: Bool {
        let safeTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let safeTarget = target?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !safeTitle.isEmpty && !safeTarget.isEmpty
    }

    static let slotCount = 8

    static func empty(slot: Int) -> LiteAppSlot {
        LiteAppSlot(slot: slot, title: nil, target: nil, iconDataBase64: nil)
    }

    static let emptySlots = (0..<slotCount).map { empty(slot: $0) }

    /// ワイヤー上の値を常に8枠・0始まりへ整えます。
    static func normalized(_ slots: [LiteAppSlot]) -> [LiteAppSlot] {
        let slotsByIndex = Dictionary(slots.map { ($0.slot, $0) }, uniquingKeysWith: { _, latest in latest })
        return (0..<slotCount).map { slotsByIndex[$0] ?? empty(slot: $0) }
    }
}

/// 要求開始時の現在曲を固定し、非同期取得完了時の曲変更を検出します。
struct MusicDeckArtworkTrackIdentity: Hashable {
    let title: String
    let artist: String
    let album: String
    let trackID: String?

    init?(track: TrackInfo) {
        guard let title = track.title,
              let artist = track.artist,
              let album = track.album else {
            return nil
        }
        self.title = title
        self.artist = artist
        self.album = album
        self.trackID = track.trackID?.isEmpty == false ? track.trackID : nil
    }

    func matches(_ request: MusicDeckArtworkRequestPayload) -> Bool {
        title == request.title &&
        artist == request.artist &&
        album == request.album
    }

    func matches(_ track: TrackInfo) -> Bool {
        guard title == track.title,
              artist == track.artist,
              album == track.album else {
            return false
        }
        guard let trackID else { return true }
        return track.trackID == trackID
    }
}

/// 同じ曲への複数要求を一つの取得処理へまとめ、完了時に全要求を取り出します。
struct MusicDeckArtworkRequestQueue<Recipient> {
    private var recipientsByTrack: [MusicDeckArtworkTrackIdentity: [Recipient]] = [:]

    var pendingTrackCount: Int {
        recipientsByTrack.count
    }

    /// 新しい取得を開始すべき最初の要求なら true、既存取得への合流なら false を返します。
    mutating func enqueue(
        _ recipient: Recipient,
        for identity: MusicDeckArtworkTrackIdentity
    ) -> Bool {
        let shouldStart = recipientsByTrack[identity] == nil
        recipientsByTrack[identity, default: []].append(recipient)
        return shouldStart
    }

    mutating func takeRecipients(
        for identity: MusicDeckArtworkTrackIdentity
    ) -> [Recipient]? {
        recipientsByTrack.removeValue(forKey: identity)
    }

    mutating func removeAll() {
        recipientsByTrack.removeAll()
    }
}

/// Multipeer 招待時に、接続前の認証情報を安全に運ぶためのコンテキストです。
struct MusicDeckInvitationContext: Codable {
    let v: Int
    let clientName: String
    let pairingCode: String?
    let token: String?
    let requiredMacVersionCode: Int?
    let requiredMacVersionCodeIsInvalid: Bool

    init(
        v: Int,
        clientName: String,
        pairingCode: String?,
        token: String?,
        requiredMacVersionCode: Int? = nil
    ) {
        self.v = v
        self.clientName = clientName
        self.pairingCode = pairingCode
        self.token = token
        self.requiredMacVersionCode = requiredMacVersionCode
        self.requiredMacVersionCodeIsInvalid = false
    }

    private enum CodingKeys: String, CodingKey {
        case v
        case clientName
        case pairingCode
        case token
        case requiredMacVersionCode
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        v = try container.decode(Int.self, forKey: .v)
        clientName = try container.decode(String.self, forKey: .clientName)
        pairingCode = try container.decodeIfPresent(String.self, forKey: .pairingCode)
        token = try container.decodeIfPresent(String.self, forKey: .token)
        let decodedRequirement = container.decodeLossyOptionalInt(forKey: .requiredMacVersionCode)
        requiredMacVersionCode = decodedRequirement.value
        requiredMacVersionCodeIsInvalid = decodedRequirement.isInvalid
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(v, forKey: .v)
        try container.encode(clientName, forKey: .clientName)
        try container.encodeIfPresent(pairingCode, forKey: .pairingCode)
        try container.encodeIfPresent(token, forKey: .token)
        try container.encodeIfPresent(requiredMacVersionCode, forKey: .requiredMacVersionCode)
    }
}

private extension KeyedDecodingContainer {
    func decodeLossyOptionalInt(forKey key: Key) -> (value: Int?, isInvalid: Bool) {
        guard contains(key) else { return (nil, false) }
        do {
            return (try decodeIfPresent(Int.self, forKey: key), false)
        } catch {
            return (nil, true)
        }
    }
}
