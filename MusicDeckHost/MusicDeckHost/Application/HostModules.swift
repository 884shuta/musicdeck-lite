import SwiftUI

/// アプリ全体で接続セッションを一つだけ共有し、画面ごとの Presenter を組み立てます。
@MainActor
enum HostModules {
    static func applicationPresenter() -> HostApplicationPresenter {
        HostApplicationPresenter(interactor: HostInteractor.shared)
    }

    static func settings() -> SettingsView {
        SettingsView(
            presenter: ConnectionSettingsPresenter(interactor: HostInteractor.shared)
        )
    }

    static func liteLauncher() -> LiteLauncherCustomizerView {
        LiteLauncherCustomizerView(presenter: LiteLauncherPresenter(interactor: HostInteractor.shared))
    }
}
