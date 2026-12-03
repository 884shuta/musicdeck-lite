import SwiftUI

/// 依存関係を組み立てる唯一の入口。View 内で通信サービスを生成しません。
@MainActor
enum DeckModule {
    static func makeView(arguments: [String] = ProcessInfo.processInfo.arguments) -> ContentView {
        let interactor = arguments.contains("--ui-testing-preview")
            ? DeckInteractor.preview() : DeckInteractor()
        let presenter = DeckPresenter(
            interactor: interactor,
            disablesNetwork: arguments.contains("--ui-testing-disable-network")
        )
        return ContentView(presenter: presenter, router: DeckRouter()) {
            ScannerPresenter(interactor: interactor)
        }
    }
}
