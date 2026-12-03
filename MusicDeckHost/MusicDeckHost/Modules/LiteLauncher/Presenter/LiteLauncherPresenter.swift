import AppKit
import SwiftUI
import Combine
import Foundation
import MultipeerConnectivity

/// 画面の表示判断と操作を担当する Presenter。共有 Interactor の変更を SwiftUI に通知します。
@MainActor
final class LiteLauncherPresenter: ObservableObject {
    private let interactor: any LiteLauncherInteracting
    private let router: any ApplicationPicking
    private var observation: AnyCancellable?

    init(interactor: any LiteLauncherInteracting, router: (any ApplicationPicking)? = nil) {
        self.router = router ?? ApplicationPickerRouter()
        self.interactor = interactor
        observation = interactor.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    var liteAppSlots: [LiteAppSlot] { interactor.liteAppSlots }
    func chooseLiteApplication(for slot: Int, appURL: URL) {
        interactor.chooseLiteApplication(for: slot, appURL: appURL)
    }
    func clearLiteApplication(slot: Int) {
        interactor.clearLiteApplication(slot: slot)
    }
    func chooseApplication(for slot: Int) {
        guard let url = router.chooseApplication(
            title: "Liteのスロット \(slot + 1) に追加するアプリを選択", prompt: "選択"
        ) else { return }
        interactor.chooseLiteApplication(for: slot, appURL: url)
    }
}
