import Foundation

struct HelloPayload: Encodable {
    let deviceName: String
    let platform = "iOS"
    let protocolVersion = 2
    let canSuspendHeartbeat = true
}

struct AuthRequestPayload: Encodable {
    let deviceName: String
    let token: String?
    let pairingCode: String?
    let pairingSessionID: String?
    let bluetoothStandby: Bool?
    let protocolVersion = 2

    init(deviceName: String, token: String?, pairingCode: String?, pairingSessionID: String? = nil,
         bluetoothStandby: Bool? = nil) {
        self.deviceName = deviceName
        self.token = token
        self.pairingCode = pairingCode
        self.pairingSessionID = pairingSessionID
        self.bluetoothStandby = bluetoothStandby
    }
}

struct AuthResultPayload: Decodable {
    let success: Bool
    let connectionID: String?
    let token: String?
    let message: String?
    let code: String?
    let error: String?
}

struct ProtocolErrorPayload: Decodable {
    let message: String?
    let code: String?
    let error: String?
}

struct CommandMessage: Encodable {
    let type = "command"
    let token: String
    let command: String
    let value: Double?
    let text: String?
    let target: String?
    var requestID: String? = nil
    var isPlaying: Bool? = nil
    var replacesDirectConnectionID: String? = nil
}


struct PendingDeckCommand: Equatable {
    let requestID: String
    let expectedIsPlaying: Bool?
}

struct ArtworkRequestPayload: Encodable {
    let type = "artworkRequest"
    let token: String
    let title: String
    let artist: String
    let album: String
}

struct ArtworkDataPayload: Decodable {
    let title: String?
    let artist: String?
    let album: String?
    let artworkBase64: String?
}

struct LiteNearbyAuthRequest: Encodable {
    let type = "nearbyAuth"
    let clientName: String
    let token: String?
    let pairingCode: String?
    let pairingSessionID: String?

    init(clientName: String, token: String?, pairingCode: String?, pairingSessionID: String? = nil) {
        self.clientName = clientName
        self.token = token
        self.pairingCode = pairingCode
        self.pairingSessionID = pairingSessionID
    }
}
