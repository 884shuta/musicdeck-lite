import SwiftUI

/// 接続・設定・デッキで共通の配色。
enum LiteAppearance {
    static let mainColor = Color(liteBackgroundHex: "#000073")

    static var brand: Color { mainColor }
    static var action: Color { mainColor }
    static let actionForeground = Color.white
    static let accent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.70, green: 0.65, blue: 1, alpha: 1)
            : UIColor(red: 0.42, green: 0.34, blue: 0.88, alpha: 1)
    })
    static let canvas = Color(uiColor: .systemGroupedBackground)
    static let surface = Color(uiColor: .secondarySystemGroupedBackground)
}

struct PrimaryButtonStyle: ButtonStyle {
    var color: Color = LiteAppearance.action

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(LiteAppearance.actionForeground)
            .background(color, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .background(LiteAppearance.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
