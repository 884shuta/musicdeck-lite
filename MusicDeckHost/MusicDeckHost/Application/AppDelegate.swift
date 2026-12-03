import AppKit

/// メニューバー常駐アプリとしての起動直後の振る舞いをまとめます。
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// 初回起動時だけ接続案内を出すための UserDefaults キーです。
    private let hasSeenInitialConnectionGuideKey = "hasSeenInitialConnectionGuide"
    private var hasStartedAppRuntime = false

    /// Dock に常駐させず、起動時に接続待機を開始します。
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        guard !isRunningUnitTests else { return }
        startAppRuntimeIfNeeded()
    }

    /// 設定・カスタマイズ画面を閉じてもメニューバー常駐は継続します。
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        HostInteractor.shared.stopAdvertising()
    }

    private func startAppRuntimeIfNeeded() {
        guard !hasStartedAppRuntime else { return }
        hasStartedAppRuntime = true
        HostInteractor.shared.startAdvertising()
        openSettingsOnFirstLaunch()
    }

    private var isRunningUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    /// 初回だけ設定画面を開き、接続 QR を見つけやすくします。
    private func openSettingsOnFirstLaunch() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            let needsPermissionSetup = HostInteractor.shared.refreshPermissionsAndCheckSetup()
            let hasSeenGuide = UserDefaults.standard.bool(forKey: self.hasSeenInitialConnectionGuideKey)
            guard !hasSeenGuide || needsPermissionSetup else { return }
            HostInteractor.shared.requestConnectionSettingsWindow()
        }
    }
}
