import SwiftUI

struct MacSetupView: View {
    let onContinue: () -> Void
    @ScaledMetric(relativeTo: .title2) private var titleSize = 24
    @ScaledMetric(relativeTo: .subheadline) private var bodySize = 14
    @ScaledMetric(relativeTo: .subheadline) private var stepSize = 15
    @ScaledMetric(relativeTo: .subheadline) private var badgeSize = 28

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OnboardingLayout.sectionGap) {
                VStack(alignment: .leading, spacing: OnboardingLayout.textGap) {
                    Text("Mac 版 MusicDeck を準備")
                        .font(.system(size: titleSize, weight: .bold))
                        .accessibilityAddTraits(.isHeader)
                    Text("iPhone を接続する前に、Mac で MusicDeck Lite OSS を起動してください。")
                        .font(.system(size: bodySize))
                        .foregroundStyle(ConnectionTheme.subText)
                }

                VStack(alignment: .leading, spacing: OnboardingLayout.rowGap) {
                    step("1", "Mac で MusicDeckHost.xcodeproj を開き、MusicDeckHost をビルドして実行")
                    step("2", "メニューバーの MusicDeck Lite OSS から接続設定を開き、必要なアクセスを許可")
                    step("3", "この iPhone で Mac の接続 QR を読み取る")
                }
                .padding(OnboardingLayout.pageInset)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onboardingCard()
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(OnboardingLayout.pageInset)
            .frame(maxWidth: OnboardingLayout.maxWidth)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button(action: onContinue) {
                Text("接続画面へ")
            }
            .buttonStyle(OnboardingButtonStyle(primary: false))
            .accessibilityLabel("接続画面へ")
            .onboardingFooter()
        }
        .foregroundStyle(ConnectionTheme.text)
        .tint(ConnectionTheme.accent)
        .background { OnboardingBackground() }
    }

    private func step(_ number: String, _ title: String) -> some View {
        HStack(alignment: .top, spacing: OnboardingLayout.textGap) {
            Text(number)
                .font(.system(size: stepSize, weight: .semibold))
                .foregroundStyle(ConnectionTheme.accent)
                .frame(width: badgeSize, height: badgeSize)
                .background(ConnectionTheme.accentSoft, in: Circle())
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: stepSize, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
