//
//  DeckScreen.swift
//  MusicDeckLite for iPhone
//

import SwiftUI
import UIKit

// MARK: - Refined Lite deck

/// Deck全体で共有する余白、サイズ、アニメーション値。画面固有の調整値をここへ集約します。
enum DeckDesign {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32

    static let pagePadding: CGFloat = 16
    static let maximumContentWidth: CGFloat = 560
    static let auxiliaryGridColumns = 4
    static let tileCornerRadiusRatio: CGFloat = 0.23
    static let settingsButtonSize: CGFloat = 44
    static let artworkTransitionDuration: CGFloat = 0.48
    static let stateTransitionDuration: CGFloat = 0.22
}

/// 既存のコマンド情報だけを保持する、Deck用の表示モデル。
private struct DeckAction: Identifiable {
    let id: String
    let title: String
    let systemImage: String?
    let iconDataBase64: String?
    let command: String?
    let target: String?
    let isPlaceholder: Bool

    static let windowActions: [DeckAction] = [
        .init(id: "window_fullscreen", title: "全画面", systemImage: "arrow.up.left.and.arrow.down.right", iconDataBase64: nil, command: "window_fullscreen", target: nil, isPlaceholder: false),
        .init(id: "window_minimize", title: "最小化", systemImage: "minus.rectangle", iconDataBase64: nil, command: "window_minimize", target: nil, isPlaceholder: false),
        .init(id: "window_left_half", title: "左半分", systemImage: "rectangle.lefthalf.filled", iconDataBase64: nil, command: "window_left_half", target: nil, isPlaceholder: false),
        .init(id: "window_right_half", title: "右半分", systemImage: "rectangle.righthalf.filled", iconDataBase64: nil, command: "window_right_half", target: nil, isPlaceholder: false)
    ]

    static func appSlot(_ slot: LiteAppSlot) -> DeckAction {
        guard slot.isConfigured else {
            return .init(
                id: "lite-app-slot-\(slot.slot)",
                title: "未設定のアプリ起動スロット",
                systemImage: nil,
                iconDataBase64: nil,
                command: nil,
                target: nil,
                isPlaceholder: true
            )
        }

        return .init(
            id: "lite-app-slot-\(slot.slot)",
            title: slot.displayTitle,
            systemImage: "app.fill",
            iconDataBase64: slot.iconDataBase64,
            command: "openApplication",
            target: slot.target,
            isPlaceholder: false
        )
    }

}

/// 接続中の画面を、縦横の空き領域へ自然に収めるDeck。
struct MainDeckView: View {
    @ObservedObject var presenter: DeckPresenter
    let appSlots: [LiteAppSlot]
    let contentColorScheme: ColorScheme
    let onSettings: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption) private var preferredTileSide: CGFloat = 85
    @State private var controlsHeight: CGFloat = 190
    @State private var wideControlsHeight: CGFloat = 144
    @State private var islandIsOnLeadingSide = true

    private var actions: [DeckAction] {
        DeckAction.windowActions + appSlots.map { DeckAction.appSlot($0) }
    }

    var body: some View {
        GeometryReader { geometry in
            let isWide = geometry.size.width > geometry.size.height && !dynamicTypeSize.isAccessibilitySize
            let sideInset = max(geometry.safeAreaInsets.leading, geometry.safeAreaInsets.trailing)
            let islandInset = islandIsOnLeadingSide ? geometry.safeAreaInsets.leading : geometry.safeAreaInsets.trailing
            let floatsSettings = !dynamicTypeSize.isAccessibilitySize && (isWide
                ? islandInset >= DeckDesign.settingsButtonSize
                : geometry.safeAreaInsets.top >= DeckDesign.settingsButtonSize)
            deckContent(isWide: isWide, floatsSettings: floatsSettings)
                // Island側の安全領域に左右を揃える。
                .padding(.leading, isWide ? sideInset - geometry.safeAreaInsets.leading : 0)
                .padding(.trailing, isWide ? sideInset - geometry.safeAreaInsets.trailing : 0)
                .overlay(alignment: isWide && islandIsOnLeadingSide ? .topLeading : .topTrailing) {
                    if floatsSettings {
                        DeckSettingsControl(
                            contentColorScheme: contentColorScheme,
                            isPerformingCommand: presenter.isPerformingCommand,
                            stacksVertically: isWide,
                            action: onSettings
                        )
                        .offset(
                            x: isWide
                                ? (islandInset + DeckDesign.settingsButtonSize) / 2 * (islandIsOnLeadingSide ? -1 : 1)
                                : -DeckDesign.pagePadding,
                            y: isWide ? DeckDesign.xxl : -(geometry.safeAreaInsets.top + DeckDesign.settingsButtonSize) / 2
                        )
                    }
                }
        }
        .environment(\.colorScheme, contentColorScheme)
        .onAppear {
            UIDevice.current.beginGeneratingDeviceOrientationNotifications()
            updateIslandSide()
        }
        .onDisappear {
            UIDevice.current.endGeneratingDeviceOrientationNotifications()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            updateIslandSide()
        }
    }

    private func updateIslandSide() {
        // レイアウトの向きは物理デバイスではなく、実際に描画されている
        // Interface Orientation を基準にする。横向き固定中は
        // UIDevice.current.orientation が反対向き、または直前の値になることがある。
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }

        switch scene?.effectiveGeometry.interfaceOrientation {
        case .landscapeRight:
            islandIsOnLeadingSide = true
        case .landscapeLeft:
            islandIsOnLeadingSide = false
        default:
            // Scene の向きがまだ確定していない初期状態だけ、物理向きを使う。
            // UIDeviceOrientation と UIInterfaceOrientation は左右が逆になる。
            switch UIDevice.current.orientation {
            case .landscapeLeft: islandIsOnLeadingSide = true
            case .landscapeRight: islandIsOnLeadingSide = false
            default: break
            }
        }
    }

    private func deckContent(isWide: Bool, floatsSettings: Bool) -> some View {
        GeometryReader { geometry in
            let horizontalPadding = isWide ? DeckDesign.sm : DeckDesign.pagePadding
            let width = max(0, geometry.size.width - horizontalPadding * 2)
            let height = max(0, geometry.size.height - DeckDesign.sm * 2)

            ScrollView(showsIndicators: false) {
                if isWide {
                    wideDeck(width: width, height: height, hidesSettings: floatsSettings)
                        .frame(minHeight: height)
                } else {
                    verticalDeck(width: min(width, DeckDesign.maximumContentWidth), height: height, hidesSettings: floatsSettings)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: height)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            // ジャケットのバックライトをスクロール領域の端で切らない。
            .scrollClipDisabled()
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, DeckDesign.sm)
        }
    }

    private func wideDeck(width: CGFloat, height: CGFloat, hidesSettings: Bool) -> some View {
        // 右側は4列の操作ボタンだけに使い、左右のパネルを同じ高さに揃える。
        let columns = CGFloat(DeckDesign.auxiliaryGridColumns)
        let rows = CGFloat((actions.count + DeckDesign.auxiliaryGridColumns - 1) / DeckDesign.auxiliaryGridColumns)
        let gridSpacing = max(0, rows - 1) * DeckDesign.sm
        let tileSide = max(44, min(
            (width - DeckDesign.lg - 156 - DeckDesign.sm * (columns - 1)) / columns,
            (height - gridSpacing) / max(1, rows) * 0.88
        ))
        let gridWidth = tileSide * columns + DeckDesign.sm * (columns - 1)
        // 縦方向が足りない場合はスクロールし、ジャケットと操作の重なりを防ぐ。
        let contentHeight = max(tileSide * rows + gridSpacing, wideControlsHeight + 96 + DeckDesign.sm)
        let playbackWidth = max(0, width - gridWidth - DeckDesign.lg)
        let artworkSide = max(0, min(playbackWidth, contentHeight - wideControlsHeight - DeckDesign.sm))

        return HStack(alignment: .top, spacing: DeckDesign.lg) {
            VStack(spacing: 0) {
                DeckArtworkView(artworkBase64: presenter.trackInfo.artworkBase64)
                    .frame(width: artworkSide, height: artworkSide)
                    .frame(maxWidth: .infinity, alignment: .center)

                Spacer(minLength: DeckDesign.sm)

                DeckTrackControls(
                    track: presenter.trackInfo,
                    usesCompactControls: true,
                    stacksPlaybackVertically: true,
                    showsSettings: !hidesSettings,
                    isPerformingCommand: presenter.isPerformingCommand,
                    onSettings: onSettings,
                    onCommand: sendCommand
                )
                    .onGeometryChange(for: CGFloat.self) { geometry in
                        geometry.size.height
                    } action: { height in
                        wideControlsHeight = height
                    }
            }
            .frame(width: playbackWidth, height: contentHeight)

            DeckAuxiliaryGrid(actions: actions, tileSide: tileSide, action: handleAction)
                .disabled(presenter.isPerformingCommand)
                .frame(width: gridWidth, height: contentHeight, alignment: .top)
        }
        .frame(width: width)
    }

    private func verticalDeck(width: CGFloat, height: CGFloat, hidesSettings: Bool) -> some View {
        // 文字拡大時は空きスロットを省き、不要なスクロールを減らす。
        let displayedActions = dynamicTypeSize.isAccessibilitySize ? actions.filter { !$0.isPlaceholder } : actions
        let columnCount = dynamicTypeSize.isAccessibilitySize ? 2 : DeckDesign.auxiliaryGridColumns
        let rows = CGFloat((displayedActions.count + columnCount - 1) / columnCount)
        let tileSide = min(preferredTileSide, (width - DeckDesign.sm * CGFloat(columnCount - 1)) / CGFloat(columnCount))
        let gridHeight = rows * tileSide + max(0, rows - 1) * DeckDesign.sm
        let artworkSide = min(width, max(156, height - controlsHeight - gridHeight - DeckDesign.lg * 2))
        return VStack(spacing: DeckDesign.lg) {
            DeckArtworkView(artworkBase64: presenter.trackInfo.artworkBase64)
                .frame(width: artworkSide, height: artworkSide)
                .frame(maxWidth: .infinity)

            DeckTrackControls(track: presenter.trackInfo, usesCompactControls: false, showsSettings: !hidesSettings,
                              isPerformingCommand: presenter.isPerformingCommand, onSettings: onSettings, onCommand: sendCommand)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { controlsHeight = $0 }
            DeckAuxiliaryGrid(actions: displayedActions, tileSide: tileSide, columnCount: columnCount, action: handleAction)
                .disabled(presenter.isPerformingCommand)
        }
        .frame(width: width)
    }

    private func sendCommand(_ command: String, _ value: Double?) {
        presenter.sendCommand(command, value: value)
    }

    private func handleAction(_ action: DeckAction) {
        guard let command = action.command else { return }
        presenter.sendCommand(command, target: action.target)
    }
}

struct DeckSettingsControl: View {
    let contentColorScheme: ColorScheme
    let isPerformingCommand: Bool
    var stacksVertically = false
    let action: () -> Void

    var body: some View {
        let layout = stacksVertically ? AnyLayout(VStackLayout(spacing: DeckDesign.xs)) : AnyLayout(HStackLayout(spacing: DeckDesign.xs))
        layout {
            if !stacksVertically { activityIndicator }
            DeckSettingsButton(contentColorScheme: contentColorScheme, action: action)
            if stacksVertically { activityIndicator }
        }
        .environment(\.colorScheme, contentColorScheme)
    }

    private var activityIndicator: some View {
        ProgressView()
            .controlSize(.small)
            .tint(.primary)
            .frame(width: 20, height: 20)
            .opacity(isPerformingCommand ? 1 : 0)
            .accessibilityHidden(!isPerformingCommand)
            .accessibilityLabel("Macで操作を実行中")
            .accessibilityIdentifier("deck-command-progress")
    }
}

struct DeckSettingsButton: View {
    let contentColorScheme: ColorScheme
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "gearshape")
                .font(.system(size: 18, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .frame(
                    width: DeckDesign.settingsButtonSize,
                    height: DeckDesign.settingsButtonSize
                )
        }
        .buttonStyle(DeckPressableButtonStyle())
        .foregroundStyle(.primary)
        .environment(\.colorScheme, contentColorScheme)
        .contentShape(Rectangle())
        .accessibilityIdentifier("deck-settings")
        .accessibilityLabel("設定")
        .accessibilityHint("MusicDeck Liteの設定を開きます")
    }
}

private struct DeckAuxiliaryGrid: View {
    let actions: [DeckAction]
    let tileSide: CGFloat
    var columnCount = DeckDesign.auxiliaryGridColumns
    var rowSpacing: CGFloat = DeckDesign.sm
    let action: (DeckAction) -> Void

    private var columns: [GridItem] {
        Array(repeating: GridItem(.fixed(tileSide), spacing: DeckDesign.sm), count: columnCount)
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: rowSpacing) {
            ForEach(actions) { deckAction in
                if deckAction.isPlaceholder {
                    Color.clear
                        .frame(width: tileSide, height: tileSide)
                        .accessibilityHidden(true)
                } else {
                    DeckButtonTile(action: deckAction, side: tileSide) {
                        action(deckAction)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct DeckButtonTile: View {
    let action: DeckAction
    let side: CGFloat
    let onTap: () -> Void

    @Environment(\.deckButtonColorTheme) private var buttonColorTheme

    private var isApp: Bool { action.command == "openApplication" }
    // アイコンはタイル内に余白を残し、ボタンの面と枠が見える大きさにする。
    private var shortcutIconSize: CGFloat { isApp ? side * 0.74 : side * 0.5 }
    private var innerTileSide: CGFloat { side * 0.74 }
    private var tileShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: side * DeckDesign.tileCornerRadiusRatio, style: .continuous)
    }

    var body: some View {
        Button(action: onTap) {
            ZStack {
                if !isApp {
                    RoundedRectangle(
                        cornerRadius: innerTileSide * DeckDesign.tileCornerRadiusRatio,
                        style: .continuous
                    )
                    .fill(buttonColorTheme.surface.opacity(0.98))
                    .shadow(color: Color.black.opacity(0.08), radius: 2, y: 1)
                    .frame(width: innerTileSide, height: innerTileSide)
                }

                DeckAppIcon(
                    iconDataBase64: action.iconDataBase64,
                    fallbackSystemImage: action.systemImage,
                    iconSize: shortcutIconSize
                )
            }
            .foregroundStyle(buttonColorTheme.icon)
            .frame(width: side, height: side)
            .background {
                tileShape
                    .fill(.ultraThinMaterial)
                    .opacity(0.34)
            }
            .overlay {
                tileShape
                    .fill(
                        AngularGradient(
                            colors: [
                                Color.white.opacity(0.18),
                                buttonColorTheme.surface.opacity(0.06),
                                Color.white.opacity(0.03),
                                buttonColorTheme.surface.opacity(0.14),
                                Color.white.opacity(0.18)
                            ],
                            center: .center,
                            angle: .degrees(-35)
                        )
                    )
                    .overlay {
                        tileShape
                            .strokeBorder(
                                AngularGradient(
                                    colors: [
                                        Color.white.opacity(0.68),
                                        Color.black.opacity(0.2),
                                        Color.black.opacity(0.3),
                                        Color.white.opacity(0.1),
                                        Color.white.opacity(0.68)
                                    ],
                                    center: .center,
                                    angle: .degrees(-35)
                                ),
                                lineWidth: 1.15
                            )
                    }
                    .overlay {
                        tileShape
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.35)
                    }
            }
            .clipShape(tileShape)
            .contentShape(tileShape)
        }
        .buttonStyle(DeckGlassPressableButtonStyle())
        .accessibilityLabel(action.title)
        .accessibilityIdentifier(action.id)
    }
}

private struct DeckAppIcon: View {
    let iconDataBase64: String?
    let fallbackSystemImage: String?
    let iconSize: CGFloat

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else if let fallbackSystemImage {
                Image(systemName: fallbackSystemImage)
                    .font(.system(size: iconSize * 0.78, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
            }
        }
        .frame(width: iconSize, height: iconSize)
        .accessibilityHidden(true)
        .onAppear(perform: decodeIcon)
        .onChange(of: iconDataBase64) { _, _ in decodeIcon() }
    }

    private func decodeIcon() {
        image = iconDataBase64
            .flatMap { Data(base64Encoded: $0) }
            .flatMap { UIImage(data: $0) }
            .map { $0.trimmingAppIconPadding() }
    }
}

private extension UIImage {
    /// Macのアプリアイコンに含まれる透明な余白と薄い影を除き、本体をタイルの大きさに揃える。
    func trimmingAppIconPadding() -> UIImage {
        guard let source = cgImage else { return self }
        let width = source.width
        let height = source.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let bounds: CGRect? = pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(
                data: bytes.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            ) else { return nil }
            context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))

            var minX = width, minY = height, maxX = -1, maxY = -1
            for y in 0..<height {
                for x in 0..<width where bytes[(y * width + x) * 4 + 3] >= 128 {
                    minX = min(minX, x)
                    minY = min(minY, y)
                    maxX = max(maxX, x)
                    maxY = max(maxY, y)
                }
            }
            guard maxX >= minX, maxY >= minY else { return nil }
            return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
        }
        guard let bounds, let cropped = source.cropping(to: bounds) else { return self }
        return UIImage(cgImage: cropped, scale: scale, orientation: imageOrientation)
    }
}

struct DeckPressableButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.72 : 1)
            .animation(
                reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.18, dampingFraction: 0.78),
                value: configuration.isPressed
            )
    }
}

/// 厚みのあるガラスボタン用の押下スタイルです。
/// 透明な面・反射・影はラベル側に置き、ここでは物理的な沈み込みだけを制御します。
private struct DeckGlassPressableButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .offset(y: configuration.isPressed ? 2.5 : 0)
            .scaleEffect(configuration.isPressed ? 0.965 : 1)
            .brightness(configuration.isPressed ? -0.025 : 0)
            .shadow(
                color: Color.black.opacity(configuration.isPressed ? 0.045 : 0.16),
                radius: configuration.isPressed ? 1.5 : 7,
                y: configuration.isPressed ? 1 : 4
            )
            .animation(
                reduceMotion
                    ? .easeOut(duration: 0.12)
                    : .spring(response: 0.24, dampingFraction: 0.76),
                value: configuration.isPressed
            )
    }
}

struct DeckPreview: View {
    // `DeckPresenter.preview()` はネットワークを使わないCanvas専用の曲情報を返す。
    @StateObject private var presenter = DeckPresenter.preview()
    // 設定ボタンの動作確認のためだけに使う表示状態。
    @State private var showsSettings = false

    var body: some View {
        ZStack {
            // 実アプリと同じ背景を敷く。
            DeckBackground(
                artworkBase64: presenter.trackInfo.artworkBase64,
                mode: .standard,
                solidColor: Color(liteBackgroundHex: "#F2F3F5")
            )

            // 実際のDeckと同じビュー・操作スロットを表示する。
            DeckStyledView(
                presenter: presenter,
                appSlots: presenter.liteAppSlots,
                contentColorScheme: .light,
                onSettings: { showsSettings = true }
            )
        }
        .statusBarHidden(true)
        .sheet(isPresented: $showsSettings) {
            // Canvasで設定ボタンが反応することを確かめるための簡易シート。
            Text("設定プレビュー")
                .font(.title3.weight(.bold))
                .padding()
                .presentationDetents([.height(140)])
        }
    }
}

/// Xcode Canvasに、Deckの縦向き・横向きプレビューを表示する。
struct DeckPreviewProvider: PreviewProvider {
    static var previews: some View {
        Group {
            // ふだんのiPhone縦向きレイアウト。
            DeckPreview()
                .previewDisplayName("Deck • Portrait")
                .previewInterfaceOrientation(.portrait)

            // 横画面で再生パネルと操作パネルが左右に分かれるレイアウト。
            DeckPreview()
                .previewDisplayName("Deck • Landscape")
                .previewInterfaceOrientation(.landscapeLeft)
        }
    }
}
