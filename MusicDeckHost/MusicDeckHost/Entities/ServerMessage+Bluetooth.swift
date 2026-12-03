import Foundation

extension ServerMessage {
    /// BLE keeps frequent playback updates small and transfers images only when requested.
    var bluetoothRepresentation: ServerMessage? {
        switch self {
        case .commandResult(let requestID, let success, var track, let message):
            track?.artworkBase64 = nil
            return .commandResult(requestID: requestID, success: success, track: track, message: message)
        case .nowPlaying(var track):
            track.artworkBase64 = nil
            return .nowPlaying(track: track)
        case .liteAppSlots(let slots):
            return .liteAppSlots(slots: LiteAppSlot.normalized(slots).map { slot in
                LiteAppSlot(slot: slot.slot, title: slot.title, target: slot.target,
                            iconDataBase64: Self.bleImage(slot.iconDataBase64, bytes: 8 * 1024, pixels: 64))
            })
        case .liteAppIcon(let slot, let requestID):
            return .liteAppIcon(slot: LiteAppSlot(slot: slot.slot, title: slot.title, target: slot.target,
                iconDataBase64: Self.bleImage(slot.iconDataBase64, bytes: 48 * 1024, pixels: 256)), requestID: requestID)
        case .artworkData(let payload):
            guard let image = Self.bleImage(payload.artworkBase64, bytes: 24 * 1024, pixels: 192) else { return nil }
            return .artworkData(payload: MusicDeckArtworkDataPayload(
                title: payload.title, artist: payload.artist, album: payload.album, artworkBase64: image
            ))
        default:
            return self
        }
    }

    private static func bleImage(_ base64: String?, bytes: Int, pixels: Int) -> String? {
        guard let base64, let data = Data(base64Encoded: base64),
              let reduced = ArtworkImageEncoder.encodeForRemote(data, maxDataLength: bytes, maxPixelDimension: pixels) else { return nil }
        return reduced.base64EncodedString()
    }
}
