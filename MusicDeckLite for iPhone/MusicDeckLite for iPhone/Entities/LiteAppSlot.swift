import Foundation

struct LiteAppSlot: Codable, Equatable, Identifiable {
    let slot: Int
    let title: String?
    let target: String?
    let iconDataBase64: String?

    var id: Int { slot }

    var isConfigured: Bool {
        let safeTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let safeTarget = target?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !safeTitle.isEmpty && !safeTarget.isEmpty
    }

    static let slotCount = 8

    var displayTitle: String {
        let safeTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return safeTitle.isEmpty ? "アプリ" : safeTitle
    }

    static func empty(slot: Int) -> LiteAppSlot {
        LiteAppSlot(slot: slot, title: nil, target: nil, iconDataBase64: nil)
    }

    static let emptySlots = (0..<slotCount).map { empty(slot: $0) }

    /// 不正な番号や重複があっても、Deck上の8枠へ安全に正規化します。
    static func normalized(_ slots: [LiteAppSlot]) -> [LiteAppSlot] {
        let slotsByIndex = Dictionary(slots.map { ($0.slot, $0) }, uniquingKeysWith: { _, latest in latest })
        return (0..<slotCount).map { slotsByIndex[$0] ?? empty(slot: $0) }
    }
}

struct ServerMessage: Decodable {
    let type: String
    let requestID: String?
    let success: Bool?
    let token: String?
    let message: String?
    let code: String?
    let track: TrackInfo?
    let title: String?
    let artist: String?
    let album: String?
    let artworkBase64: String?
    let slots: [LiteAppSlot]?
    let appSlot: LiteAppSlot?
    let supportsIconUpgrade: Bool?
}

/// Host の protocol v2 と共通の 1 byte frame type。
