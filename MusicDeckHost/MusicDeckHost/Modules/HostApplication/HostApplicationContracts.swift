import Foundation
import Combine

/// HostApplication のユースケースと状態。具象サービスへの依存をこの境界に閉じ込めます。
@MainActor
protocol HostApplicationInteracting: AnyObject {
    var objectWillChange: ObservableObjectPublisher { get }
    var connectedDevices: [ConnectedDeviceSummary] { get }
    var connectionSettingsWindowRequest: UUID? { get }
    var connectionSettingsWindowRequestPublisher: AnyPublisher<UUID?, Never> { get }
    var isAdvertising: Bool { get }
    var liteLauncherCustomizerWindowRequest: UUID? { get }
    var liteLauncherCustomizerWindowRequestPublisher: AnyPublisher<UUID?, Never> { get }
    func startAdvertising()
    func stopAdvertising()
}

extension HostInteractor: HostApplicationInteracting {}
