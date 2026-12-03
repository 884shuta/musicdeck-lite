import AppKit
import Foundation
import Combine
import OSLog
import ApplicationServices
@preconcurrency import MultipeerConnectivity
@preconcurrency import Network

extension HostInteractor {
    func markConnectionGuideSeen() {
        UserDefaults.standard.set(true, forKey: "hasSeenInitialConnectionGuide")
    }

    /// アクセシビリティと音楽アプリ操作の権限表示を最新化します。
    func refreshSystemPermissionStatus() {
        isAccessibilityPermissionGranted = AXIsProcessTrusted()
        bluetoothPermissionState = bluetoothHost.permissionState
        musicAutomationPermissionState = music.automationPermissionState

        // 設定変更後に残っていた古い権限エラーを表示し続けないようにします。
        if bluetoothPermissionState == .granted,
           lastErrorMessage?.contains("Bluetooth の使用が許可されていません") == true {
            lastErrorMessage = nil
        }
        if directListenerIsReady,
           lastErrorMessage?.contains("直接接続") == true {
            lastErrorMessage = nil
        }
    }

    /// 起動時に権限を確認し、接続設定の案内が必要か判定します。
    @discardableResult
    func refreshPermissionsAndCheckSetup() -> Bool {
        refreshSystemPermissionStatus()
        return requiresRequiredPermissionSetup
    }

    /// 接続とウィンドウ操作に必要な権限の案内を表示するか判定します。
    var requiresRequiredPermissionSetup: Bool {
        !isAccessibilityPermissionGranted
            || bluetoothPermissionState != .granted
            || (isAdvertising && !directListenerIsReady)
    }

    /// アクセシビリティ権限のシステム設定を開きます。
    func openAccessibilityPermissionSettings() {
        openSystemSettings(paths: [
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        ])
    }

    /// アクセシビリティ権限を明示的に再確認します。
    ///
    /// 一度拒否された権限をアプリから初期化することはできないため、macOS の案内を
    /// 表示したうえで、必要なら該当するシステム設定も開きます。
    func requestAccessibilityPermission() {
        guard !AXIsProcessTrusted() else {
            refreshSystemPermissionStatus()
            return
        }

        NSApp.activate(ignoringOtherApps: true)
        let options = [
            kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true
        ] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        openAccessibilityPermissionSettings()
        refreshSystemPermissionStatus()
    }

    /// Apple Music のオートメーション許可ダイアログを表示します。
    func requestMusicAutomationPermission() {
        NSApp.activate(ignoringOtherApps: true)
        music.requestAutomationPermission()
        refreshSystemPermissionStatus()
    }

    /// Apple Events のオートメーション権限を変更するシステム設定を開きます。
    func openAutomationPermissionSettings() {
        openSystemSettings(paths: [
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Automation",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
        ])
    }

    /// Bluetooth権限のシステム設定を開きます。
    func openBluetoothPermissionSettings() {
        openSystemSettings(paths: [
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Bluetooth",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"
        ])
    }

    /// TCP待受に必要なローカルネットワーク設定を開きます。
    func openTCPPermissionSettings() {
        openSystemSettings(paths: [
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_LocalNetwork",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork"
        ])
    }

    private func openSystemSettings(paths: [String]) {
        for path in paths {
            if let url = URL(string: path), NSWorkspace.shared.open(url) {
                break
            }
        }
    }

}
