import Foundation
import UIKit
import Testing
@testable import MusicDeckLite_for_iPhone

@MainActor
@Suite(.serialized)
struct BluetoothConnectionTests {
    @Test func bluetoothStartsOnlyOnFallbackAndAuthenticatesBeforeCommands() throws {
        let ble = BLESpy()
        let interactor = DeckInteractor(bluetoothFactory: { _ in ble })
        #expect(ble.startCount == 0)
        #expect(interactor.beginBluetoothFallbackForTesting(secret: Data(repeating: 1, count: 32), pairingCode: "test-code"))
        #expect(ble.startCount == 1)
        #expect(interactor.connectionState == .connecting)
        #expect(!interactor.beginBluetoothFallbackForTesting(secret: Data(repeating: 1, count: 32), pairingCode: "test-code"))
        #expect(ble.startCount == 1)
        ble.onReady?()
        #expect(interactor.connectionState == .pairing)
        #expect(ble.frames.map(\.type) == [.hello, .authRequest])
        let auth = try JSONSerialization.jsonObject(with: ble.frames[1].payload) as? [String: Any]
        #expect(auth?["pairingCode"] as? String == "test-code")
        ble.onFrame?(MusicDeckMessageFrame(type: .authResult, payload: Data(#"{"success":true,"token":"test-token"}"#.utf8)))
        #expect(interactor.connectionState == .connected)
        let commands = try ble.frames.dropFirst(2).map {
            (try JSONSerialization.jsonObject(with: $0.payload) as? [String: Any])?["command"] as? String
        }
        #expect(commands == ["refresh", "requestLiteAppSlots"])
        interactor.disconnect()
        #expect(ble.stopCount == 1)
        #expect(interactor.connectionState == .disconnected)
    }

    @Test func authenticatedStandbyTakesOverAndTCPReturnsAfterAProbe() async throws {
        let fixture = FailoverFixture()
        defer { fixture.cleanUp() }

        let primary = try await fixture.connectTCP()
        let ble = try #require(fixture.bluetooth.first)
        ble.onReady?()
        let auth = try #require(ble.frames.last)
        let payload = try JSONSerialization.jsonObject(with: auth.payload) as? [String: Any]
        #expect(payload?["token"] as? String == "test-token")
        #expect(payload?["bluetoothStandby"] as? Bool == true)
        fixture.authenticate(ble)
        #expect(ble.frames.map(\.type) == [.hello, .authRequest])

        fixture.interactor.sendCommand("nextTrack")
        #expect(fixture.interactor.pendingCommand != nil)
        primary.onDisconnect?(nil)
        try await waitUntil { ble.commands.contains("refresh") }
        #expect(fixture.interactor.connectionState == .connected)
        #expect(fixture.interactor.pendingCommand == nil)
        #expect(!ble.commands.contains("nextTrack"))
        let refresh = try #require(ble.commandPayloads.first)
        #expect(refresh["replacesDirectConnectionID"] as? String == "original-tcp")

        let recovery = try await fixture.nextTCP()
        recovery.onStateChange?(.ready)
        recovery.authenticate(id: "recovered-tcp")
        try await waitUntil { recovery.frames.contains { $0.type == .ping } }
        fixture.interactor.sendCommand("requestLiteAppSlots")
        #expect(ble.commands.last == "requestLiteAppSlots")
        #expect(recovery.commands.isEmpty)
        recovery.receive(.pong)
        try await waitUntil { recovery.commands.contains("refresh") }
        #expect(ble.stopCount == 0)
        #expect(fixture.bluetooth.count == 1)

        recovery.onDisconnect?(nil)
        try await waitUntil {
            ble.commandPayloads.contains { $0["replacesDirectConnectionID"] as? String == "recovered-tcp" }
        }
        #expect(fixture.interactor.connectionState == .connected)
    }

    @Test func standbyCanRecoverIndependentlyAndStaleCallbacksAreIgnored() async throws {
        let fixture = FailoverFixture()
        defer { fixture.cleanUp() }

        let primary = try await fixture.connectTCP()
        let first = try #require(fixture.bluetooth.first)
        first.onReady?()
        let staleFrame = first.onFrame
        first.onDisconnect?("Bluetooth unavailable")
        try await waitUntil { fixture.bluetooth.count == 2 }
        #expect(fixture.interactor.connectionState == .connected)
        #expect(primary.cancelCount == 0)

        let second = fixture.bluetooth[1]
        second.onReady?()
        primary.onDisconnect?(nil)
        try await waitUntil { fixture.interactor.connectionState == .pairing }
        staleFrame?(fixture.authResult)
        #expect(fixture.interactor.connectionState == .pairing)
        fixture.authenticate(second)
        #expect(fixture.interactor.connectionState == .connected)
        #expect(second.commands.contains("refresh"))

        fixture.interactor.disconnect()
        let attemptCount = fixture.direct.count
        second.onFrame?(fixture.authResult)
        try await Task.sleep(for: .milliseconds(80))
        #expect(fixture.interactor.connectionState == .disconnected)
        #expect(fixture.direct.count == attemptCount)
    }

    @Test func tcpRecoverySurvivesBluetoothLossWhileTheProbeIsInFlight() async throws {
        let fixture = FailoverFixture()
        defer { fixture.cleanUp() }

        let primary = try await fixture.connectTCP()
        let ble = try #require(fixture.bluetooth.first)
        ble.onReady?()
        fixture.authenticate(ble)
        primary.onDisconnect?(nil)
        let recovery = try await fixture.nextTCP()
        ble.onDisconnect?("Bluetooth disconnected")
        #expect(fixture.interactor.connectionState == .connecting)
        #expect(recovery.cancelCount == 0)

        recovery.onStateChange?(.ready)
        recovery.authenticate(id: "recovered-tcp")
        recovery.receive(.pong)
        try await waitUntil { fixture.interactor.connectionState == .connected }
        #expect(recovery.commands.contains("refresh"))
        #expect(fixture.bluetooth.count == 2)
    }

    @Test func foregroundRefreshKeepsAuthenticatedBluetoothSession() throws {
        let (interactor, ble) = authenticatedInteractor()
        let presenter = DeckPresenter(interactor: interactor)
        let sentCount = ble.frames.count

        presenter.activate()

        #expect(interactor.connectionState == .connected)
        #expect(ble.startCount == 1)
        #expect(ble.stopCount == 0)
        let refresh = try #require(ble.frames.dropFirst(sentCount).first)
        let payload = try JSONSerialization.jsonObject(with: refresh.payload) as? [String: Any]
        #expect(payload?["command"] as? String == "refresh")

        interactor.disconnect()
        let disconnectedCount = ble.frames.count
        presenter.activate()
        #expect(interactor.connectionState == .disconnected)
        #expect(ble.frames.count == disconnectedCount)
    }

    @Test func pairingCanBeApprovedAfterTheTransportTimeout() async throws {
        let ble = BLESpy()
        let interactor = DeckInteractor(bluetoothFactory: { _ in ble })
        defer { interactor.disconnect() }
        #expect(interactor.beginBluetoothFallbackForTesting(
            secret: Data(repeating: 1, count: 32), pairingCode: "123456",
            expiresAt: Date().addingTimeInterval(60)
        ))
        ble.onReady?()
        ble.onFrame?(MusicDeckMessageFrame(
            type: .authResult, payload: Data(#"{"success":false,"code":"approval_required"}"#.utf8)
        ))

        try await Task.sleep(for: .milliseconds(12_200))

        #expect(interactor.connectionState == .pairing)
        #expect(ble.frames.map(\.type) == [.hello, .authRequest, .authRequest])
        ble.onFrame?(MusicDeckMessageFrame(
            type: .authResult, payload: Data(#"{"success":true,"token":"test-token"}"#.utf8)
        ))
        #expect(interactor.connectionState == .connected)
    }

    @Test func waitingForApprovalStopsAtQRExpiration() async throws {
        let ble = BLESpy()
        let interactor = DeckInteractor(bluetoothFactory: { _ in ble })
        defer { interactor.disconnect() }
        #expect(interactor.beginBluetoothFallbackForTesting(
            secret: Data(repeating: 1, count: 32), pairingCode: "123456",
            expiresAt: Date().addingTimeInterval(0.1)
        ))
        ble.onReady?()
        ble.onFrame?(MusicDeckMessageFrame(
            type: .authResult, payload: Data(#"{"success":false,"code":"approval_required"}"#.utf8)
        ))

        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while interactor.connectionState == .pairing, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(interactor.connectionState == .failed)
        #expect(interactor.errorMessage?.contains("有効期限が切れました") == true)
        #expect(ble.frames.map(\.type) == [.hello, .authRequest])
    }

    @Test func playbackUpdatesBeforeSendingAndWaitsForItsOwnCompletion() throws {
        let (interactor, ble) = authenticatedInteractor()
        defer { interactor.disconnect() }
        let presenter = DeckPresenter(interactor: interactor)
        var updatedBeforeSend = false
        ble.onSend = {
            updatedBeforeSend = presenter.trackInfo.isPlaying && presenter.isPerformingCommand
        }
        presenter.sendCommand("playPause")
        #expect(updatedBeforeSend)
        let request = try #require(try JSONSerialization.jsonObject(with: ble.frames.last!.payload) as? [String: Any])
        let requestID = try #require(request["requestID"] as? String)
        #expect(request["isPlaying"] as? Bool == true)
        #expect(request["command"] as? String == "playPause")
        let sentCount = ble.frames.count
        presenter.sendCommand("playPause")
        #expect(ble.frames.count == sentCount)

        // A periodic update or another request's completion cannot hide the indicator or undo the icon.
        try deliver(["type": "nowPlaying", "track": trackObject(isPlaying: false)], to: ble)
        try deliver(["type": "commandResult", "requestID": "unrelated", "success": true], to: ble)
        #expect(presenter.isPerformingCommand)
        #expect(presenter.trackInfo.isPlaying)
        try deliver(["type": "commandResult", "requestID": requestID, "success": true,
                     "track": trackObject(isPlaying: true)], to: ble)
        #expect(!presenter.isPerformingCommand)
        #expect(presenter.trackInfo.isPlaying)
    }

    @Test func failedCommandRollsBackAndDisconnectClearsPendingOperation() throws {
        let (interactor, ble) = authenticatedInteractor()
        let presenter = DeckPresenter(interactor: interactor)
        presenter.sendCommand("playPause")
        let requestID = try #require(interactor.pendingCommand?.requestID)
        try deliver(["type": "commandResult", "requestID": requestID, "success": false,
                     "message": "Permission denied"], to: ble)
        #expect(!presenter.isPerformingCommand)
        #expect(!presenter.trackInfo.isPlaying)
        #expect(presenter.errorMessage == "Permission denied")
        presenter.sendCommand("window_minimize")
        #expect(presenter.isPerformingCommand)
        interactor.disconnect()
        #expect(!presenter.isPerformingCommand)
    }

    @Test func commandTimeoutRestoresConfirmedState() async throws {
        let (interactor, _) = authenticatedInteractor(commandTimeout: .milliseconds(20))
        defer { interactor.disconnect() }
        interactor.sendCommand("playPause")
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while interactor.pendingCommand != nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(interactor.pendingCommand == nil)
        #expect(!interactor.trackInfo.isPlaying)
        #expect(interactor.errorMessage?.contains("操作完了を確認できません") == true)
    }

    @Test func failedArtworkRequestRetriesWithoutDuplicatingPeriodicUpdates() async throws {
        let (interactor, ble) = authenticatedInteractor(artworkRetryDelay: .milliseconds(20), artworkResponseTimeout: .seconds(3))
        defer { interactor.disconnect() }
        try deliver(["type": "nowPlaying", "track": trackObject(isPlaying: true)], to: ble)
        #expect(artworkRequests(ble).count == 1)
        try deliver(["type": "nowPlaying", "track": trackObject(isPlaying: true)], to: ble)
        #expect(artworkRequests(ble).count == 1)
        try deliver(["type": "error", "code": "artwork_unavailable"], to: ble)
        try await waitForArtworkRequests(count: 2, ble: ble)
        let artwork = iconImage(pixels: 192)
        try deliver(["type": "artworkData", "title": "Track", "artist": "Artist", "album": "Album", "artworkBase64": artwork], to: ble)
        #expect(interactor.trackInfo.artworkBase64 == artwork)
        try await Task.sleep(for: .milliseconds(60))
        #expect(artworkRequests(ble).count == 2)
        #expect(interactor.errorMessage == nil)
    }

    @Test func changingTracksCancelsOldRetriesAndRejectsOldArtwork() async throws {
        let (interactor, ble) = authenticatedInteractor(artworkRetryDelay: .milliseconds(50), artworkResponseTimeout: .seconds(3))
        defer { interactor.disconnect() }
        try deliver(["type": "nowPlaying", "track": trackObject(isPlaying: true)], to: ble)
        try deliver(["type": "error", "code": "artwork_unavailable"], to: ble)
        var nextTrack = trackObject(isPlaying: true)
        nextTrack["title"] = "Next Track"
        try deliver(["type": "nowPlaying", "track": nextTrack], to: ble)
        let artwork = iconImage(pixels: 192)
        try deliver(["type": "artworkData", "title": "Track", "artist": "Artist", "album": "Album", "artworkBase64": artwork], to: ble)
        #expect(interactor.trackInfo.artworkBase64 == nil)
        try await Task.sleep(for: .milliseconds(100))
        #expect(artworkRequests(ble).count == 2)
        #expect(artworkRequests(ble).last?["title"] as? String == "Next Track")
        try deliver(["type": "artworkData", "title": "Next Track", "artist": "Artist", "album": "Album", "artworkBase64": artwork], to: ble)
        #expect(interactor.trackInfo.artworkBase64 == artwork)
        // 戻った曲でも新しい取得を開始する。
        try deliver(["type": "nowPlaying", "track": trackObject(isPlaying: true)], to: ble)
        #expect(artworkRequests(ble).count == 3)
        #expect(interactor.trackInfo.artworkBase64 == nil)
        interactor.disconnect()
        let count = ble.frames.count
        try await Task.sleep(for: .milliseconds(100))
        #expect(ble.frames.count == count)
    }

    @Test func lostAndInvalidArtworkResponsesHaveBoundedRetries() async throws {
        let (interactor, ble) = authenticatedInteractor(artworkResponseTimeout: .milliseconds(20))
        defer { interactor.disconnect() }
        try deliver(["type": "nowPlaying", "track": trackObject(isPlaying: true)], to: ble)
        try deliver(["type": "artworkData", "title": "Track", "artist": "Artist", "album": "Album", "artworkBase64": Data("invalid image".utf8).base64EncodedString()], to: ble)
        #expect(interactor.trackInfo.artworkBase64 == nil)
        try await waitForArtworkRequests(count: 4, ble: ble)
        try await Task.sleep(for: .milliseconds(100))
        try deliver(["type": "nowPlaying", "track": trackObject(isPlaying: true)], to: ble)
        #expect(artworkRequests(ble).count == 4)
    }

    @Test func artworkIsFetchedBeforeAppIconUpgrades() async throws {
        let ble = BLESpy()
        let interactor = DeckInteractor(bluetoothFactory: { _ in ble }, iconUpgradeDelay: .milliseconds(10))
        defer { interactor.disconnect() }
        _ = interactor.beginBluetoothFallbackForTesting(secret: Data(repeating: 1, count: 32), pairingCode: "test-code")
        ble.onReady?()
        ble.onFrame?(MusicDeckMessageFrame(type: .authResult, payload: Data(#"{"success":true,"token":"test-token"}"#.utf8)))
        try deliver(["type": "nowPlaying", "track": trackObject(isPlaying: true)], to: ble)
        try deliver(["type": "liteAppSlots", "supportsIconUpgrade": true,
                     "slots": [["slot": 0, "title": "Music", "target": "/Applications/Music.app", "iconDataBase64": iconImage(pixels: 64)]]], to: ble)
        try await Task.sleep(for: .milliseconds(50))
        #expect(iconRequests(ble).isEmpty)
        let artwork = iconImage(pixels: 192)
        try deliver(["type": "artworkData", "title": "Track", "artist": "Artist", "album": "Album", "artworkBase64": artwork], to: ble)
        _ = try await waitForIconRequest(count: 1, ble: ble)
        #expect(interactor.trackInfo.artworkBase64 == artwork)
    }

    private func artworkRequests(_ ble: BLESpy) -> [[String: Any]] {
        ble.frames.filter { $0.type == .artworkRequest }.compactMap {
            try? JSONSerialization.jsonObject(with: $0.payload) as? [String: Any]
        }
    }

    private func waitForArtworkRequests(count: Int, ble: BLESpy) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while artworkRequests(ble).count < count, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(artworkRequests(ble).count >= count)
    }

    @Test func iconsUpgradeOneAtATimeAndDisconnectStopsBackgroundRequests() async throws {
        let ble = BLESpy()
        let interactor = DeckInteractor(bluetoothFactory: { _ in ble }, iconUpgradeDelay: .milliseconds(10), iconUpgradeTimeout: .seconds(3))
        defer { interactor.disconnect() }
        _ = interactor.beginBluetoothFallbackForTesting(secret: Data(repeating: 1, count: 32), pairingCode: "test-code")
        ble.onReady?()
        ble.onFrame?(MusicDeckMessageFrame(type: .authResult, payload: Data(#"{"success":true,"token":"test-token"}"#.utf8)))
        let preview = iconImage(pixels: 64)
        let full = iconImage(pixels: 256)
        let slots: [[String: Any]] = (0..<2).map {
            ["slot": $0, "title": "App \($0)", "target": "/Applications/App\($0).app", "iconDataBase64": preview]
        }
        let snapshot: [String: Any] = ["type": "liteAppSlots", "supportsIconUpgrade": true, "slots": slots]
        try deliver(snapshot, to: ble)
        #expect(interactor.liteAppSlots[0].iconDataBase64 == preview)
        let first = try await waitForIconRequest(count: 1, ble: ble)
        #expect(first["value"] as? Int == 0)
        #expect(interactor.pendingCommand == nil)
        try await Task.sleep(for: .milliseconds(50))
        #expect(iconRequests(ble).count == 1)
        var upgradedSlot = slots[0]
        upgradedSlot["iconDataBase64"] = full
        try deliver(["type": "liteAppIcon", "requestID": "unrelated", "appSlot": upgradedSlot], to: ble)
        #expect(interactor.liteAppSlots[0].iconDataBase64 == preview)
        try deliver(["type": "liteAppIcon", "requestID": first["requestID"]!, "appSlot": upgradedSlot], to: ble)
        #expect(interactor.liteAppSlots[0].iconDataBase64 == full)
        let second = try await waitForIconRequest(count: 2, ble: ble)
        #expect(second["value"] as? Int == 1)
        try deliver(snapshot, to: ble)
        #expect(interactor.liteAppSlots[0].iconDataBase64 == full)
        interactor.disconnect()
        let count = ble.frames.count
        try await Task.sleep(for: .milliseconds(300))
        #expect(ble.frames.count == count)
    }

    @Test func olderHostDoesNotReceiveUpgradeRequests() async throws {
        let (interactor, ble) = authenticatedInteractor()
        defer { interactor.disconnect() }
        try deliver(["type": "liteAppSlots", "slots": [["slot": 0, "title": "Music", "target": "/Applications/Music.app"]]], to: ble)
        try await Task.sleep(for: .milliseconds(50))
        #expect(iconRequests(ble).isEmpty)
    }

    private func iconImage(pixels: CGFloat) -> String {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: pixels, height: pixels), format: format).pngData { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: pixels, height: pixels))
        }.base64EncodedString()
    }

    private func iconRequests(_ ble: BLESpy) -> [[String: Any]] {
        ble.frames.compactMap { try? JSONSerialization.jsonObject(with: $0.payload) as? [String: Any] }
            .filter { $0["command"] as? String == "requestLiteAppIcon" }
    }

    private func waitForIconRequest(count: Int, ble: BLESpy) async throws -> [String: Any] {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while iconRequests(ble).count < count, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let requests = iconRequests(ble)
        try #require(requests.count >= count)
        return requests[count - 1]
    }

    private func authenticatedInteractor(commandTimeout: Duration = .seconds(15), artworkRetryDelay: Duration = .seconds(3), artworkResponseTimeout: Duration = .seconds(12)) -> (DeckInteractor, BLESpy) {
        let ble = BLESpy()
        let interactor = DeckInteractor(bluetoothFactory: { _ in ble }, commandTimeout: commandTimeout, artworkRetryDelay: artworkRetryDelay, artworkResponseTimeout: artworkResponseTimeout)
        _ = interactor.beginBluetoothFallbackForTesting(secret: Data(repeating: 1, count: 32), pairingCode: "test-code")
        ble.onReady?()
        ble.onFrame?(MusicDeckMessageFrame(type: .authResult, payload: Data(#"{"success":true,"token":"test-token"}"#.utf8)))
        return (interactor, ble)
    }

    private func deliver(_ message: [String: Any], to ble: BLESpy) throws {
        ble.onFrame?(MusicDeckMessageFrame(type: .legacyServerMessage, payload: try JSONSerialization.data(withJSONObject: message)))
    }

    private func trackObject(isPlaying: Bool) -> [String: Any] {
        ["title": "Track", "artist": "Artist", "album": "Album", "duration": 180,
         "position": 12, "isPlaying": isPlaying, "volume": 50, "shuffleEnabled": false, "repeatMode": "off"]
    }

    @Test func cancelledBluetoothCallbacksCannotReviveDisconnectedSession() {
        let ble = BLESpy()
        let interactor = DeckInteractor(bluetoothFactory: { _ in ble })
        _ = interactor.beginBluetoothFallbackForTesting(secret: Data(repeating: 1, count: 32), pairingCode: "test-code")
        let staleReady = ble.onReady
        let staleFrame = ble.onFrame
        interactor.disconnect()
        staleReady?()
        staleFrame?(MusicDeckMessageFrame(type: .authResult, payload: Data(#"{"success":true,"token":"stale-token"}"#.utf8)))
        #expect(interactor.connectionState == .disconnected)
        #expect(ble.frames.isEmpty)
    }

    @Test func bluetoothAuthenticationFailureStopsTransport() {
        let ble = BLESpy()
        let interactor = DeckInteractor(bluetoothFactory: { _ in ble })
        _ = interactor.beginBluetoothFallbackForTesting(secret: Data(repeating: 1, count: 32), pairingCode: "test-code")
        ble.onReady?()
        ble.onFrame?(MusicDeckMessageFrame(type: .authResult, payload: Data(#"{"success":false,"message":"QR expired"}"#.utf8)))
        #expect(interactor.connectionState == .failed)
        #expect(interactor.errorMessage == "QR expired")
        #expect(ble.stopCount == 1)
        interactor.disconnect()
    }
}

@MainActor
private final class BLESpy: BluetoothRemoteConnecting {
    var onReady: (() -> Void)?
    var onIdentity: ((MusicDeckEndpoint) -> Void)?
    var onFrame: ((MusicDeckMessageFrame) -> Void)?
    var onDiagnostic: ((String) -> Void)?
    var onDisconnect: ((String) -> Void)?
    var startCount = 0
    var stopCount = 0
    var frames: [MusicDeckMessageFrame] = []
    var onSend: (() -> Void)?
    func start() { startCount += 1 }
    func stop() { stopCount += 1 }
    func send(_ payload: Data, type: MusicDeckMessageType) { onSend?(); frames.append(MusicDeckMessageFrame(type: type, payload: payload)) }
}

@MainActor
private final class FailoverFixture {
    let endpoint = MusicDeckEndpoint(host: "\(UUID().uuidString).test", port: 17651, displayName: "Test Mac")
    let priorEndpoint = LastMusicDeckStore.load()
    var direct: [DirectSpy] = []
    var bluetooth: [BLESpy] = []
    lazy var interactor = DeckInteractor(
        bluetoothFactory: { [unowned self] _ in
            let spy = BLESpy()
            bluetooth.append(spy)
            return spy
        },
        directFactory: { [unowned self] _, _ in
            let spy = DirectSpy()
            direct.append(spy)
            return spy
        },
        transportRetryBaseDelay: 0.02
    )
    let authResult = MusicDeckMessageFrame(
        type: .authResult, payload: Data(#"{"success":true,"token":"test-token"}"#.utf8)
    )

    func connectTCP() async throws -> DirectSpy {
        interactor.connectDirectForTesting(to: endpoint, secret: Data(repeating: 1, count: 32), token: "test-token")
        let primary = try #require(direct.first)
        primary.onStateChange?(.ready)
        primary.authenticate(id: "original-tcp")
        try await waitUntil { self.interactor.connectionState == .connected }
        return primary
    }

    func authenticate(_ ble: BLESpy) {
        ble.onFrame?(authResult)
    }

    func nextTCP() async throws -> DirectSpy {
        try await waitUntil { self.direct.count == 2 }
        return direct[1]
    }

    func cleanUp() {
        interactor.disconnect()
        LiteCredentialStore.deleteToken(for: endpoint)
        if LastMusicDeckStore.load() == endpoint {
            if let priorEndpoint { LastMusicDeckStore.save(priorEndpoint) }
            else { LastMusicDeckStore.clear() }
        }
    }
}

@MainActor
private final class DirectSpy: DirectRemoteConnecting {
    var onStateChange: ((DirectConnectionState) -> Void)?
    var onDiagnostic: ((String) -> Void)?
    var onMessage: ((DirectIncomingMessage) -> Void)?
    var onDisconnect: ((Error?) -> Void)?
    var frames: [MusicDeckMessageFrame] = []
    var cancelCount = 0
    var commands: [String] { decodedCommands(frames).compactMap { $0["command"] as? String } }

    func start() {}
    func cancel() { cancelCount += 1 }
    func send(_ data: Data, type: MusicDeckMessageType) {
        frames.append(MusicDeckMessageFrame(type: type, payload: data))
    }

    func authenticate(id: String) {
        receive(.authResult, payload: Data(#"{"success":true,"token":"test-token","connectionID":"\#(id)"}"#.utf8))
    }

    func receive(_ type: MusicDeckMessageType, payload: Data = Data()) {
        onMessage?(.frame(MusicDeckMessageFrame(type: type, payload: payload)))
    }
}

private extension BLESpy {
    var commandPayloads: [[String: Any]] { decodedCommands(frames) }
    var commands: [String] { commandPayloads.compactMap { $0["command"] as? String } }
}

private func decodedCommands(_ frames: [MusicDeckMessageFrame]) -> [[String: Any]] {
    frames.filter { $0.type == .legacyClientMessage }.compactMap {
        (try? JSONSerialization.jsonObject(with: $0.payload)) as? [String: Any]
    }
}

@MainActor
private func waitUntil(_ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(2))
    while !condition(), ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(5))
    }
    try #require(condition())
}
