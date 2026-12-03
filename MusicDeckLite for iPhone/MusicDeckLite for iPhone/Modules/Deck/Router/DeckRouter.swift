import Combine
import SwiftUI
import UIKit

/// シートの切替と iOS の画面表示方針を担当します。
@MainActor
final class DeckRouter: ObservableObject {
    @Published var showsSettings = false
    @Published var showsScanner = false
    private var scansAfterSettingsDismissal = false

    func scanFromSettings() {
        scansAfterSettingsDismissal = true
        showsSettings = false
    }

    func settingsDidDismiss() {
        guard scansAfterSettingsDismissal else { return }
        scansAfterSettingsDismissal = false
        showsScanner = true
    }

    func updateOrientation(
        locksToPortrait: Bool,
        standardizeDeckLandscape: Bool = false
    ) {
        InterfaceOrientationController.shared.update(
            locksToPortrait: locksToPortrait,
            standardizeDeckLandscape: standardizeDeckLandscape
        )
    }

    func keepScreenAwake(_ enabled: Bool) {
        UIApplication.shared.isIdleTimerDisabled = enabled
    }

}
