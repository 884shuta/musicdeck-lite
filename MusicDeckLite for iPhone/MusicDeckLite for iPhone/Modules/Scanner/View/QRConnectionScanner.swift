import SwiftUI
import UIKit

struct QRConnectionScanner: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var presenter: ScannerPresenter

    init(presenter: ScannerPresenter) {
        _presenter = StateObject(wrappedValue: presenter)
    }

    var body: some View {
        ZStack {
            QRScannerView(
                resetToken: presenter.scannerGeneration,
                onCode: presenter.scan,
                onError: { presenter.scannerFailure = $0 }
            )
            .ignoresSafeArea()

            LinearGradient(
                colors: [.black.opacity(0.68), .clear],
                startPoint: .top,
                endPoint: .center
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)

            if presenter.isProcessingCode {
                VStack(spacing: DeckDesign.md) {
                    if let verificationCode = presenter.verificationCode {
                        Text("Macに入力する接続コード")
                            .font(.headline)
                        Text(verificationCode)
                            .font(.system(size: 40, weight: .bold, design: .monospaced))
                            .tracking(5)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .accessibilityLabel("接続コード \(verificationCode)")
                        Text("このコードをMacのMusicDeckHostに入力して許可してください。60秒で無効になります。")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.82))
                    }

                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                    Text(
                        presenter.isCheckingNearbyMac
                            ? "近くのMacを確認しています"
                            : (presenter.connectionState == .pairing ? "Mac と認証しています" : "Mac に接続しています")
                    )
                        .font(.headline)
                }
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
                .padding(DeckDesign.xl)
                .frame(maxWidth: 360)
                .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .accessibilityElement(children: .combine)
                .padding(.horizontal, 24)
            } else {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(.white, style: StrokeStyle(lineWidth: 3, dash: [24, 10]))
                    .frame(width: 248, height: 248)
                    .shadow(color: .black.opacity(0.45), radius: 6)
                    .accessibilityHidden(true)
            }

            VStack(spacing: 18) {
                HStack {
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.headline.weight(.bold))
                            .frame(width: 44, height: 44)
                            .background(.black.opacity(0.55), in: Circle())
                    }
                    .foregroundStyle(.white)
                    .accessibilityLabel("閉じる")
                }

                Spacer()

                VStack(spacing: DeckDesign.sm) {
                    Text(
                        presenter.isProcessingCode
                            ? (presenter.verificationCode != nil
                                ? "Macに接続コードを入力して許可してください"
                                : (presenter.isCheckingNearbyMac ? "近くのMacを確認しています" : "接続が完了するまでお待ちください"))
                            : "Mac の接続QRを枠内に合わせてください"
                    )
                        .font(.headline)

                    if let scannerFailure = presenter.scannerFailure {
                        Text(scannerFailure.message)
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.82))

                        if scannerFailure.canOpenSettings {
                            Button {
                                ScannerRouter.openSettings()
                            } label: {
                                Label("設定を開く", systemImage: "gearshape")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(minHeight: 40)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.white)
                            .foregroundStyle(.black)
                        }
                    }
                }
                .multilineTextAlignment(.center)
                .padding(16)
                .frame(maxWidth: .infinity)
                .background(.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .foregroundStyle(.white)
            .padding(24)
        }
        .onChange(of: presenter.connectionState) { _, state in
            presenter.connectionChanged(state)
        }
        .onChange(of: presenter.shouldDismiss) { _, shouldDismiss in
            if shouldDismiss { dismiss() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { presenter.becameActive() }
        }
    }
}
