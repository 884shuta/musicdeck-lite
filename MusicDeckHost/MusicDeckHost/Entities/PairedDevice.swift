import Foundation

/// 一度ペアリングした iPhone と、その認可トークンを保存するモデルです。
struct PairedDevice: Codable, Identifiable {
    let id: UUID
    var token: String
    var displayName: String
    var createdAt: Date
}
