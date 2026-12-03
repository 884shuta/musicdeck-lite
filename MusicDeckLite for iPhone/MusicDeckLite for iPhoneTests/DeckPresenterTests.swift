import Combine
import Testing
@testable import MusicDeckLite_for_iPhone

@MainActor
struct DeckPresenterTests {
    @Test func invalidQRProducesDiagnosticsVisibleToBothPresenters() {
        let interactor = DeckInteractor()
        let presenter = DeckPresenter(interactor: interactor, disablesNetwork: true)
        let scanner = ScannerPresenter(interactor: interactor)
        let invalidCode = "invalid-qr-private-content"

        #expect(!interactor.connect(scanned: invalidCode))
        #expect(presenter.connectionState == .failed)
        #expect(presenter.connectionDiagnostics.count == 2)
        #expect(presenter.connectionDiagnostics.last?.contains("QRの読み取り失敗") == true)
        #expect(scanner.connectionDiagnostics == presenter.connectionDiagnostics)
        #expect(!presenter.connectionDiagnostics.joined().contains(invalidCode))

        for _ in 0..<4 { _ = interactor.connect(scanned: invalidCode) }
        #expect(presenter.connectionDiagnostics.count == 5)
        interactor.disconnect()
        #expect(presenter.connectionState == .disconnected)
        #expect(presenter.connectionDiagnostics.last?.contains("手動で切断") == true)
    }

    @Test func automaticConnectionRequiresEnabledNetworking() {
        let interactor = DeckInteractorSpy()
        DeckPresenter(interactor: interactor, disablesNetwork: true).activate()
        #expect(interactor.reconnectionCount == 0)
        DeckPresenter(interactor: interactor).activate()
        #expect(interactor.reconnectionCount == 1)
    }

    @Test func forwardsCommandPayloadWithoutChangingProtocolValues() {
        let interactor = DeckInteractorSpy()
        let presenter = DeckPresenter(interactor: interactor)
        presenter.sendCommand("setVolume", value: 42, text: "query", target: "Music")
        #expect(interactor.command == "setVolume")
        #expect(interactor.value == 42)
        #expect(interactor.text == "query")
        #expect(interactor.target == "Music")
    }

    @Test func presenterPublishesChangesAndDoesNotRetainItself() {
        let interactor = DeckInteractorSpy()
        var presenter: DeckPresenter? = DeckPresenter(interactor: interactor)
        weak var weakPresenter = presenter
        var changeCount = 0
        let observation = presenter!.objectWillChange.sink { changeCount += 1 }
        interactor.connectionState = .failed
        #expect(changeCount > 0)
        #expect(presenter?.statusIcon == "exclamationmark.triangle.fill")
        presenter = nil
        #expect(weakPresenter == nil)
        observation.cancel()
    }

    @Test func scannerRejectsInvalidCodesAndAllowsRetry() {
        let interactor = DeckInteractorSpy()
        interactor.acceptsCode = false
        interactor.errorMessage = "Invalid QR"
        let scanner = ScannerPresenter(interactor: interactor)
        scanner.scan("invalid")
        #expect(scanner.scannerFailure?.message == "Invalid QR")
        #expect(scanner.scannerGeneration == 1)
        #expect(!scanner.isProcessingCode)
        #expect(interactor.errorMessage == nil)
        interactor.acceptsCode = true
        scanner.scan("valid")
        scanner.scan("duplicate")
        #expect(interactor.scannedCodes == ["invalid", "valid"])
    }

    @Test func scannerCompletesOnlyAfterItsOwnConnectionSucceeds() {
        let interactor = DeckInteractorSpy()
        let scanner = ScannerPresenter(interactor: interactor)
        scanner.connectionChanged(.connected)
        #expect(!scanner.shouldDismiss)
        scanner.scan("valid")
        scanner.connectionChanged(.connected)
        #expect(scanner.shouldDismiss)
    }

    @Test func scannerRestartsAfterConnectionFailureAndSettingsReturn() {
        let interactor = DeckInteractorSpy()
        let scanner = ScannerPresenter(interactor: interactor)
        scanner.scan("valid")
        interactor.connectionFailureMessage = "Connection timed out"
        scanner.connectionChanged(.failed)
        #expect(scanner.scannerFailure?.message == "Connection timed out")
        #expect(!scanner.isProcessingCode)
        scanner.scannerFailure = QRScannerFailure(message: "Camera denied", canOpenSettings: true)
        scanner.becameActive()
        #expect(scanner.scannerFailure == nil)
        #expect(scanner.scannerGeneration == 2)
    }

    @Test func scannerPresentationWaitsForSettingsDismissal() {
        let router = DeckRouter()
        router.showsSettings = true
        router.scanFromSettings()
        #expect(!router.showsSettings)
        #expect(!router.showsScanner)
        router.settingsDidDismiss()
        #expect(router.showsScanner)
        router.showsScanner = false
        router.settingsDidDismiss()
        #expect(!router.showsScanner)
    }
}

@MainActor
private final class DeckInteractorSpy: DeckInteracting {
    var verificationCode: String?
    let objectWillChange = ObservableObjectPublisher()
    var connectionState: LiteConnectionState = .disconnected {
        willSet { objectWillChange.send() }
    }
    var connectionDiagnostics: [String] = []
    var pendingCommand: PendingDeckCommand?
    var trackInfo = TrackInfo.empty
    var connectedName: String?
    var hasSavedMac = false
    var previousMacName: String?
    var connectionFailureMessage: String?
    var isCheckingNearbyMac = false
    var liteAppSlots = LiteAppSlot.emptySlots
    var errorMessage: String?
    var reconnectionCount = 0
    var acceptsCode = true
    var scannedCodes: [String] = []
    var command: String?
    var value: Double?
    var text: String?
    var target: String?
    func reconnectIfPossible() { reconnectionCount += 1 }
    func reconnect() { reconnectionCount += 1 }
    func connect(scanned rawValue: String) -> Bool {
        scannedCodes.append(rawValue)
        return acceptsCode
    }
    func connectPreviousMac() {}
    func disconnect() {}
    func sendCommand(_ command: String, value: Double?, text: String?, target: String?) {
        self.command = command
        self.value = value
        self.text = text
        self.target = target
    }
    func requestLiteAppSlots() {}
    func openLiteLauncherCustomizer() {}
}
