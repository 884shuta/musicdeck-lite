import AppKit
import ApplicationServices
import Foundation

/// アクセシビリティ許可が必要なことを接続画面に伝えます。
extension Notification.Name {
    static let musicDeckHostRequiredPermissionRequested = Notification.Name("MusicDeckHostRequiredPermissionRequested")
}

/// Lite からのアプリ起動とウィンドウ操作を実行します。
final class ButtonActionManager {
    private var lastAccessibilitySettingsOpenAt: Date?

    /// Lite の操作は、遅延する起動・全画面解除も終わってから完了を返します。
    func executeLiteCommand(_ command: String, target: String?, completion: @escaping (Bool) -> Void) {
        switch command {
        case "openApplication":
            guard let target, target.hasPrefix("/") else { completion(false); return }
            let url = URL(fileURLWithPath: target)
            guard url.pathExtension.caseInsensitiveCompare("app") == .orderedSame else {
                completion(false)
                return
            }
            openOrActivateApplication(at: url, completion: completion)
        case "window_fullscreen": _ = arrangeFrontWindow(.fullscreen, completion: completion)
        case "window_left_half": _ = arrangeFrontWindow(.leftHalf, completion: completion)
        case "window_right_half": _ = arrangeFrontWindow(.rightHalf, completion: completion)
        case "window_minimize": _ = minimizeFrontWindow(completion: completion)
        default: completion(false)
        }
    }

    /// 既に起動中ならウィンドウ復元・前面化、未起動なら起動後に同じ処理を行います。
    private func openOrActivateApplication(at appURL: URL, completion: ((Bool) -> Void)? = nil) {
        guard FileManager.default.fileExists(atPath: appURL.path) else { completion?(false); return }

        // 起動済みかどうかに関係なく Workspace に前面化・再オープンを依頼する。
        // 既存プロセスへ直接 activate() するだけだと、初回起動後の2回目以降に
        // macOSがアクティベーションを無視し、ウィンドウだけ復元される場合がある。
        // createsNewApplicationInstance=false により、起動済みアプリは既存プロセスを再利用する。
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: appURL, configuration: configuration) { [weak self] app, _ in
            guard let self else { completion?(false); return }
            DispatchQueue.main.async {
                if let app {
                    self.activateApplicationLikeDock(app, completion: completion)
                    return
                }

                // 起動要求自体は成功していても、既存プロセスが返らない場合のフォールバック。
                if let bundleIdentifier = Bundle(url: appURL)?.bundleIdentifier,
                   let runningApp = NSWorkspace.shared.runningApplications.first(where: {
                       $0.bundleIdentifier == bundleIdentifier && !$0.isTerminated
                   }) {
                    self.activateApplicationLikeDock(runningApp, completion: completion)
                } else {
                    completion?(false)
                }
            }
        }
    }

    /// Dockのアプリアイコンをクリックした場合と同じく、既存のウィンドウ状態を保ったまま前面化します。
    private func activateApplicationLikeDock(_ app: NSRunningApplication, completion: ((Bool) -> Void)? = nil) {
        app.unhide()
        let canControlWindows = ensureAccessibilityPermission(promptIfNeeded: false, notifyIfDenied: false)

        // 先に対象アプリをアクティベートしておかないと、別アプリが前面にいる状態で
        // 最小化解除したときに AXRaiseAction だけが成功し、実際の active application
        // は元のアプリのまま残ることがあります。Music が前面のまま ChatGPT の
        // ウィンドウだけ復元されるケースがこれに該当します。
        activateRunningApplication(app)
        if canControlWindows {
            restoreMinimizedWindows(for: app)
        }

        // 最小化解除は非同期に反映されることがあるため、復元後にも再度アクティベート
        // して対象ウィンドウを raise します。これにより、復元されたウィンドウと
        // active application の状態を揃えます。
        activateRunningApplication(app)
        if canControlWindows {
            _ = raiseApplicationWindow(for: app)
        }
        DispatchQueue.main.async { [weak self, app] in
            guard let self, !app.isTerminated else { return }
            self.activateRunningApplication(app)
            if canControlWindows {
                _ = self.raiseApplicationWindow(for: app)
            }
        }
        completion?(true)
    }

    /// 対象アプリの全ウィンドウを前面化します。
    private func activateRunningApplication(_ app: NSRunningApplication) {
        // MusicDeckHost はメニューバー常駐のアクセサリ扱いで動作するため、
        // `activateAllWindows` だけでは別アプリが前面のときにアクティベーションが
        // 無視されることがあります。特に別アプリがフルスクリーンの Space にいる
        // 場合は、他アプリを無視する指定を含めないと対象 Space へ切り替わりません。
        _ = app.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
    }

    /// アプリ起動直後はウィンドウ取得に時間がかかるため、数回リトライして現在画面へ通常最大化します。
    private func scheduleApplicationMaximize(
        for app: NSRunningApplication,
        targetFrame: WindowTargetFrame,
        attempt: Int = 0,
        completion: ((Bool) -> Void)? = nil
    ) {
        let delay = attempt == 0 ? 0.35 : 0.45
        // NSRunningApplication は OS のプロセスとは別のオブジェクトなので、
        // weak にするとプロセスが生存中でも遅延処理前に解放され得る。
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, app] in
            guard let self, !app.isTerminated else { completion?(false); return }
            // アプリの起動・前面化は既に成功しているため、補助的な最大化で設定画面は開かない。
            guard self.ensureAccessibilityPermission(promptIfNeeded: false, notifyIfDenied: false) else {
                app.unhide()
                self.activateRunningApplication(app)
                completion?(true)
                return
            }
            self.restoreMinimizedWindows(for: app)
            if let windowElement = self.existingWindowElement(for: app) {
                // 既存のフルスクリーンウィンドウは、そのSpaceへ移動するための
                // 対象でもあります。アプリ起動ボタンではフルスクリーンを解除せず、
                // アクティベーションだけ行ってmacOSにSpace切り替えを任せます。
                if !self.isWindowFullscreen(windowElement) {
                    self.maximizeWindow(windowElement, for: app, targetFrame: targetFrame)
                }
                app.unhide()
                self.raiseApplicationWindow(for: app)
                self.activateRunningApplication(app)
                completion?(true)
                return
            }

            if attempt == 1 {
                app.unhide()
                self.activateRunningApplication(app)
                self.requestNewApplicationWindow(for: app)
            }

            guard attempt < 5 else { completion?(true); return }
            self.scheduleApplicationMaximize(for: app, targetFrame: targetFrame, attempt: attempt + 1, completion: completion)
        }
    }

    /// URL 文字列を既定ブラウザやシステム設定 URL として開きます。
    /// Accessibility API で適用できるウィンドウ配置の種類です。
    private enum WindowArrangement {
        case fullscreen
        case leftHalf
        case rightHalf
    }

    /// アプリ起動ボタンを押した時点の表示先です。後続のアプリ前面化で NSScreen.main が変わる前に固定します。
    private struct WindowTargetFrame {
        let visibleFrame: CGRect
        let screenFrame: CGRect
    }

    /// マウスポインタがあるディスプレイを「今の画面」とし、取れない場合は main screen を使います。
    private func currentWindowTargetFrame() -> WindowTargetFrame {
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { screen in
            NSMouseInRect(mouseLocation, screen.frame, false)
        } ?? NSScreen.main ?? NSScreen.screens.first

        guard let screen else {
            return WindowTargetFrame(
                visibleFrame: CGRect(x: 0, y: 0, width: 1280, height: 800),
                screenFrame: CGRect(x: 0, y: 0, width: 1280, height: 800)
            )
        }

        return WindowTargetFrame(visibleFrame: screen.visibleFrame, screenFrame: screen.frame)
    }

    /// 対象アプリのウィンドウを現在画面へ移動し、メニューバー/Dock を避けた最大サイズにします。
    @discardableResult
    private func maximizeApplicationWindow(for app: NSRunningApplication, targetFrame: WindowTargetFrame) -> Bool {
        guard ensureAccessibilityPermission(promptIfNeeded: false, notifyIfDenied: false) else { return false }
        restoreMinimizedWindows(for: app)

        guard let windowElement = existingWindowElement(for: app) ?? focusedWindowElement(for: app) else {
            return false
        }

        let didMaximize = maximizeWindow(windowElement, for: app, targetFrame: targetFrame)
        app.unhide()
        raiseApplicationWindow(for: app)
        activateRunningApplication(app)
        return didMaximize
    }

    /// macOS のフルスクリーンではなく、通常ウィンドウのまま現在画面の可視領域いっぱいへ広げます。
    @discardableResult
    private func maximizeWindow(_ windowElement: AXUIElement, for app: NSRunningApplication, targetFrame: WindowTargetFrame) -> Bool {
        if isWindowFullscreen(windowElement),
           setWindowFullscreen(windowElement, enabled: false) {
            let pid = app.processIdentifier
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self,
                      let app = NSRunningApplication(processIdentifier: pid),
                      let windowElement = self.focusedWindowElement(for: app) else { return }
                self.maximizeWindow(windowElement, for: app, targetFrame: targetFrame)
            }
            return true
        }

        return setWindowFrame(targetFrame.visibleFrame, screenFrame: targetFrame.screenFrame, windowElement: windowElement)
    }

    private func runAppleScript(_ source: String) -> Bool {
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else {
            print("[MusicDeckHost][AppleScript] failed to compile script")
            return false
        }
        _ = script.executeAndReturnError(&error)
        if let error {
            let number = error[NSAppleScript.errorNumber] ?? "unknown"
            let message = error[NSAppleScript.errorMessage] ?? "unknown error"
            print("[MusicDeckHost][AppleScript] error=\(number) message=\(message)")
            return false
        }
        return true
    }

    /// 起動済みだがウィンドウがないアプリでは、可能なら File > New Window 相当を押します。
    private func requestNewApplicationWindow(for app: NSRunningApplication) {
        guard windowElements(for: app).isEmpty else { return }
        runAppleScript("""
        tell application "System Events"
            set targetProcesses to processes whose unix id is \(app.processIdentifier)
            if (count of targetProcesses) = 0 then return
            tell item 1 of targetProcesses
                set frontmost to true
                try
                    click menu item "New Window" of menu "File" of menu bar 1
                    return
                end try
                try
                    click menu item "新規ウインドウ" of menu "ファイル" of menu bar 1
                    return
                end try
                try
                    click menu item "新規ウィンドウ" of menu "ファイル" of menu bar 1
                    return
                end try
            end tell
        end tell
        """)
    }

    /// 前面アプリのフォーカスウィンドウに配置を適用します。
    private func arrangeFrontWindow(_ arrangement: WindowArrangement, completion: ((Bool) -> Void)? = nil) -> Bool {
        guard ensureAccessibilityPermission() else { completion?(false); return false }
        guard let frontmost = NSWorkspace.shared.frontmostApplication,
              let windowElement = focusedWindowElement(for: frontmost) else {
            completion?(false)
            return false
        }

        return arrangeWindow(arrangement, for: frontmost, windowElement: windowElement, completion: completion)
    }

    /// 特定アプリのフォーカスウィンドウへ配置を適用します。
    @discardableResult
    private func arrangeWindow(_ arrangement: WindowArrangement, for app: NSRunningApplication) -> Bool {
        guard ensureAccessibilityPermission() else { return false }
        guard let windowElement = focusedWindowElement(for: app) else {
            return false
        }
        return arrangeWindow(arrangement, for: app, windowElement: windowElement)
    }

    /// 全画面状態を解除する必要がある場合は、解除後に少し待ってから通常配置を適用します。
    @discardableResult
    private func arrangeWindow(_ arrangement: WindowArrangement, for app: NSRunningApplication, windowElement: AXUIElement, completion: ((Bool) -> Void)? = nil) -> Bool {
        if arrangement == .fullscreen {
            if isWindowFullscreen(windowElement) {
                // すでにネイティブフルスクリーンの場合、フルスクリーンを解除して画面全体（通常最大化）に配置する
                if setWindowFullscreen(windowElement, enabled: false) {
                    let pid = app.processIdentifier
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
                        self?.retryWindowArrangement(.fullscreen, processIdentifier: pid, attempt: 0, completion: completion)
                    }
                    return true
                }
            } else {
                // まだフルスクリーンではない場合、ネイティブフルスクリーンにする
                if setWindowFullscreen(windowElement, enabled: true) {
                    completion?(true)
                    return true
                }
            }
        }

        if isWindowFullscreen(windowElement), setWindowFullscreen(windowElement, enabled: false) {
            let pid = app.processIdentifier
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
                self?.retryWindowArrangement(arrangement, processIdentifier: pid, attempt: 0, completion: completion)
            }
            return true
        }

        let success = applyWindowArrangement(arrangement, windowElement: windowElement)
        if success {
            completion?(true)
            return true
        }

        // macOSのAXウィンドウ要素は、前面化直後やPreviewの書類切替直後に
        // 一時的に古くなることがあるため、要素を再取得して再試行します。
        retryWindowArrangement(
            arrangement,
            processIdentifier: app.processIdentifier,
            attempt: 0,
            completion: completion
        )
        return completion == nil ? false : true
    }

    /// ウィンドウ要素を再取得し、前面化後のAX状態で配置を再試行します。
    private func retryWindowArrangement(
        _ arrangement: WindowArrangement,
        processIdentifier: pid_t,
        attempt: Int,
        completion: ((Bool) -> Void)?
    ) {
        let maxAttempts = 3
        guard attempt < maxAttempts,
              let app = NSRunningApplication(processIdentifier: processIdentifier),
              !app.isTerminated else {
            completion?(false)
            return
        }

        let delay = 0.25 + Double(attempt) * 0.25
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { completion?(false); return }
            app.unhide()
            self.activateRunningApplication(app)
            guard let windowElement = self.focusedWindowElement(for: app),
                  self.applyWindowArrangement(arrangement, windowElement: windowElement) else {
                self.retryWindowArrangement(
                    arrangement,
                    processIdentifier: processIdentifier,
                    attempt: attempt + 1,
                    completion: completion
                )
                return
            }
            completion?(true)
        }
    }

    /// NSScreen の座標から Accessibility API の座標へ変換する前段の矩形を作ります。
    @discardableResult
    private func applyWindowArrangement(_ arrangement: WindowArrangement, processIdentifier: pid_t) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: processIdentifier),
              let windowElement = focusedWindowElement(for: app) else {
            logWindowControl("failed to resolve window after fullscreen transition pid=\(processIdentifier)")
            return false
        }
        return applyWindowArrangement(arrangement, windowElement: windowElement)
    }

    /// NSScreen の座標から Accessibility API の座標へ変換する前段の矩形を作ります。
    private func applyWindowArrangement(_ arrangement: WindowArrangement, windowElement: AXUIElement) -> Bool {
        guard let screen = NSScreen.main else { return false }

        let visibleFrame = screen.visibleFrame
        let screenFrame = screen.frame
        let rect: CGRect

        switch arrangement {
        case .fullscreen:
            rect = visibleFrame
        case .leftHalf:
            rect = CGRect(x: visibleFrame.minX, y: visibleFrame.minY, width: visibleFrame.width / 2, height: visibleFrame.height)
        case .rightHalf:
            rect = CGRect(x: visibleFrame.midX, y: visibleFrame.minY, width: visibleFrame.width / 2, height: visibleFrame.height)
        }

        return setWindowFrame(rect, screenFrame: screenFrame, windowElement: windowElement)
    }

    /// Accessibility API は左上基準なので、AppKit の下基準座標を変換してから設定します。
    private func setWindowFrame(_ rect: CGRect, screenFrame: CGRect, windowElement: AXUIElement) -> Bool {
        let axRect = CGRect(
            x: rect.minX,
            y: screenFrame.maxY - rect.maxY,
            width: rect.width,
            height: rect.height
        )
        var origin = axRect.origin
        var size = axRect.size
        guard let positionValue = AXValueCreate(.cgPoint, &origin),
              let sizeValue = AXValueCreate(.cgSize, &size) else { return false }
        let positionResult = AXUIElementSetAttributeValue(windowElement, kAXPositionAttribute as CFString, positionValue)
        let sizeResult = AXUIElementSetAttributeValue(windowElement, kAXSizeAttribute as CFString, sizeValue)
        if positionResult != .success || sizeResult != .success {
            logWindowControl("set frame failed position=\(positionResult.rawValue) size=\(sizeResult.rawValue) rect=\(axRect)")
            return false
        }
        return true
    }

    /// 最小化済みウィンドウの復元も含め、操作対象のウィンドウ要素を探します。
    private func focusedWindowElement(for app: NSRunningApplication) -> AXUIElement? {
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        var windowRef: CFTypeRef?
        let windowResult = AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &windowRef)
        if windowResult == .success, let focusedWindow = axElement(from: windowRef) {
            return focusedWindow
        }

        if let mainWindow = mainWindowElement(for: app) {
            return mainWindow
        }

        restoreMinimizedWindows(for: app)
        raiseApplicationWindow(for: app)
        activateRunningApplication(app)

        windowRef = nil
        let restoredWindowResult = AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &windowRef)
        if restoredWindowResult == .success, let focusedWindow = axElement(from: windowRef) {
            return focusedWindow
        }

        if let mainWindow = mainWindowElement(for: app) {
            return mainWindow
        }

        return windowElements(for: app).first
    }

    /// アプリを前面化する前に、既存の通常ウィンドウ候補を探します。
    private func existingWindowElement(for app: NSRunningApplication) -> AXUIElement? {
        if let mainWindow = mainWindowElement(for: app) {
            return mainWindow
        }

        let windows = windowElements(for: app)
        return windows.first(where: { !isWindowMinimized($0) }) ?? windows.first
    }

    /// メインまたは先頭ウィンドウを raise し、別 Space 上の既存ページへ切り替わりやすくします。
    @discardableResult
    private func raiseApplicationWindow(for app: NSRunningApplication) -> Bool {
        let windows = windowElements(for: app)
        let candidates = [mainWindowElement(for: app)].compactMap { $0 } + windows

        for windowElement in candidates where !isWindowMinimized(windowElement) {
            let mainResult = AXUIElementSetAttributeValue(windowElement, kAXMainAttribute as CFString, kCFBooleanTrue)
            let focusedResult = AXUIElementSetAttributeValue(windowElement, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            let raiseResult = AXUIElementPerformAction(windowElement, kAXRaiseAction as CFString)
            if mainResult == .success || focusedResult == .success || raiseResult == .success {
                return true
            }
        }

        return false
    }

    /// AXFocusedWindow が取れないアプリでは AXMainWindow を次善の対象にします。
    private func mainWindowElement(for app: NSRunningApplication) -> AXUIElement? {
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        var windowRef: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(appElement, kAXMainWindowAttribute as CFString, &windowRef)
        guard result == .success else { return nil }
        return axElement(from: windowRef)
    }

    /// macOS の AXFullScreen 属性から全画面状態を読み取ります。
    private func isWindowFullscreen(_ windowElement: AXUIElement) -> Bool {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(windowElement, "AXFullScreen" as CFString, &value)
        guard result == .success, let value else { return false }
        return (value as? NSNumber)?.boolValue ?? false
    }

    /// AXFullScreen 属性を書き換え、通常配置へ戻す前処理にも使います。
    @discardableResult
    private func setWindowFullscreen(_ windowElement: AXUIElement, enabled: Bool) -> Bool {
        AXUIElementSetAttributeValue(windowElement, "AXFullScreen" as CFString, enabled ? kCFBooleanTrue : kCFBooleanFalse) == .success
    }

    /// 最小化されているウィンドウを戻し、最初のウィンドウを前面に上げます。
    @discardableResult
    private func restoreMinimizedWindows(for app: NSRunningApplication) -> Bool {
        let windows = windowElements(for: app)
        var restoredAnyWindow = false

        for windowElement in windows where isWindowMinimized(windowElement) {
            let result = AXUIElementSetAttributeValue(windowElement, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            restoredAnyWindow = restoredAnyWindow || result == .success
        }

        let preferredWindow = mainWindowElement(for: app)
            ?? windows.first(where: { !isWindowMinimized($0) })
            ?? windows.first
        if let preferredWindow {
            AXUIElementPerformAction(preferredWindow, kAXRaiseAction as CFString)
        }

        return restoredAnyWindow
    }

    /// アプリ配下のウィンドウ AX 要素を列挙します。
    private func windowElements(for app: NSRunningApplication) -> [AXUIElement] {
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        var windowsRef: CFTypeRef?
        let windowsResult = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef)
        guard windowsResult == .success,
              let windows = windowsRef as? [AXUIElement] else {
            return []
        }
        return windows
    }

    /// Dock にしまわれているかどうかを AXMinimized 属性で確認します。
    private func isWindowMinimized(_ windowElement: AXUIElement) -> Bool {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(windowElement, kAXMinimizedAttribute as CFString, &value)
        guard result == .success, let value else { return false }
        return (value as? NSNumber)?.boolValue ?? false
    }

    /// 前面ウィンドウを最小化します。全画面中は先に全画面解除を待ちます。
    private func minimizeFrontWindow(completion: ((Bool) -> Void)? = nil) -> Bool {
        guard ensureAccessibilityPermission() else { completion?(false); return false }
        guard let frontmost = NSWorkspace.shared.frontmostApplication,
              let windowElement = focusedWindowElement(for: frontmost) else {
            completion?(false)
            return false
        }

        if isWindowFullscreen(windowElement),
           setWindowFullscreen(windowElement, enabled: false) {
            let pid = frontmost.processIdentifier
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                let success = self?.minimizeFrontWindow(processIdentifier: pid) ?? false
                completion?(success)
            }
            return true
        }

        let success = minimize(windowElement)
        if success {
            completion?(true)
            return true
        }

        retryMinimizeWindow(processIdentifier: frontmost.processIdentifier, attempt: 0, completion: completion)
        return completion == nil ? false : true
    }

    /// PreviewなどでAXMinimizedの操作が一時的に拒否された場合に、要素を再取得して再試行します。
    private func retryMinimizeWindow(
        processIdentifier: pid_t,
        attempt: Int,
        completion: ((Bool) -> Void)?
    ) {
        let maxAttempts = 3
        guard attempt < maxAttempts,
              let app = NSRunningApplication(processIdentifier: processIdentifier),
              !app.isTerminated else {
            completion?(false)
            return
        }

        let delay = 0.25 + Double(attempt) * 0.25
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { completion?(false); return }
            app.unhide()
            self.activateRunningApplication(app)
            guard let windowElement = self.focusedWindowElement(for: app),
                  self.minimize(windowElement) else {
                self.retryMinimizeWindow(
                    processIdentifier: processIdentifier,
                    attempt: attempt + 1,
                    completion: completion
                )
                return
            }
            completion?(true)
        }
    }

    /// 全画面解除後など、プロセス ID だけが残っている状況で再度ウィンドウを探します。
    @discardableResult
    private func minimizeFrontWindow(processIdentifier: pid_t) -> Bool {
        guard ensureAccessibilityPermission(promptIfNeeded: false, notifyIfDenied: false) else { return false }
        let appElement = AXUIElementCreateApplication(processIdentifier)
        var windowRef: CFTypeRef?
        let windowResult = AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &windowRef)
        if windowResult == .success,
           let windowElement = axElement(from: windowRef) {
            return minimize(windowElement)
        }

        var windowsRef: CFTypeRef?
        let windowsResult = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef)
        guard windowsResult == .success,
              let windows = windowsRef as? [AXUIElement],
              let firstWindow = windows.first else { return false }
        return minimize(firstWindow)
    }

    /// AXMinimized が使えない場合は最小化ボタンを押す処理にフォールバックします。
    private func minimize(_ windowElement: AXUIElement) -> Bool {
        if AXUIElementSetAttributeValue(windowElement, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success {
            return true
        }

        var buttonRef: CFTypeRef?
        let buttonResult = AXUIElementCopyAttributeValue(windowElement, kAXMinimizeButtonAttribute as CFString, &buttonRef)
        guard buttonResult == .success,
              let button = axElement(from: buttonRef) else { return false }
        return AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
    }

    /// CFTypeRef が本当に AXUIElement かを確認してから Swift 型へ橋渡しします。
    private func axElement(from value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    /// 他アプリのウィンドウ配置・復元には Accessibility 権限が必要です。
    private func ensureAccessibilityPermission(promptIfNeeded: Bool = true, notifyIfDenied: Bool = true) -> Bool {
        if AXIsProcessTrusted() {
            return true
        }

        let options = [
            kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: promptIfNeeded
        ] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        guard trusted else {
            if promptIfNeeded || notifyIfDenied {
                logWindowControl(
                    "accessibility not trusted prompt=\(promptIfNeeded) bundleId=\(Bundle.main.bundleIdentifier ?? "nil") path=\(Bundle.main.bundleURL.path)"
                )
            }
            NotificationCenter.default.post(
                name: .musicDeckHostRequiredPermissionRequested,
                object: nil,
                userInfo: ["kind": "accessibility"]
            )
            if promptIfNeeded {
                openAccessibilityPrivacySettingsIfNeeded()
            }
            return false
        }
        return true
    }

    private func openAccessibilityPrivacySettingsIfNeeded() {
        let now = Date()
        if let lastAccessibilitySettingsOpenAt,
           now.timeIntervalSince(lastAccessibilitySettingsOpenAt) < 3 {
            return
        }
        lastAccessibilitySettingsOpenAt = now
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    private func logWindowControl(_ message: String) {
        print("[MusicDeckHost][WindowControl] \(message)")
    }

    /// AppleScript 文字列へ埋め込むためにバックスラッシュと引用符をエスケープします。
    private func appleScriptEscaped(_ string: String) -> String {
        string
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
