import Combine
import Foundation
import SwiftUI

/// SwiftUI の表示状態とユーザー操作をまとめ、通信の詳細は Interactor に委譲します。
@MainActor
final class DeckPresenter: ObservableObject {
    private let interactor: any DeckInteracting
    private let disablesNetwork: Bool
    private var observation: AnyCancellable?

    init(interactor: any DeckInteracting, disablesNetwork: Bool = false) {
        self.interactor = interactor
        self.disablesNetwork = disablesNetwork
        observation = interactor.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    var connectionState: LiteConnectionState { interactor.connectionState }
    var connectionDiagnostics: [String] { interactor.connectionDiagnostics }
    var trackInfo: TrackInfo {
        guard let isPlaying = interactor.pendingCommand?.expectedIsPlaying else { return interactor.trackInfo }
        return interactor.trackInfo.replacingPlayback(isPlaying: isPlaying)
    }
    var isPerformingCommand: Bool { interactor.pendingCommand != nil }
    var connectedName: String? { interactor.connectedName }
    var verificationCode: String? { interactor.verificationCode }
    var hasSavedMac: Bool { interactor.hasSavedMac }
    var previousMacName: String? { interactor.previousMacName }
    var connectionFailureMessage: String? { interactor.connectionFailureMessage }
    var isCheckingNearbyMac: Bool { interactor.isCheckingNearbyMac }
    var liteAppSlots: [LiteAppSlot] { interactor.liteAppSlots }

    var errorMessage: String? {
        get { interactor.errorMessage }
        set { interactor.errorMessage = newValue }
    }

    var connectionDescription: String {
        switch connectionState {
        case .connecting, .pairing: "Mac へ接続しています。"
        case .failed: connectionFailureMessage
            ?? "Mac の MusicDeckHost を開き、表示された接続QRを読み取ってください。"
        default: "Mac の MusicDeckHost に表示された接続QRを読み取るだけで使えます。"
        }
    }

    var statusIcon: String {
        switch connectionState {
        case .connecting, .pairing: "arrow.triangle.2.circlepath"
        case .failed: "exclamationmark.triangle.fill"
        case .connected: "checkmark.circle.fill"
        case .disconnected: "bolt.slash"
        }
    }

    var statusColor: Color {
        switch connectionState {
        case .connecting, .pairing: .orange
        case .failed: .red
        case .connected: .green
        case .disconnected: .secondary
        }
    }

    func activate() {
        guard !disablesNetwork else { return }
        interactor.reconnectIfPossible()
    }

    func reconnect() { interactor.reconnect() }
    func connect(scanned code: String) -> Bool { interactor.connect(scanned: code) }
    func connectPreviousMac() { interactor.connectPreviousMac() }
    func disconnect() { interactor.disconnect() }
    func sendCommand(_ command: String, value: Double? = nil, text: String? = nil, target: String? = nil) {
        interactor.sendCommand(command, value: value, text: text, target: target)
    }
    func requestLiteAppSlots() { interactor.requestLiteAppSlots() }
    func openLiteLauncherCustomizer() { interactor.openLiteLauncherCustomizer() }

    static func preview() -> DeckPresenter {
        DeckPresenter(interactor: DeckInteractor.preview(), disablesNetwork: true)
    }
}
