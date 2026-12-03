import Foundation
import Testing
@testable import MusicDeckHost

@MainActor
struct CommandCompletionTests {
    @Test func authenticationFallbackPreservesDesiredPlaybackAndRequestIdentity() throws {
        let data = Data(#"{"type":"command","command":"playPause","requestID":"operation-1","isPlaying":false}"#.utf8)
        let message = try JSONDecoder().decode(ClientMessage.self, from: data).withTokenIfMissing("trusted-token")
        #expect(message.token == "trusted-token")
        #expect(message.requestID == "operation-1")
        #expect(message.isPlaying == false)
    }

    @Test func completionIsAuthenticatedAndKeepsItsIdentityOnBluetooth() throws {
        var track = TrackInfo.empty
        track.artworkBase64 = "large-artwork"
        let message = ServerMessage.commandResult(requestID: "operation-1", success: true, track: track, message: nil)
        #expect(!message.canSendWithoutAuthentication)
        let lightweight = try #require(message.bluetoothRepresentation)
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(lightweight)) as? [String: Any])
        #expect(object["type"] as? String == "commandResult")
        #expect(object["requestID"] as? String == "operation-1")
        #expect(object["success"] as? Bool == true)
        #expect((object["track"] as? [String: Any])?["artworkBase64"] == nil)
    }

    @Test func unsupportedOperationReportsFailureOnce() {
        var results: [Bool] = []
        ButtonActionManager().executeLiteCommand("unsupported", target: nil) { results.append($0) }
        #expect(results == [false])
    }
}
