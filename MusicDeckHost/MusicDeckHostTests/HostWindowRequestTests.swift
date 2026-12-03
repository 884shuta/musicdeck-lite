import Combine
import Foundation
import Testing
@testable import MusicDeckHost

@MainActor
struct HostWindowRequestTests {
    @Test func windowRequestIsNotReplayedWhenViewResubscribes() {
        let interactor = WindowRequestInteractorSpy()
        let presenter = HostApplicationPresenter(interactor: interactor)
        let firstRequest = UUID()
        interactor.connectionSettingsWindowRequest = firstRequest
        var received: [UUID] = []

        var subscription: AnyCancellable? = presenter.connectionSettingsWindowRequestPublisher
            .compactMap { $0 }
            .sink { received.append($0) }
        #expect(received == [firstRequest])
        subscription?.cancel()

        // A view update subscribes to the same saved @Published value again.
        subscription = presenter.connectionSettingsWindowRequestPublisher
            .compactMap { $0 }
            .sink { received.append($0) }
        interactor.objectWillChange.send()
        interactor.connectionSettingsWindowRequest = firstRequest
        #expect(received == [firstRequest])

        // A later explicit request must still open the window.
        let secondRequest = UUID()
        interactor.connectionSettingsWindowRequest = secondRequest
        #expect(received == [firstRequest, secondRequest])
        subscription?.cancel()
    }
}

@MainActor
private final class WindowRequestInteractorSpy: HostApplicationInteracting {
    let objectWillChange = ObservableObjectPublisher()
    var connectedDevices: [ConnectedDeviceSummary] = []
    var isAdvertising = false
    @Published var connectionSettingsWindowRequest: UUID?
    @Published var liteLauncherCustomizerWindowRequest: UUID?
    var connectionSettingsWindowRequestPublisher: AnyPublisher<UUID?, Never> {
        $connectionSettingsWindowRequest.eraseToAnyPublisher()
    }
    var liteLauncherCustomizerWindowRequestPublisher: AnyPublisher<UUID?, Never> {
        $liteLauncherCustomizerWindowRequest.eraseToAnyPublisher()
    }
    func startAdvertising() { isAdvertising = true }
    func stopAdvertising() { isAdvertising = false }
}
