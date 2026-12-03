import SwiftUI
import AppKit

/// 全画面で一貫したスタイルを保つためのデザイントークンです。
enum DesignTokens {
    // MARK: - Colors

    /// Action Blue — すべてのインタラクティブ要素に使う唯一のアクセント色です。
    static let actionBlue = Color(red: 0.20, green: 0.35, blue: 0.86)
    /// Near-Black Ink — テキストの基本色です。
    static let ink = Color.primary
    /// Parchment — Apple の Off-White 背景色です。
    static let parchment = Color(NSColor.windowBackgroundColor)
    /// Hairline — カードの 1px ボーダーに使います。
    static let hairline = Color.primary.opacity(0.08)

    /// リンクとアイコンはダークモードでも読みやすい明度を保つ。
    static let linkBlue = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.64, green: 0.73, blue: 1, alpha: 1)
            : NSColor(srgbRed: 0.20, green: 0.35, blue: 0.86, alpha: 1)
    })

    // MARK: - Rounded

    /// Pearl Button capsule 向けの角丸です。
    static let mdRadius: CGFloat = 11
    /// Utility button 向けの角丸です。
    static let smRadius: CGFloat = 8

    // MARK: - Spacing

    /// xl スペーシングです。
    static let xl: CGFloat = 32
    /// lg スペーシングです。
    static let lg: CGFloat = 24
}

/// Action Blue を使った pill 型プライマリボタンスタイルです。
struct ActionBluePillButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.vertical, 10)
            .padding(.horizontal, 18)
            .background(DesignTokens.actionBlue, in: RoundedRectangle(cornerRadius: 10))
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
            .animation(.easeInOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// 背景と枠線を控えめにした pill 型セカンダリボタンスタイルです。
struct GhostPillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(DesignTokens.linkBlue)
            .padding(.vertical, 10)
            .padding(.horizontal, 18)
            .background(DesignTokens.actionBlue.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(DesignTokens.hairline, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.easeInOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// ユーティリティサイズの pill 型ボタンスタイルです。
struct ActionBlueCompactPillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.vertical, 8)
            .padding(.horizontal, 16)
            .background(DesignTokens.actionBlue, in: RoundedRectangle(cornerRadius: 10))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.easeInOut(duration: 0.1), value: configuration.isPressed)
    }
}
