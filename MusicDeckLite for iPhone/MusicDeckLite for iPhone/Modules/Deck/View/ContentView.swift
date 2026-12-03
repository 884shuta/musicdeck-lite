//
//  ContentView.swift
//  MusicDeckLite for iPhone
//
//  Fixed-layout remote deck built on the MusicDeckRemote connection protocol.
//

import SwiftUI
import UIKit

struct ContentView: View {
    private struct OrientationPolicy: Equatable {
        let locksToPortrait: Bool
        let standardizeDeckLandscape: Bool
    }

    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var presenter: DeckPresenter
    @StateObject private var router: DeckRouter
    @State private var connectionSucceeded = false
    @State private var connectionFailed = false
    @AppStorage("MusicDeckLite.macSetup.completed") private var macSetupCompleted = false
    @AppStorage("MusicDeckLite.background.mode") private var backgroundModeRawValue = LiteDeckBackgroundMode.artwork.rawValue
    @AppStorage("MusicDeckLite.background.solidColor") private var solidBackgroundColorHex = "#F2F3F5"
    @AppStorage("MusicDeckLite.design.standardizeDeckLandscape") private var standardizeDeckLandscape = false

    private let scannerFactory: () -> ScannerPresenter

    init(presenter: DeckPresenter, router: DeckRouter, scannerFactory: @escaping () -> ScannerPresenter) {
        self.scannerFactory = scannerFactory
        _presenter = StateObject(wrappedValue: presenter)
        _router = StateObject(wrappedValue: router)
    }

    private var backgroundMode: LiteDeckBackgroundMode {
        LiteDeckBackgroundMode(rawValue: backgroundModeRawValue) ?? .artwork
    }


    /// 現在の画面状態から、アプリ全体の向き方針を決める。
    private var orientationPolicy: OrientationPolicy {
        let showsDeckScreen = macSetupCompleted &&
            presenter.connectionState.isConnected &&
            !router.showsSettings &&
            !router.showsScanner

        return OrientationPolicy(
            locksToPortrait: !showsDeckScreen,
            standardizeDeckLandscape: standardizeDeckLandscape &&
                !router.showsSettings &&
                !router.showsScanner
        )
    }

    var body: some View {
        ZStack {
            if presenter.connectionState.isConnected {
                DeckBackground(
                    artworkBase64: presenter.trackInfo.artworkBase64,
                    mode: backgroundMode,
                    solidColor: Color(liteBackgroundHex: solidBackgroundColorHex)
                )

                DeckStyledView(
                    presenter: presenter,
                    appSlots: presenter.liteAppSlots,
                    contentColorScheme: backgroundMode.contentColorScheme(
                        solidColorHex: solidBackgroundColorHex
                    ),
                    onSettings: { router.showsSettings = true }
                )
            } else if !macSetupCompleted {
                MacSetupView { macSetupCompleted = true }
            } else {
                LiteAppearance.canvas.ignoresSafeArea()
                ConnectionView(
                    presenter: presenter,
                    showsScanner: $router.showsScanner,
                    onShowMacSetup: { macSetupCompleted = false },
                    onSettings: { router.showsSettings = true },
                    onReset: resetApp
                )
            }
        }
        .tint(LiteAppearance.accent)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .fullScreenCover(isPresented: $router.showsSettings, onDismiss: router.settingsDidDismiss) {
            LiteSettingsView(
                presenter: presenter,
                backgroundModeRawValue: $backgroundModeRawValue,
                solidBackgroundColorHex: $solidBackgroundColorHex,
                standardizeDeckLandscape: $standardizeDeckLandscape
            )
        }
        .fullScreenCover(isPresented: $router.showsScanner) {
            QRConnectionScanner(presenter: scannerFactory())
        }
        .alert(
            "MusicDeck Lite",
            isPresented: Binding(
                get: { presenter.errorMessage != nil },
                set: { if !$0 { presenter.errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { presenter.errorMessage = nil }
                .accessibilityLabel("OK")
        } message: {
            Text(presenter.errorMessage ?? "")
        }
        .task { presenter.activate() }
        .onAppear {
            updateInterfaceOrientation(using: orientationPolicy)
        }
        .onChange(of: orientationPolicy) { _, policy in
            updateInterfaceOrientation(using: policy)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                presenter.activate()
            }
        }
        .onChange(of: presenter.connectionState) { _, state in
            router.keepScreenAwake(state.isConnected)
            if state == .connected {
                connectionSucceeded.toggle()
            } else if state == .failed {
                connectionFailed.toggle()
            }
        }
        .sensoryFeedback(.success, trigger: connectionSucceeded)
        .sensoryFeedback(.error, trigger: connectionFailed)
        .onDisappear {
            router.keepScreenAwake(false)
        }
    }

    private func resetApp() {
        presenter.disconnect()
        presenter.errorMessage = nil
        router.showsScanner = false
        router.showsSettings = false
        router.keepScreenAwake(false)
        LiteAppReset.reset()
        macSetupCompleted = false
        backgroundModeRawValue = LiteDeckBackgroundMode.artwork.rawValue
        solidBackgroundColorHex = "#F2F3F5"
        standardizeDeckLandscape = false
    }

    private func updateInterfaceOrientation(using policy: OrientationPolicy) {
        router.updateOrientation(
            locksToPortrait: policy.locksToPortrait,
            standardizeDeckLandscape: policy.standardizeDeckLandscape
        )
    }



}
