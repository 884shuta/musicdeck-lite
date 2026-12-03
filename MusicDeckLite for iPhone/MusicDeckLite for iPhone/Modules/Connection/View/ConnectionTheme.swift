import SwiftUI

/// 接続・Mac インストール案内・規約同意画面で共通のライト／ダーク対応の配色。
enum ConnectionTheme {
    static let bg = adaptive(0xF4F5FB, 0x0F1020)
    static let surface = adaptive(0xFFFFFF, 0x1A1B30)
    static let text = adaptive(0x191A32, 0xF4F5FB)
    static let subText = adaptive(0x55576E, 0xA9ABC4)
    static let line = adaptive(0xE1E2F0, 0x35364F)
    static let accent = adaptive(0x4F46E5, 0x7C75FF)
    static let accentSoft = adaptive(0xECEAFD, 0x2A2850)
    static let onAccent = adaptive(0xFFFFFF, 0x0F1020)

    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        })
    }
}

struct ConnectionActionStyle: ButtonStyle {
    var primary = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(primary ? ConnectionTheme.onAccent : ConnectionTheme.accent)
            .background(primary ? ConnectionTheme.accent : .clear, in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                if !primary {
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(ConnectionTheme.accent, lineWidth: 1.5)
                }
            }
            .shadow(color: ConnectionTheme.accent.opacity(primary ? 0.18 : 0), radius: 10, y: 5)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
