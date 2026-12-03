import SwiftUI

struct ConnectionView: View {
    @ObservedObject var presenter: DeckPresenter
    @Binding var showsScanner: Bool
    let onShowMacSetup: () -> Void
    let onSettings: () -> Void
    let onReset: () -> Void
    @State private var showsConnectionHelp = false
    @ScaledMetric(relativeTo: .title2) private var titleSize = 24
    @ScaledMetric(relativeTo: .headline) private var brandSize = 20
    @ScaledMetric(relativeTo: .subheadline) private var bodySize = 14
    @ScaledMetric(relativeTo: .subheadline) private var stepTitleSize = 15
    @ScaledMetric(relativeTo: .footnote) private var detailSize = 13
    @ScaledMetric(relativeTo: .caption) private var badgeSize = 12

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 16)
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    introduction
                    VStack(spacing: 10) {
                        Button {
                            showsScanner = true
                        } label: {
                            Label("Mac の接続 QR を読み取る", systemImage: "qrcode.viewfinder")
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 12)
                                .frame(maxWidth: .infinity, minHeight: 54)
                        }
                        .buttonStyle(ConnectionActionStyle())
                        .accessibilityIdentifier("scan-mac-qr")
                        .accessibilityLabel("Mac の接続 QR を読み取る")
                        .accessibilityHint("カメラを開いて Mac の QR コードを読み取ります")

                        if presenter.hasSavedMac {
                            Button {
                                presenter.reconnect()
                            } label: {
                                Label("前回の Mac に再接続", systemImage: "arrow.clockwise")
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 10)
                                    .frame(maxWidth: .infinity, minHeight: 48)
                            }
                            .buttonStyle(ConnectionActionStyle(primary: false))
                            .accessibilityLabel("前回の Mac に再接続")
                        }
                    }

                    if let verificationCode = presenter.verificationCode,
                       presenter.connectionState != .connected {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Mac に入力する接続コード")
                                .font(.subheadline.weight(.semibold))
                            Text(verificationCode)
                                .font(.largeTitle.bold().monospaced())
                                .tracking(5)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .foregroundStyle(ConnectionTheme.accent)
                                .accessibilityLabel("接続コード \(verificationCode)")
                            Text("このコードを Mac の MusicDeckHost に入力して許可してください。60 秒で無効になります。")
                                .font(.system(size: detailSize))
                                .foregroundStyle(ConnectionTheme.subText)
                        }
                        .padding(20)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(ConnectionTheme.surface, in: RoundedRectangle(cornerRadius: 20))
                        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(ConnectionTheme.line, lineWidth: 1))
                    }

                    VStack(alignment: .leading, spacing: 16) {
                        Text("かんたん接続")
                            .font(.system(size: stepTitleSize, weight: .semibold))
                            .contentShape(Rectangle())
                            .onTapGesture(count: 10, perform: onReset)
                        setupStep("1", title: "Mac で MusicDeck を開く", detail: "メニューバーに表示される MusicDeck のアイコンを押して、QR コードを表示します。")
                        setupStep("2", title: "iPhone で QR コードをスキャン", detail: "上のボタンから Mac の QR コードを読み取ります。")
                        setupStep("3", title: "Mac で接続を許可", detail: "iPhone に表示された 6 桁のコードを Mac に入力すると、操作を始められます。")
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(ConnectionTheme.surface, in: RoundedRectangle(cornerRadius: 20))
                    .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(ConnectionTheme.line, lineWidth: 1))

                    VStack(spacing: 8) {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 20) {
                                helpLink
                                downloadLink
                            }
                            .fixedSize(horizontal: true, vertical: false)
                            VStack(spacing: 4) {
                                helpLink
                                downloadLink
                            }
                        }
                        .frame(maxWidth: .infinity)
                        if showsConnectionHelp {
                            Text("安定した接続には有線ネットワーク（USB/Ethernet）や同一の Wi-Fi に接続することをおすすめします。公共 Wi-Fi などでは接続できない可能性があります。その場合には Bluetooth に自動で切り替えて簡易的に接続します。")
                                .font(.system(size: detailSize))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .foregroundStyle(ConnectionTheme.subText)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 28)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .foregroundStyle(ConnectionTheme.text)
        .background {
            ConnectionTheme.bg.ignoresSafeArea()
                .overlay(alignment: .top) {
                    LinearGradient(colors: [ConnectionTheme.accentSoft, ConnectionTheme.accentSoft.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 300)
                        .ignoresSafeArea(edges: .top)
                }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image("ConnectionAppIcon")
                .resizable()
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .shadow(color: ConnectionTheme.text.opacity(0.12), radius: 5, y: 3)
                .accessibilityHidden(true)
            Text("MusicDeck")
                .font(.system(size: brandSize, weight: .bold))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(action: onSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 22, weight: .medium))
                    .frame(width: 40, height: 40)
                    .background(ConnectionTheme.surface, in: Circle())
                    .overlay(Circle().strokeBorder(ConnectionTheme.line, lineWidth: 1))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("設定")
            .accessibilityIdentifier("deck-settings")
        }
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Circle().fill(presenter.statusColor).frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text(presenter.connectionState.label)
                    .font(.system(size: badgeSize, weight: .medium))
            }
            .foregroundStyle(ConnectionTheme.subText)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(ConnectionTheme.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(ConnectionTheme.line, lineWidth: 1))
            Text("QRコードでMacを接続する")
                .font(.system(size: titleSize, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            Text("Mac の MusicDeckHost に表示された QR コードを読み取るだけで使えます。")
                .font(.system(size: bodySize))
                .foregroundStyle(ConnectionTheme.subText)
            if presenter.connectionState != .disconnected {
                Text(presenter.connectionDescription)
                    .font(.system(size: bodySize))
                    .foregroundStyle(ConnectionTheme.subText)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var helpLink: some View {
        Button { showsConnectionHelp.toggle() } label: {
            Text("接続できない時は").underline()
                .font(.system(size: bodySize))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("接続できない時は")
        .accessibilityValue(showsConnectionHelp ? "展開中" : "折りたたみ中")
        .accessibilityIdentifier("connection-help")
    }

    private var downloadLink: some View {
        Button(action: onShowMacSetup) {
            Text("Mac 版のダウンロードについて").underline()
                .font(.system(size: bodySize))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Mac版の準備手順に戻る")
    }

    private func setupStep(_ number: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(number)
                .font(.system(size: stepTitleSize, weight: .semibold))
                .foregroundStyle(ConnectionTheme.accent)
                .frame(minWidth: 28, minHeight: 28)
                .background(ConnectionTheme.accentSoft, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: stepTitleSize, weight: .semibold))
                Text(detail).font(.system(size: detailSize)).foregroundStyle(ConnectionTheme.subText)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
