import AppKit

/// 強制アップデート時に表示する単一ウィンドウを AppKit 側から扱います。

/// 他アプリの全画面 Space でも編集画面を表示し、画面の作業領域いっぱいに広げます。

/// カスタマイザーウィンドウを AppKit 側から確実に前面へ出します。

/// Lite専用の固定アプリ起動枠編集ウィンドウを、全画面で前面表示します。
enum LiteLauncherCustomizerWindow {
    static let windowID = "lite-launcher-customizer"
    static let windowTitle = "Lite アプリ起動ボタン"
    static let windowIdentifier = NSUserInterfaceItemIdentifier("MusicDeckHost.LiteLauncherCustomizer")
    private static var cleanupObservers: [ObjectIdentifier: NSObjectProtocol] = [:]

    static func requestWhenReady(in application: NSApplication = .shared, attempt: Int = 0) {
        if let window = application.windows.first(where: {
            $0.identifier == windowIdentifier || $0.title == windowTitle
        }) {
            present(window)
            return
        }

        guard attempt < 12 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            requestWhenReady(in: application, attempt: attempt + 1)
        }
    }

    private static func present(_ window: NSWindow) {
        window.identifier = windowIdentifier
        window.styleMask.insert(.resizable)
        if !window.styleMask.contains(.fullScreen) {
            var behavior = window.collectionBehavior
            behavior.subtract([.canJoinAllSpaces, .canJoinAllApplications, .auxiliary, .fullScreenAuxiliary, .fullScreenNone])
            behavior.formUnion([.moveToActiveSpace, .fullScreenPrimary])
            window.collectionBehavior = behavior
        }
        window.deminiaturize(nil)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        // すでに全画面なら維持し、再度の編集要求で全画面を解除しないようにします。
        if !window.styleMask.contains(.fullScreen) {
            window.toggleFullScreen(nil)
        }
        registerCleanupObserver(for: window)
    }

    private static func registerCleanupObserver(for window: NSWindow) {
        let windowID = ObjectIdentifier(window)
        guard cleanupObservers[windowID] == nil else { return }

        let observer = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { _ in
            if let observer = cleanupObservers.removeValue(forKey: windowID) {
                NotificationCenter.default.removeObserver(observer)
            }
            NSApp.returnToAccessoryIfNoVisibleWindows()
        }
        cleanupObservers[windowID] = observer
    }
}

/// 接続設定ウィンドウを、サイズや全画面状態を変更せずに前面表示します。
enum ConnectionSettingsWindow {
    static let windowID = "connection-settings"
    static let windowIdentifier = NSUserInterfaceItemIdentifier("MusicDeckHost.ConnectionSettings")
    private static var cleanupObservers: [ObjectIdentifier: NSObjectProtocol] = [:]

    static func requestWhenReady(in application: NSApplication = .shared, attempt: Int = 0) {
        if let window = application.windows.first(where: { $0.identifier == windowIdentifier || $0.title == "MusicDeckに接続" }) {
            present(window)
            return
        }

        guard attempt < 12 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            requestWhenReady(in: application, attempt: attempt + 1)
        }
    }

    private static func present(_ window: NSWindow) {
        NSApp.prepareForConnectionSettingsPresentation()
        window.identifier = windowIdentifier
        window.styleMask.insert(.resizable)
        window.deminiaturize(nil)
        window.makeKeyAndOrderFront(nil)
        registerCleanupObserver(for: window)
    }

    private static func registerCleanupObserver(for window: NSWindow) {
        let windowID = ObjectIdentifier(window)
        guard cleanupObservers[windowID] == nil else { return }

        let observer = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { _ in
            if let observer = cleanupObservers.removeValue(forKey: windowID) {
                NotificationCenter.default.removeObserver(observer)
            }
            NSApp.setActivationPolicy(.accessory)
        }
        cleanupObservers[windowID] = observer
    }
}

extension NSApplication {
    /// macOS 13 以降の SwiftUI Window ID を AppKit 側から開くための互換ヘルパーです。
    func openWindow(id: String) {
        if #available(macOS 13.0, *) {
            sendAction(Selector(("openWindow:")), to: nil, from: id)
        }
    }

    /// 接続画面を Dock/アプリ切替のアイコン付きで表示できる状態にします。
    func prepareForConnectionSettingsPresentation() {
        setActivationPolicy(.regular)
        activate(ignoringOtherApps: true)
    }

    /// カスタマイザー画面を Dock/アプリ切替のアイコン付きで表示できる状態にします。
    func prepareForCustomizerPresentation() {
        setActivationPolicy(.regular)
        // 前面化は、生成したウィンドウの Space 設定が完了してから行います。
    }

    /// 接続設定画面を通常のウィンドウとして前面表示します。
    func presentConnectionSettingsWindow() {
        prepareForConnectionSettingsPresentation()
        openWindow(id: ConnectionSettingsWindow.windowID)
        ConnectionSettingsWindow.requestWhenReady(in: self)
    }

    /// 表示中の通常ウィンドウがなくなったら、メニューバー常駐の見た目へ戻します。
    func returnToAccessoryIfNoVisibleWindows() {
        DispatchQueue.main.async {
            let hasVisibleWindow = self.windows.contains { $0.isVisible && !$0.isMiniaturized }
            if !hasVisibleWindow {
                self.setActivationPolicy(.accessory)
            }
        }
    }
}
