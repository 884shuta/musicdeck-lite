import AppKit
import SwiftUI
import Combine
import Foundation
import MultipeerConnectivity

/// 画面の表示判断と操作を担当する Presenter。共有 Interactor の変更を SwiftUI に通知します。
@MainActor
final class HostApplicationPresenter: ObservableObject {
    private let interactor: any HostApplicationInteracting
    private var observation: AnyCancellable?
    private var handledWindowRequests: [String: UUID] = [:]

    /// SwiftUI が再購読しても、保存済みの同じ要求でフォーカスを奪い直さないようにします。
    private func windowRequests(
        _ publisher: AnyPublisher<UUID?, Never>,
        kind: String
    ) -> AnyPublisher<UUID?, Never> {
        publisher.filter { [weak self] request in
            guard let self, let request,
                  self.handledWindowRequests[kind] != request else { return false }
            self.handledWindowRequests[kind] = request
            return true
        }.eraseToAnyPublisher()
    }

    init(interactor: any HostApplicationInteracting) {
        self.interactor = interactor
        observation = interactor.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    var connectedDevices: [ConnectedDeviceSummary] { interactor.connectedDevices }
    var connectionSettingsWindowRequest: UUID? { interactor.connectionSettingsWindowRequest }
    var connectionSettingsWindowRequestPublisher: AnyPublisher<UUID?, Never> { windowRequests(interactor.connectionSettingsWindowRequestPublisher, kind: "connectionSettings") }
    var isAdvertising: Bool { interactor.isAdvertising }
    var liteLauncherCustomizerWindowRequest: UUID? { interactor.liteLauncherCustomizerWindowRequest }
    var liteLauncherCustomizerWindowRequestPublisher: AnyPublisher<UUID?, Never> { windowRequests(interactor.liteLauncherCustomizerWindowRequestPublisher, kind: "liteLauncherCustomizer") }
    func startAdvertising() {
        interactor.startAdvertising()
    }
    func stopAdvertising() {
        interactor.stopAdvertising()
    }
}
