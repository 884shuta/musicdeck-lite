import Foundation

/// 元の枠データを識別子として、高画質版を保持し、古い応答や再同期による劣化を防ぎます。
struct LiteIconUpgradeState {
    private var sources = LiteAppSlot.emptySlots
    private var images: [Int: String] = [:]
    private var attempts: [Int: Int] = [:]

    var slots: [LiteAppSlot] {
        sources.map { source in
            LiteAppSlot(slot: source.slot, title: source.title, target: source.target,
                        iconDataBase64: images[source.slot] ?? source.iconDataBase64)
        }
    }

    mutating func update(_ incoming: [LiteAppSlot]) -> [LiteAppSlot] {
        let normalized = LiteAppSlot.normalized(incoming)
        for source in normalized where source != sources[source.slot] {
            images[source.slot] = nil
            attempts[source.slot] = nil
        }
        sources = normalized
        return slots
    }

    /// 全枠を先に一巡し、応答しなかった枠は一度だけ再試行します。
    mutating func nextRequest(where needsUpgrade: (LiteAppSlot) -> Bool) -> LiteAppSlot? {
        let candidates = sources.filter {
            $0.isConfigured && images[$0.slot] == nil && attempts[$0.slot, default: 0] < 2 && needsUpgrade($0)
        }
        guard let source = candidates.min(by: {
            let left = attempts[$0.slot, default: 0]
            let right = attempts[$1.slot, default: 0]
            return left == right ? $0.slot < $1.slot : left < right
        }) else { return nil }
        attempts[source.slot, default: 0] += 1
        return source
    }

    mutating func accept(_ image: String, for source: LiteAppSlot) -> [LiteAppSlot] {
        guard sources.contains(source) else { return slots }
        images[source.slot] = image
        return slots
    }
}
