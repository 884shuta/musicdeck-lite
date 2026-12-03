import SwiftUI

struct DeckButtonColorPalette: Equatable {
    let surface: Color
    let primary: Color
    let icon: Color

    static func resolved(for scheme: ColorScheme) -> Self {
        Self(
            surface: scheme == .light ? .white : Color(red: 0.16, green: 0.18, blue: 0.22),
            primary: scheme == .light ? LiteAppearance.brand : Color(red: 0.66, green: 0.75, blue: 1),
            icon: scheme == .light ? Color(red: 0.22, green: 0.25, blue: 0.32) : .white
        )
    }
}

private struct DeckButtonColorThemeKey: EnvironmentKey {
    static let defaultValue = DeckButtonColorPalette.resolved(for: .light)
}

extension EnvironmentValues {
    var deckButtonColorTheme: DeckButtonColorPalette {
        get { self[DeckButtonColorThemeKey.self] }
        set { self[DeckButtonColorThemeKey.self] = newValue }
    }
}

/// 背景の明暗に合わせた一つのデッキを表示する。
struct DeckStyledView: View {
    @ObservedObject var presenter: DeckPresenter
    let appSlots: [LiteAppSlot]
    let contentColorScheme: ColorScheme
    let onSettings: () -> Void

    var body: some View {
        MainDeckView(presenter: presenter, appSlots: appSlots, contentColorScheme: contentColorScheme, onSettings: onSettings)
            .environment(\.deckButtonColorTheme, .resolved(for: contentColorScheme))
    }
}
