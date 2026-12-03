import Combine
import Foundation

/// View が必要とする状態と操作だけを公開する境界。テストでは通信なしの実装を注入できます。
@MainActor
protocol DeckInteracting: AnyObject {
    var objectWillChange: ObservableObjectPublisher { get }
    var connectionState: LiteConnectionState { get }
    var connectionDiagnostics: [String] { get }
    var trackInfo: TrackInfo { get }
    var pendingCommand: PendingDeckCommand? { get }
    var connectedName: String? { get }
    var verificationCode: String? { get }
    var hasSavedMac: Bool { get }
    var previousMacName: String? { get }
    var connectionFailureMessage: String? { get }
    var isCheckingNearbyMac: Bool { get }
    var liteAppSlots: [LiteAppSlot] { get }
    var errorMessage: String? { get set }
    func reconnectIfPossible()
    func reconnect()
    func connect(scanned rawValue: String) -> Bool
    func connectPreviousMac()
    func disconnect()
    func sendCommand(_ command: String, value: Double?, text: String?, target: String?)
    func requestLiteAppSlots()
    func openLiteLauncherCustomizer()
}

extension DeckInteractor: DeckInteracting {}
