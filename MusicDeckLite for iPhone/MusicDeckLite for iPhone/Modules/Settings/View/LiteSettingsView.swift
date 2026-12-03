import SwiftUI

struct LiteSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var presenter: DeckPresenter
    @Binding var backgroundModeRawValue: String
    @Binding var solidBackgroundColorHex: String
    @Binding var standardizeDeckLandscape: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        LiteDesignSettingsView(
                            backgroundModeRawValue: $backgroundModeRawValue,
                            solidBackgroundColorHex: $solidBackgroundColorHex,
                            standardizeDeckLandscape: $standardizeDeckLandscape,
                            presenter: presenter,
                            isConnected: presenter.connectionState.isConnected
                        )
                    } label: {
                        Label("デザイン", systemImage: "paintbrush")
                    }

                    NavigationLink {
                        LiteMusicDeckSettingsView()
                    } label: {
                        Label("MusicDeck", systemImage: "info.circle")
                    }
                }

                Section("接続") {
                    Button("切断", role: .destructive) {
                        presenter.disconnect()
                        dismiss()
                    }
                    .accessibilityLabel("切断")
                    .disabled(!presenter.connectionState.isConnected)
                }
            }
            .navigationTitle("設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完了") { dismiss() }
                        .accessibilityLabel("完了")
                }
            }
        }
        .tint(LiteAppearance.accent)
        .presentationDragIndicator(.visible)
    }
}

private struct LiteDesignSettingsView: View {
    @Binding var backgroundModeRawValue: String
    @Binding var solidBackgroundColorHex: String
    @Binding var standardizeDeckLandscape: Bool
    @ObservedObject var presenter: DeckPresenter
    let isConnected: Bool

    private var backgroundMode: LiteDeckBackgroundMode {
        LiteDeckBackgroundMode(rawValue: backgroundModeRawValue) ?? .artwork
    }

    private var backgroundModeBinding: Binding<LiteDeckBackgroundMode> {
        Binding(get: { backgroundMode }, set: { backgroundModeRawValue = $0.rawValue })
    }

    private var solidColorBinding: Binding<Color> {
        Binding(
            get: { Color(liteBackgroundHex: solidBackgroundColorHex) },
            set: { solidBackgroundColorHex = $0.liteBackgroundHex }
        )
    }

    var body: some View {
        Form {
            Section("背景") {
                Picker("背景方式", selection: backgroundModeBinding) {
                    ForEach(LiteDeckBackgroundMode.allCases) { mode in
                        Label(mode.title, systemImage: mode.systemImage).tag(mode)
                    }
                }

                if backgroundMode == .solid {
                    ColorPicker("背景色", selection: solidColorBinding, supportsOpacity: false)
                }

                Text(backgroundMode.description)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("アプリ起動ボタン") {
                Text("MacのMusicDeckHostで8つのアプリを選びます。未設定の枠はDeck上で「＋」と表示されます。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Button {
                    presenter.openLiteLauncherCustomizer()
                } label: {
                    Label("Macでアプリ起動ボタンを編集", systemImage: "macwindow.badge.plus")
                }
                .disabled(!isConnected)

                Button {
                    presenter.requestLiteAppSlots()
                } label: {
                    Label("設定を再読み込み", systemImage: "arrow.clockwise")
                }
                .disabled(!isConnected)
            }

            Section("画面の向き") {
                Toggle("Deckを横向きで表示", isOn: $standardizeDeckLandscape)
                Text("オンにすると、Deck画面を開くたびに横向きで表示します。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("デザイン")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct LiteMusicDeckSettingsView: View {
    var body: some View {
        Form {
            Section("バージョン") {
                LabeledContent("MusicDeck Lite OSS", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
            }
            Section("プライバシー") {
                Text("接続先はこの端末に保存されます。カメラは接続用の QR コードを読み取るために使います。")
                Text("再生情報と操作はペアリングした Mac とやり取りします。保存した接続情報は設定から削除できます。")
            }
        }
        .navigationTitle("MusicDeck")
        .navigationBarTitleDisplayMode(.inline)
    }
}
