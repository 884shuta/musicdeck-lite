import ServiceManagement

/// macOS のログイン項目登録を `SMAppService` 経由で切り替えます。
final class LaunchAtLoginManager {
    static let shared = LaunchAtLoginManager()
    /// 現在のアプリがログイン時起動に登録済みかを返します。
    var isEnabled: Bool { SMAppService.mainApp.status == .enabled }
    /// 設定画面のトグルから登録・解除を行います。失敗時は UI を止めないため握りつぶします。
    func setEnabled(_ enabled: Bool) {
        do { if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        catch {}
    }
}
