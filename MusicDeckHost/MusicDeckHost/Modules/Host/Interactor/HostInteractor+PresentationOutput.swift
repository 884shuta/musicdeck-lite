import Combine
import Foundation

extension HostInteractor {
    var liteLauncherCustomizerWindowRequestPublisher: AnyPublisher<UUID?, Never> { $liteLauncherCustomizerWindowRequest.eraseToAnyPublisher() }
    var connectionSettingsWindowRequestPublisher: AnyPublisher<UUID?, Never> { $connectionSettingsWindowRequest.eraseToAnyPublisher() }
}
