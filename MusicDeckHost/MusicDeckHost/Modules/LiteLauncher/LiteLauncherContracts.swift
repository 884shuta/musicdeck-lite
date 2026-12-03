import Foundation
import Combine

/// LiteLauncher のユースケースと状態。具象サービスへの依存をこの境界に閉じ込めます。
@MainActor
protocol LiteLauncherInteracting: AnyObject {
    var objectWillChange: ObservableObjectPublisher { get }
    var liteAppSlots: [LiteAppSlot] { get }
    func chooseLiteApplication(for slot: Int, appURL: URL)
    func clearLiteApplication(slot: Int)
}

extension HostInteractor: LiteLauncherInteracting {}
