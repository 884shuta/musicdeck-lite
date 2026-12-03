import AppKit
import Testing
@testable import MusicDeckHost

@MainActor
struct BluetoothImageTests {
    private func sourceImage() throws -> String {
        let context = try #require(CGContext(data: nil, width: 512, height: 512, bitsPerComponent: 8,
                                            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.systemBlue.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 512, height: 512))
        let image = try #require(context.makeImage())
        return try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])).base64EncodedString()
    }

    private func checkImage(_ base64: String?, pixels: Int, bytes: Int) throws {
        let data = try #require(base64.flatMap { Data(base64Encoded: $0) })
        let image = try #require(NSBitmapImageRep(data: data))
        #expect(data.count <= bytes)
        #expect(max(image.pixelsWide, image.pixelsHigh) <= pixels)
    }

    @Test func artworkIsReducedForBluetoothAndTrackIdentityIsPreserved() throws {
        let message = ServerMessage.artworkData(payload: MusicDeckArtworkDataPayload(
            title: "Track", artist: "Artist", album: "Album", artworkBase64: try sourceImage()))
        guard case .artworkData(let payload) = try #require(message.bluetoothRepresentation) else {
            Issue.record("Expected artwork response"); return
        }
        #expect(payload.title == "Track")
        #expect(payload.artist == "Artist")
        #expect(payload.album == "Album")
        try checkImage(payload.artworkBase64, pixels: 192, bytes: 24 * 1024)
    }

    @Test func iconsAreReducedWithoutChangingLaunchTargets() throws {
        let slot = LiteAppSlot(slot: 0, title: "Music", target: "/Applications/Music.app", iconDataBase64: try sourceImage())
        guard case .liteAppSlots(let slots) = try #require(ServerMessage.liteAppSlots(slots: [slot]).bluetoothRepresentation) else {
            Issue.record("Expected app slots"); return
        }
        #expect(slots.count == 8)
        #expect(slots[0].title == slot.title)
        #expect(slots[0].target == slot.target)
        try checkImage(slots[0].iconDataBase64, pixels: 64, bytes: 8 * 1024)
        #expect(slots.dropFirst().allSatisfy { !$0.isConfigured })
    }

    @Test func upgradedIconIsLargerThanPreviewAndKeepsResponseIdentity() throws {
        let slot = LiteAppSlot(slot: 3, title: "Music", target: "/Applications/Music.app", iconDataBase64: try sourceImage())
        let message = ServerMessage.liteAppIcon(slot: slot, requestID: "upgrade-3")
        #expect(!message.canSendWithoutAuthentication)
        guard case .liteAppIcon(let upgraded, let requestID) = try #require(message.bluetoothRepresentation) else {
            Issue.record("Expected upgraded icon"); return
        }
        #expect(requestID == "upgrade-3")
        #expect(upgraded.slot == 3)
        #expect(upgraded.target == slot.target)
        try checkImage(upgraded.iconDataBase64, pixels: 256, bytes: 48 * 1024)
        let data = try #require(upgraded.iconDataBase64.flatMap { Data(base64Encoded: $0) })
        let image = try #require(NSBitmapImageRep(data: data))
        #expect(image.pixelsWide == 256)
        let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(message)) as? [String: Any])
        #expect(json["type"] as? String == "liteAppIcon")
        #expect(json["requestID"] as? String == "upgrade-3")
        let previewJSON = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(ServerMessage.liteAppSlots(slots: [slot]))) as? [String: Any])
        #expect(previewJSON["supportsIconUpgrade"] as? Bool == true)
    }

    @Test func playbackUpdatesOmitArtworkButKeepPlaybackState() throws {
        var track = TrackInfo.empty
        track.title = "Track"; track.position = 42; track.isPlaying = true
        track.artworkBase64 = try sourceImage()
        guard case .nowPlaying(let reduced) = try #require(ServerMessage.nowPlaying(track: track).bluetoothRepresentation) else {
            Issue.record("Expected playback update"); return
        }
        track.artworkBase64 = nil
        #expect(reduced == track)
    }
}
