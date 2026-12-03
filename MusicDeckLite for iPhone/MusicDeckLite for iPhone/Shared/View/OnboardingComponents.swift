import SwiftUI

/// 接続画面と共通の色を使用する、インストール案内・同意画面のレイアウト。
enum OnboardingLayout {
    static let pageInset: CGFloat = 20
    static let sectionGap: CGFloat = 24
    static let rowGap: CGFloat = 16
    static let buttonGap: CGFloat = 10
    static let textGap: CGFloat = 12
    static let cardRadius: CGFloat = 20
    static let buttonRadius: CGFloat = 16
    static let mainHeight: CGFloat = 54
    static let secondaryHeight: CGFloat = 48
    static let maxWidth: CGFloat = 560
}

struct OnboardingBackground: View {
    var body: some View {
        ConnectionTheme.bg
            .overlay(alignment: .top) {
                LinearGradient(
                    colors: [ConnectionTheme.accentSoft, ConnectionTheme.accentSoft.opacity(0)],
                    startPoint: .top, endPoint: .bottom
                )
                .frame(height: 300)
            }
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

struct OnboardingButtonStyle: ButtonStyle {
    var primary = true
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, OnboardingLayout.textGap)
            .padding(.vertical, OnboardingLayout.textGap)
            .frame(maxWidth: .infinity, minHeight: primary ? OnboardingLayout.mainHeight : OnboardingLayout.secondaryHeight)
            .foregroundStyle(primary ? (isEnabled ? ConnectionTheme.onAccent : ConnectionTheme.subText) : ConnectionTheme.accent)
            .background(primary ? ConnectionTheme.accent.opacity(isEnabled ? 1 : 0.3) : .clear,
                        in: RoundedRectangle(cornerRadius: OnboardingLayout.buttonRadius))
            .overlay {
                if !primary {
                    RoundedRectangle(cornerRadius: OnboardingLayout.buttonRadius)
                        .strokeBorder(ConnectionTheme.accent, lineWidth: 1.5)
                }
            }
            .shadow(color: ConnectionTheme.accent.opacity(primary && isEnabled ? 0.15 : 0), radius: 8, y: 4)
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

extension View {
    func onboardingCard() -> some View {
        self
            .background(ConnectionTheme.surface, in: RoundedRectangle(cornerRadius: OnboardingLayout.cardRadius))
            .overlay(RoundedRectangle(cornerRadius: OnboardingLayout.cardRadius).strokeBorder(ConnectionTheme.line, lineWidth: 1))
    }

    func onboardingFooter() -> some View {
        self
            .frame(maxWidth: OnboardingLayout.maxWidth - OnboardingLayout.pageInset * 2)
            .padding(.horizontal, OnboardingLayout.pageInset)
            .padding(.vertical, OnboardingLayout.rowGap)
            .frame(maxWidth: .infinity)
            .background(ConnectionTheme.bg.ignoresSafeArea(edges: .bottom))
    }
}

/// 同意状態への Binding を行全体のチェック操作に結びつける。
struct ConsentCheckbox<Label: View>: View {
    @Binding var isOn: Bool
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            HStack(alignment: .center, spacing: OnboardingLayout.textGap) {
                ZStack {
                    Circle().fill(isOn ? ConnectionTheme.accent : .clear)
                    Circle().strokeBorder(isOn ? ConnectionTheme.accent : ConnectionTheme.subText, lineWidth: 1.5)
                    if isOn {
                        Image(systemName: "checkmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(ConnectionTheme.onAccent)
                    }
                }
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
                label()
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("利用規約とプライバシーポリシーに同意する")
        .accessibilityValue(isOn ? "同意済み" : "未同意")
    }
}
