import AppKit
import CoreImage.CIFilterBuiltins

/// Core Image の QR フィルタを使って、接続用ペイロードを NSImage に変換します。
enum QRCodeGenerator {
    static func generate(from string: String) -> NSImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }

        // 標準の白黒 QR に着色し、画面で読み取りやすいよう拡大してから画像化します。
        let colorFilter = CIFilter.falseColor()
        colorFilter.inputImage = output
        colorFilter.color0 = CIColor.black
        colorFilter.color1 = CIColor.white

        guard let colored = colorFilter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cgImage = context.createCGImage(colored, from: colored.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: .init(width: 300, height: 300))
    }
}
