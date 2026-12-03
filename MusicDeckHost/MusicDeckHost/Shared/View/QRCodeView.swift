import SwiftUI

/// 文字列ペイロードを QR コード画像として表示します。
struct QRCodeView: View {
    let payload: String

    var body: some View {
        // 接続用 URL をその場で画像化し、失敗時はユーザーに分かる文言を出します。
        if let image = QRCodeGenerator.generate(from: payload) {
            Image(nsImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
        } else {
            Text("QR生成失敗")
        }
    }
}
