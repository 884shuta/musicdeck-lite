//
//  MusicDeckLite_for_iPhoneApp.swift
//  MusicDeckLite for iPhone
//
//  Created by 林修多 on 2026/07/26.
//

import SwiftUI
import UIKit
import CoreMotion

@main
struct MusicDeckLite_for_iPhoneApp: App {
    @UIApplicationDelegateAdaptor(MusicDeckLiteAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            DeckModule.makeView()
        }
    }
}

@MainActor
final class MusicDeckLiteAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        InterfaceOrientationController.shared.supportedOrientations
    }
}

/// 画面の状態に合わせて、アプリ全体で許可する向きを切り替える。
@MainActor
final class InterfaceOrientationController {
    static let shared = InterfaceOrientationController()

    private(set) var supportedOrientations: UIInterfaceOrientationMask = .portrait
    private let motionManager = CMMotionManager()

    private init() {}

    func update(locksToPortrait: Bool, standardizeDeckLandscape: Bool = false) {
        let orientations: UIInterfaceOrientationMask
        if locksToPortrait {
            stopAccelerometerUpdates()
            orientations = .portrait
        } else if standardizeDeckLandscape {
            // `.landscape` は左右どちらも許可するため、iOS の画面回転ロック中は
            // システムが現在の端末の置き方と反対側を選ぶことがある。
            // Deckへ切り替える瞬間の物理向きに対応する片側だけを明示する。
            startAccelerometerUpdates()
            orientations = Self.landscapeMask(for: Self.currentDeviceOrientation())
        } else {
            stopAccelerometerUpdates()
            orientations = .all
        }
        guard supportedOrientations != orientations else { return }

        supportedOrientations = orientations

        for case let windowScene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in windowScene.windows {
                window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
            windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: orientations))
        }
    }

    private func startAccelerometerUpdates() {
        guard motionManager.isAccelerometerAvailable,
              !motionManager.isAccelerometerActive else { return }

        motionManager.accelerometerUpdateInterval = 0.1
        motionManager.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
            guard let x = data?.acceleration.x else { return }
            self?.updateLandscapeOrientation(forAccelerometerX: x)
        }
    }

    private func stopAccelerometerUpdates() {
        guard motionManager.isAccelerometerActive else { return }
        motionManager.stopAccelerometerUpdates()
    }

    private func updateLandscapeOrientation(forAccelerometerX x: Double) {
        // 端末を横向きに置いたとき、Xの正負で左右の辺の上下を判定する。
        // 0付近は机上などで値が揺れるため、現在の向きを維持する。
        guard abs(x) > 0.15 else { return }

        let orientation: UIInterfaceOrientationMask = x > 0
            ? .landscapeLeft
            : .landscapeRight
        guard supportedOrientations != orientation else { return }

        supportedOrientations = orientation
        for case let windowScene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in windowScene.windows {
                window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
            windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: orientation))
        }
    }

    private static func currentDeviceOrientation() -> UIDeviceOrientation {
        let deviceOrientation = UIDevice.current.orientation
        switch deviceOrientation {
        case .landscapeLeft, .landscapeRight:
            return deviceOrientation
        default:
            // 設定画面からDeckへ戻る直後など、物理向きがまだ未確定なら
            // 現在のInterface Orientationを維持する。
            let sceneOrientation = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }?
                .effectiveGeometry.interfaceOrientation

            switch sceneOrientation {
            case .landscapeLeft: return .landscapeRight
            case .landscapeRight: return .landscapeLeft
            default: return .landscapeLeft
            }
        }
    }

    private static func landscapeMask(for deviceOrientation: UIDeviceOrientation) -> UIInterfaceOrientationMask {
        // UIDeviceOrientation と UIInterfaceOrientation は左右が逆。
        switch deviceOrientation {
        case .landscapeLeft: return .landscapeRight
        case .landscapeRight: return .landscapeLeft
        default: return .landscapeRight
        }
    }
}
