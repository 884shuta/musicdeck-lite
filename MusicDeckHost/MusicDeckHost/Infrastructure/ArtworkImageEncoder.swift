import AppKit
import Foundation

/// 任意形式の取得画像を、iPhone が読めるサイズ制限付き PNG/JPEG へ正規化します。
enum ArtworkImageEncoder {
    static func encodeForRemote(
        _ sourceData: Data,
        maxDataLength: Int = MusicDeckArtworkLimits.maxImageDataLength,
        maxPixelDimension: Int = MusicDeckArtworkLimits.maxPixelDimension
    ) -> Data? {
        guard maxDataLength > 0,
              maxPixelDimension > 0,
              let image = NSImage(data: sourceData),
              let sourceImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }

        let sourceMaxDimension = max(sourceImage.width, sourceImage.height)
        guard sourceMaxDimension > 0 else { return nil }

        let preservesAlpha = sourceImage.alphaInfo == .first
            || sourceImage.alphaInfo == .last
            || sourceImage.alphaInfo == .premultipliedFirst
            || sourceImage.alphaInfo == .premultipliedLast

        var targetMaxDimension = min(sourceMaxDimension, maxPixelDimension)
        let minimumDimension = min(sourceMaxDimension, min(maxPixelDimension, MusicDeckArtworkLimits.minimumPixelDimension))

        while targetMaxDimension >= minimumDimension {
            let scale = CGFloat(targetMaxDimension) / CGFloat(sourceMaxDimension)
            let width = max(Int((CGFloat(sourceImage.width) * scale).rounded()), 1)
            let height = max(Int((CGFloat(sourceImage.height) * scale).rounded()), 1)

            guard let resized = resizedImage(
                sourceImage,
                width: width,
                height: height,
                preservesAlpha: preservesAlpha
            ) else {
                return nil
            }

            let representation = NSBitmapImageRep(cgImage: resized)
            if preservesAlpha {
                if let png = representation.representation(using: .png, properties: [:]),
                   png.count <= maxDataLength {
                    return png
                }
            } else {
                for quality in [0.88, 0.82, 0.75, 0.68] {
                    if let jpeg = representation.representation(
                        using: .jpeg,
                        properties: [.compressionFactor: quality]
                    ),
                    jpeg.count <= maxDataLength {
                        return jpeg
                    }
                }
            }

            let nextDimension = Int((Double(targetMaxDimension) * 0.8).rounded(.down))
            guard nextDimension < targetMaxDimension else { break }
            targetMaxDimension = nextDimension
        }

        return nil
    }

    private static func resizedImage(
        _ sourceImage: CGImage,
        width: Int,
        height: Int,
        preservesAlpha: Bool
    ) -> CGImage? {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let alphaInfo: CGImageAlphaInfo = preservesAlpha ? .premultipliedLast : .noneSkipLast
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.union(
            CGBitmapInfo(rawValue: alphaInfo.rawValue)
        )
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            return nil
        }

        context.interpolationQuality = .high
        context.draw(sourceImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
