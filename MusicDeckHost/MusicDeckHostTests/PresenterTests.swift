import Combine
import Foundation
import MultipeerConnectivity
import Testing
@testable import MusicDeckHost

@MainActor
struct PresenterTests {
    @Test func settingsTogglesAdvertisingFromConnectionState() {
        let interactor = SettingsInteractorSpy()
        let presenter = ConnectionSettingsPresenter(interactor: interactor)
        #expect(presenter.connectionActionTitle == "接続を開始")
        presenter.toggleConnection()
        #expect(interactor.starts == 1)
        interactor.isAdvertising = true
        #expect(presenter.connectionActionTitle == "停止")
        presenter.toggleConnection()
        #expect(interactor.stops == 1)
        interactor.networkConnectionState = .connected
        #expect(presenter.isConnected)
        #expect(presenter.connectionActionTitle == "切断")
        presenter.toggleConnection()
        #expect(interactor.stops == 2)
    }

    @Test func deniedAutomationOpensSettingsInsteadOfRequestingAgain() {
        let interactor = SettingsInteractorSpy()
        let presenter = ConnectionSettingsPresenter(interactor: interactor)
        presenter.requestAutomationPermission()
        #expect(interactor.requestedAutomation == 1)
        interactor.musicAutomationPermissionState = .denied
        presenter.requestAutomationPermission()
        #expect(interactor.openedAutomation == 1)
        #expect(interactor.requestedAutomation == 1)
    }

    @Test func appearanceRecordsGuideThroughInteractor() {
        let interactor = SettingsInteractorSpy()
        ConnectionSettingsPresenter(interactor: interactor).appeared()
        #expect(interactor.markedGuideSeen)
        #expect(interactor.expirationChecks == 1)
    }

    @Test func settingsPresenterReleasesObservation() {
        let interactor = SettingsInteractorSpy()
        var presenter: ConnectionSettingsPresenter? = ConnectionSettingsPresenter(interactor: interactor)
        weak var weakPresenter = presenter
        var changes = 0
        let observation = presenter!.objectWillChange.sink { changes += 1 }
        interactor.objectWillChange.send()
        #expect(changes == 1)
        presenter = nil
        #expect(weakPresenter == nil)
        observation.cancel()
    }

    @Test func launcherPickerCancellationDoesNotMutateSlots() {
        let interactor = LauncherInteractorSpy()
        let presenter = LiteLauncherPresenter(interactor: interactor, router: PickerStub(url: nil))
        presenter.chooseApplication(for: 3)
        #expect(interactor.chosenSlot == nil)
    }

    @Test func launcherPickerPreservesSlotAndApplicationURL() {
        let interactor = LauncherInteractorSpy()
        let url = URL(fileURLWithPath: "/Applications/Music.app")
        let presenter = LiteLauncherPresenter(interactor: interactor, router: PickerStub(url: url))
        presenter.chooseApplication(for: 7)
        #expect(interactor.chosenSlot == 7)
        #expect(interactor.chosenURL == url)
    }
}

@MainActor
private struct PickerStub: ApplicationPicking {
    let url: URL?
    func chooseApplication(title: String, prompt: String) -> URL? { url }
}

@MainActor
private final class LauncherInteractorSpy: LiteLauncherInteracting {
    let objectWillChange = ObservableObjectPublisher()
    var liteAppSlots = LiteAppSlot.emptySlots
    var chosenSlot: Int?
    var chosenURL: URL?
    func chooseLiteApplication(for slot: Int, appURL: URL) {
        chosenSlot = slot
        chosenURL = appURL
    }
    func clearLiteApplication(slot: Int) {}
}

@MainActor
private final class SettingsInteractorSpy: ConnectionSettingsInteracting {
    var bluetoothPermissionState: BluetoothMusicDeckHostService.PermissionState = .notDetermined
    var directListenerIsReady = false
    var pendingAuthorizationCode = ""
    func openBluetoothPermissionSettings() {}
    func openTCPPermissionSettings() {}
    func approveIPhoneConnection() -> Bool { false }
    var starts = 0
    var stops = 0
    var requestedAutomation = 0
    var openedAutomation = 0
    var markedGuideSeen = false
    var expirationChecks = 0
    var objectWillChange: ObservableObjectPublisher = ObservableObjectPublisher()
    var connectedDevices: [ConnectedDeviceSummary] = []
    var connectedPeers: [MCPeerID] = []
    var isAccessibilityPermissionGranted: Bool = false
    var isAdvertising: Bool = false
    var lastErrorMessage: String? = nil
    var musicAutomationPermissionState: MusicAutomationPermissionState = .actionRequired
    var networkConnectionState: MusicDeckConnectionState = .stopped
    var qrConnectionPayload: String = "QR"
    func markConnectionGuideSeen() { markedGuideSeen = true }
    func openAccessibilityPermissionSettings() {  }
    func openAutomationPermissionSettings() { openedAutomation += 1 }
    func refreshQRConnectionPayload() {  }
    func refreshExpiredQRConnectionPayload(now: Date) { expirationChecks += 1 }
    func refreshSystemPermissionStatus() {  }
    func regeneratePairingCode() {  }
    func requestMusicAutomationPermission() { requestedAutomation += 1 }
    func startAdvertising() { starts += 1 }
    func stopAdvertising() { stops += 1 }
}
