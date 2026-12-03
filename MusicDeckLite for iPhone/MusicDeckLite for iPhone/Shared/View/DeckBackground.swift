//
//  DeckBackground.swift
//  MusicDeckLite for iPhone
//

import SwiftUI
import UIKit
import ImageIO

/// 背景と再生パネルで同じデコード済み画像を共有し、大きなBase64画像の重複処理を避ける。
enum ArtworkImagePipeline {
    nonisolated(unsafe) private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 8
        cache.totalCostLimit = 32 * 1_024 * 1_024
        return cache
    }()
    nonisolated private static let maximumPixelSize = 1_200

    nonisolated static func image(from artworkBase64: String) -> UIImage? {
        let key = artworkBase64 as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let data = Data(base64Encoded: artworkBase64) else { return nil }

        let image: UIImage?
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let thumbnail = CGImageSourceCreateThumbnailAtIndex(
               source,
               0,
               [
                   kCGImageSourceCreateThumbnailFromImageAlways: true,
                   kCGImageSourceCreateThumbnailWithTransform: true,
                   kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize
               ] as CFDictionary
           ) {
            image = UIImage(cgImage: thumbnail)
        } else {
            image = UIImage(data: data)
        }

        if let image {
            let pixelCost = Int(image.size.width * image.scale * image.size.height * image.scale * 4)
            cache.setObject(image, forKey: key, cost: pixelCost)
        }
        return image
    }
}

/// Liteで選べる背景。写真と代表色はRemote版と同じジャケット自動連動で、調整項目は設けない。
enum LiteDeckBackgroundMode: String, CaseIterable, Identifiable {
    case standard
    case solid
    case artwork
    case artworkPalette

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return "標準"
        case .solid: return "単色"
        case .artwork: return "ジャケット写真"
        case .artworkPalette: return "ジャケットの色"
        }
    }

    var systemImage: String {
        switch self {
        case .standard: return "circle.lefthalf.filled"
        case .solid: return "paintpalette"
        case .artwork: return "photo"
        case .artworkPalette: return "sparkles"
        }
    }

    var description: String {
        switch self {
        case .standard:
            return "淡いグレー寄りの白で表示します。"
        case .solid:
            return "好きな1色を背景に使います。"
        case .artwork:
            return "再生中のジャケットをRemote版と同じ固定値で大きくぼかして表示します。"
        case .artworkPalette:
            return "再生中のジャケットのフチの色を中心に、ジャケット全体の代表色を背景に反映します。"
        }
    }

    func contentColorScheme(solidColorHex: String) -> ColorScheme {
        switch self {
        case .standard:
            return .light
        case .solid:
            return Color(liteBackgroundHex: solidColorHex).isLightLiteBackground ? .light : .dark
        case .artwork, .artworkPalette:
            return .dark
        }
    }
}

/// 固定の標準色・選択単色・ジャケット写真・ジャケット代表色を描画するDeck背景。
struct DeckBackground: View {
    let artworkBase64: String?
    let mode: LiteDeckBackgroundMode
    let solidColor: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var stops = RemoteArtworkGradientExtractor.fallbackStops
    @State private var artwork: UIImage?
    @State private var artworkVersion = 0
    @State private var decodeID: UUID?

    var body: some View {
        ZStack {
            GeometryReader { geometry in
                ZStack {
                    switch mode {
                    case .standard:
                        // Liteの標準は、純白より少しだけ落ち着いた白。
                        Color(red: 0.949, green: 0.953, blue: 0.961)
                    case .solid:
                        solidColor
                    case .artwork:
                        blurredArtworkBackground(size: geometry.size)
                    case .artworkPalette:
                        paletteBackground(size: geometry.size)
                    }

                    foregroundOverlay
                }
                .id(backgroundIdentity)
                .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .animation(
            .easeInOut(duration: reduceMotion ? 0.2 : 0.55),
            value: backgroundIdentity
        )
        .onAppear {
            artworkVersion &+= 1
            decodeArtwork()
        }
        .onChange(of: artworkBase64) { _, _ in
            artworkVersion &+= 1
            decodeArtwork()
        }
        .onChange(of: mode) { _, _ in
            artworkVersion &+= 1
            decodeArtwork()
        }
    }

    private var backgroundIdentity: String {
        "\(mode.rawValue)-\(solidColor.liteBackgroundHex)-\(artworkVersion)"
    }

    @ViewBuilder
    private var foregroundOverlay: some View {
        switch mode {
        case .artwork:
            if artwork != nil {
                // Remote版の「ジャケットぼかし」の標準値 (dimOpacity 0.56) と同じ見やすさにする。
                LinearGradient(
                    colors: [.black.opacity(0.347), .black.opacity(0.72)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        case .artworkPalette:
            if artwork != nil {
                LinearGradient(
                    colors: [.black.opacity(0.18), .black.opacity(0.55)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        case .standard, .solid:
            EmptyView()
        }
    }

    @ViewBuilder
    private func blurredArtworkBackground(size: CGSize) -> some View {
        if let artwork {
            // Remoteの「ジャケットぼかし」と同じ 1.35倍・半径90pt の固定値を使用する。
            Image(uiImage: artwork)
                .resizable()
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .scaleEffect(1.35)
                .blur(radius: 90, opaque: true)
                .frame(width: size.width, height: size.height)
                .clipped()
        } else {
            automaticBackgroundFallback
        }
    }

    private func paletteBackground(size: CGSize) -> some View {
        ZStack {
            if artwork == nil {
                automaticBackgroundFallback
            } else {
                Color.black
                ForEach(Array(stops.enumerated()), id: \.offset) { index, stop in
                    Circle()
                        .fill(stop.color)
                        .frame(
                            width: max(size.width, size.height) * (index == 0 ? 1.25 : 0.95),
                            height: max(size.width, size.height) * (index == 0 ? 1.25 : 0.95)
                        )
                        .position(
                            x: stop.location.x * size.width,
                            y: stop.location.y * size.height
                        )
                        .blur(radius: 95)
                        .opacity(index == 0 ? 0.72 : 0.50)
                }
            }
        }
    }

    private var automaticBackgroundFallback: LinearGradient {
        // ジャケット未取得時だけは、白文字を保てるRemote版相当の暗い安全色に戻す。
        LinearGradient(
            colors: [Color(red: 0.067, green: 0.094, blue: 0.153), Color(red: 0.145, green: 0.388, blue: 0.922)],
            startPoint: UnitPoint(x: 0.854, y: 0.146),
            endPoint: UnitPoint(x: 0.146, y: 0.854)
        )
    }

    private func decodeArtwork() {
        let requestID = UUID()
        decodeID = requestID

        guard mode == .artwork || mode == .artworkPalette,
              let artworkBase64 else {
            artwork = nil
            stops = RemoteArtworkGradientExtractor.fallbackStops
            return
        }

        let extractsPalette = mode == .artworkPalette
        Task.detached(priority: .utility) {
            let image = ArtworkImagePipeline.image(from: artworkBase64)
            let extractedStops = extractsPalette
                ? RemoteArtworkGradientExtractor.stops(from: image)
                : RemoteArtworkGradientExtractor.fallbackStops

            await MainActor.run {
                guard decodeID == requestID else { return }
                withAnimation(.easeInOut(duration: reduceMotion ? 0.15 : 0.45)) {
                    artwork = image
                    stops = extractedStops
                }
            }
        }
    }
}

/// Remote の既定「代表色」背景で使う、ジャケットからの色抽出処理。
private struct RemoteArtworkGradientStop: Equatable {
    let color: Color
    let location: UnitPoint

    nonisolated init(color: Color, location: UnitPoint) {
        self.color = color
        self.location = location
    }
}

private enum RemoteArtworkGradientExtractor {
    nonisolated static let fallbackStops: [RemoteArtworkGradientStop] = [
        .init(color: Color(red: 0.20, green: 0.22, blue: 0.35), location: UnitPoint(x: 0.15, y: 0.12)),
        .init(color: Color(red: 0.40, green: 0.18, blue: 0.24), location: UnitPoint(x: 0.82, y: 0.28)),
        .init(color: Color(red: 0.10, green: 0.12, blue: 0.18), location: UnitPoint(x: 0.50, y: 0.90))
    ]

    nonisolated static func stops(from image: UIImage?) -> [RemoteArtworkGradientStop] {
        guard let image else {
            return fallbackStops
        }

        let samples = samplePixels(from: image, maxDimension: 72)
        guard !samples.isEmpty else { return fallbackStops }

        let existingStops = representativeStops(from: samples)
        guard let edgeStop = dominantEdgeStop(from: samples) else { return existingStops }
        return [edgeStop] + Array(existingStops.prefix(2))
    }

    nonisolated private static func representativeStops(from samples: [PixelSample]) -> [RemoteArtworkGradientStop] {
        let vibrantSamples = samples.filter {
            $0.saturation >= 0.18 && $0.brightness >= 0.12 && $0.brightness <= 0.90
        }
        guard vibrantSamples.count >= max(24, samples.count / 24) else {
            return neutralStops(from: samples)
        }

        var buckets: [Int: ColorBucket] = [:]
        for sample in vibrantSamples {
            let hueBucket = min(23, Int(sample.hue * 24))
            let saturationBucket = min(3, Int(sample.saturation * 4))
            let brightnessBucket = min(3, Int(sample.brightness * 4))
            let key = (hueBucket << 8) | (saturationBucket << 4) | brightnessBucket
            buckets[key, default: ColorBucket()].add(sample)
        }

        let candidates = buckets.values.map(\.candidate).sorted { $0.score > $1.score }
        var selected: [ColorCandidate] = []
        for candidate in candidates {
            let distinct = selected.allSatisfy { existing in
                hueDistance(existing.hue, candidate.hue) >= 0.07 || rgbDistance(existing, candidate) >= 0.20
            }
            if distinct { selected.append(candidate) }
            if selected.count == 3 { break }
        }

        if selected.count == 1 {
            selected.append(selected[0].adjusted(
                brightnessScale: 0.64,
                saturationScale: 0.95,
                location: UnitPoint(x: 0.72, y: 0.86)
            ))
        }

        if selected.count >= 2 {
            while selected.count < 3 {
                let source = selected[selected.count % 2]
                selected.append(source.adjusted(
                    brightnessScale: 0.42,
                    saturationScale: 0.82,
                    location: UnitPoint(x: 0.50, y: 0.94)
                ))
            }
            return selected.prefix(3).map(\.stop)
        }

        return neutralStops(from: samples)
    }

    /// 画像の外周10%だけを集計し、最も多い色群を背景の主色にする。
    nonisolated private static func dominantEdgeStop(from samples: [PixelSample]) -> RemoteArtworkGradientStop? {
        var buckets: [Int: ColorBucket] = [:]
        for sample in samples where sample.x <= 0.10 || sample.x >= 0.90 || sample.y <= 0.10 || sample.y >= 0.90 {
            let red = min(5, Int(sample.red * 6))
            let green = min(5, Int(sample.green * 6))
            let blue = min(5, Int(sample.blue * 6))
            let key = (red * 36) + (green * 6) + blue
            buckets[key, default: ColorBucket()].add(sample)
        }
        guard let dominant = buckets.values.map(\.candidate).max(by: { $0.count < $1.count }) else {
            return nil
        }

        // 無彩色のフチも元の色味のまま使い、明るいフチは文字が読める明度に抑える。
        let brightnessScale = min(1, 0.82 / max(dominant.brightness, 0.01))
        return .init(
            color: Color(
                red: dominant.red * brightnessScale,
                green: dominant.green * brightnessScale,
                blue: dominant.blue * brightnessScale
            ),
            location: UnitPoint(x: 0.50, y: 0.38)
        )
    }

    nonisolated private static func neutralStops(from samples: [PixelSample]) -> [RemoteArtworkGradientStop] {
        let averageBrightness = samples.reduce(CGFloat(0)) { $0 + $1.brightness } / CGFloat(max(samples.count, 1))
        if averageBrightness > 0.72 {
            return [
                .init(color: Color(red: 0.78, green: 0.82, blue: 0.88), location: UnitPoint(x: 0.16, y: 0.10)),
                .init(color: Color(red: 0.50, green: 0.56, blue: 0.64), location: UnitPoint(x: 0.86, y: 0.30)),
                .init(color: Color(red: 0.18, green: 0.21, blue: 0.27), location: UnitPoint(x: 0.52, y: 0.92))
            ]
        }
        if averageBrightness < 0.28 {
            return [
                .init(color: Color(red: 0.20, green: 0.22, blue: 0.28), location: UnitPoint(x: 0.14, y: 0.16)),
                .init(color: Color(red: 0.08, green: 0.10, blue: 0.14), location: UnitPoint(x: 0.82, y: 0.34)),
                .init(color: Color(red: 0.01, green: 0.02, blue: 0.04), location: UnitPoint(x: 0.50, y: 0.92))
            ]
        }
        return [
            .init(color: Color(red: 0.44, green: 0.48, blue: 0.55), location: UnitPoint(x: 0.16, y: 0.12)),
            .init(color: Color(red: 0.24, green: 0.27, blue: 0.34), location: UnitPoint(x: 0.84, y: 0.30)),
            .init(color: Color(red: 0.09, green: 0.11, blue: 0.16), location: UnitPoint(x: 0.50, y: 0.92))
        ]
    }

    nonisolated private static func hueDistance(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
        let distance = abs(a - b)
        return min(distance, 1 - distance)
    }

    nonisolated private static func rgbDistance(_ a: ColorCandidate, _ b: ColorCandidate) -> CGFloat {
        let red = a.red - b.red
        let green = a.green - b.green
        let blue = a.blue - b.blue
        return sqrt((red * red) + (green * green) + (blue * blue))
    }

    nonisolated private static func samplePixels(from image: UIImage, maxDimension: Int) -> [PixelSample] {
        guard let cgImage = image.cgImage else { return [] }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return [] }

        let scale = min(CGFloat(maxDimension) / CGFloat(width), CGFloat(maxDimension) / CGFloat(height))
        let targetWidth = max(1, Int(CGFloat(width) * min(scale, 1)))
        let targetHeight = max(1, Int(CGFloat(height) * min(scale, 1)))
        let bytesPerPixel = 4
        let bytesPerRow = bytesPerPixel * targetWidth
        var raw = [UInt8](repeating: 0, count: targetHeight * bytesPerRow)
        guard let context = CGContext(
            data: &raw,
            width: targetWidth,
            height: targetHeight,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return [] }

        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))

        var samples: [PixelSample] = []
        samples.reserveCapacity(targetWidth * targetHeight)
        for y in 0..<targetHeight {
            for x in 0..<targetWidth {
                let index = (y * bytesPerRow) + (x * bytesPerPixel)
                let alpha = CGFloat(raw[index + 3]) / 255
                guard alpha >= 0.2 else { continue }
                samples.append(PixelSample(
                    red: CGFloat(raw[index]) / 255,
                    green: CGFloat(raw[index + 1]) / 255,
                    blue: CGFloat(raw[index + 2]) / 255,
                    x: CGFloat(x) / CGFloat(max(targetWidth - 1, 1)),
                    y: CGFloat(y) / CGFloat(max(targetHeight - 1, 1))
                ))
            }
        }
        return samples
    }

    private struct PixelSample {
        let red: CGFloat
        let green: CGFloat
        let blue: CGFloat
        let x: CGFloat
        let y: CGFloat

        nonisolated init(red: CGFloat, green: CGFloat, blue: CGFloat, x: CGFloat, y: CGFloat) {
            self.red = red
            self.green = green
            self.blue = blue
            self.x = x
            self.y = y
        }

        nonisolated var hue: CGFloat { hsb.hue }
        nonisolated var saturation: CGFloat { hsb.saturation }
        nonisolated var brightness: CGFloat { hsb.brightness }

        nonisolated private var hsb: (hue: CGFloat, saturation: CGFloat, brightness: CGFloat) {
            let maximum = max(red, max(green, blue))
            let minimum = min(red, min(green, blue))
            let delta = maximum - minimum
            guard delta > 0.0001 else { return (0, 0, maximum) }

            let hue: CGFloat
            if maximum == red {
                hue = ((green - blue) / delta).truncatingRemainder(dividingBy: 6) / 6
            } else if maximum == green {
                hue = (((blue - red) / delta) + 2) / 6
            } else {
                hue = (((red - green) / delta) + 4) / 6
            }
            return (hue < 0 ? hue + 1 : hue, maximum == 0 ? 0 : delta / maximum, maximum)
        }
    }

    private struct ColorBucket {
        private var red: CGFloat = 0
        private var green: CGFloat = 0
        private var blue: CGFloat = 0
        private var x: CGFloat = 0
        private var y: CGFloat = 0
        private var count: CGFloat = 0

        nonisolated init() {}

        nonisolated mutating func add(_ sample: PixelSample) {
            red += sample.red
            green += sample.green
            blue += sample.blue
            x += sample.x
            y += sample.y
            count += 1
        }

        nonisolated var candidate: ColorCandidate {
            let count = max(count, 1)
            let sample = PixelSample(red: red / count, green: green / count, blue: blue / count, x: x / count, y: y / count)
            let saturationWeight = 0.45 + sample.saturation * 1.75
            let brightnessWeight = 1 - min(abs(sample.brightness - 0.56), 0.48) * 0.55
            return ColorCandidate(
                red: sample.red,
                green: sample.green,
                blue: sample.blue,
                hue: sample.hue,
                saturation: sample.saturation,
                brightness: sample.brightness,
                location: UnitPoint(x: min(max(sample.x, 0), 1), y: min(max(sample.y, 0), 1)),
                count: count,
                score: count * saturationWeight * brightnessWeight
            )
        }
    }

    private struct ColorCandidate {
        let red: CGFloat
        let green: CGFloat
        let blue: CGFloat
        let hue: CGFloat
        let saturation: CGFloat
        let brightness: CGFloat
        let location: UnitPoint
        let count: CGFloat
        let score: CGFloat

        nonisolated init(
            red: CGFloat,
            green: CGFloat,
            blue: CGFloat,
            hue: CGFloat,
            saturation: CGFloat,
            brightness: CGFloat,
            location: UnitPoint,
            count: CGFloat,
            score: CGFloat
        ) {
            self.red = red
            self.green = green
            self.blue = blue
            self.hue = hue
            self.saturation = saturation
            self.brightness = brightness
            self.location = location
            self.count = count
            self.score = score
        }

        nonisolated var stop: RemoteArtworkGradientStop {
            let saturation = min(max(saturation * 1.16, 0.20), 0.92)
            let brightness = min(max(brightness, 0.18), 0.82)
            return .init(
                color: Color(uiColor: UIColor(hue: hue, saturation: saturation, brightness: brightness, alpha: 1)),
                location: location
            )
        }

        nonisolated func adjusted(brightnessScale: CGFloat, saturationScale: CGFloat, location: UnitPoint) -> ColorCandidate {
            ColorCandidate(
                red: red,
                green: green,
                blue: blue,
                hue: hue,
                saturation: min(max(saturation * saturationScale, 0.18), 0.9),
                brightness: min(max(brightness * brightnessScale, 0.10), 0.78),
                location: location,
                count: count * 0.5,
                score: score * 0.5
            )
        }
    }
}

extension Color {
    /// `#RRGGBB`で保存したLite背景色をSwiftUIのColorへ復元する。
    init(liteBackgroundHex: String) {
        let sanitized = liteBackgroundHex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var value: UInt64 = 0
        Scanner(string: sanitized).scanHexInt64(&value)
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }

    /// ColorPickerの値を、UserDefaultsで安定して保存できる不透明な16進RGBへ変換する。
    var liteBackgroundHex: String {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 1
        UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return String(
            format: "#%02lX%02lX%02lX",
            Int((red * 255).rounded()),
            Int((green * 255).rounded()),
            Int((blue * 255).rounded())
        )
    }

    /// WCAG相当の相対輝度で、Deck上の文字を黒系にするべき背景かを判断する。
    var isLightLiteBackground: Bool {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 1
        UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let luminance = red * 0.2126 + green * 0.7152 + blue * 0.0722
        return luminance > 0.58
    }
}
