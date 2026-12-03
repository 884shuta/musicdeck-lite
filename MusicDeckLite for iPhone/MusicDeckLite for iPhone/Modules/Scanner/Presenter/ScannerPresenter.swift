import Combine
import Foundation

/// QR読み取りの重複抑止、接続失敗からの復帰、カメラ設定から戻った際の再試行を管理します。
@MainActor
final class ScannerPresenter: ObservableObject {
    @Published var scannerFailure: QRScannerFailure?
    @Published private(set) var scannerGeneration = 0
    @Published private(set) var isProcessingCode = false
    @Published private(set) var shouldDismiss = false
    private let interactor: any DeckInteracting
    private var observation: AnyCancellable?

    init(interactor: any DeckInteracting) {
        self.interactor = interactor
        observation = interactor.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    var connectionState: LiteConnectionState { interactor.connectionState }
    var verificationCode: String? { interactor.verificationCode }
    var connectionDiagnostics: [String] { interactor.connectionDiagnostics }
    var isCheckingNearbyMac: Bool { interactor.isCheckingNearbyMac }

    func scan(_ code: String) {
        guard !isProcessingCode else { return }
        scannerFailure = nil
        if interactor.connect(scanned: code) {
            isProcessingCode = true
        } else {
            scannerFailure = QRScannerFailure(
                message: interactor.errorMessage ?? "MusicDeckの接続QRを読み取ってください。",
                canOpenSettings: false
            )
            interactor.errorMessage = nil
            restartScanner()
        }
    }

    func connectionChanged(_ state: LiteConnectionState) {
        guard isProcessingCode else { return }
        switch state {
        case .connected:
            shouldDismiss = true
        case .failed:
            scannerFailure = QRScannerFailure(
                message: interactor.connectionFailureMessage ?? interactor.errorMessage
                    ?? "接続できませんでした。MacのQRを表示し直して、もう一度読み取ってください。",
                canOpenSettings: false
            )
            interactor.errorMessage = nil
            restartScanner()
        case .disconnected, .connecting, .pairing:
            break
        }
    }

    func becameActive() {
        guard scannerFailure?.canOpenSettings == true else { return }
        scannerFailure = nil
        restartScanner()
    }

    private func restartScanner() {
        isProcessingCode = false
        scannerGeneration += 1
    }
}
