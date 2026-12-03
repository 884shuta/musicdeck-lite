import Testing
@testable import MusicDeckLite_for_iPhone

@MainActor
struct LiteIconUpgradeTests {
    private func slot(_ index: Int, target: String = "/Applications/Music.app", image: String = "preview") -> LiteAppSlot {
        LiteAppSlot(slot: index, title: "Music", target: target, iconDataBase64: image)
    }

    @Test func upgradesSurviveRepeatedPreviewsAndRejectChangedAssignments() throws {
        var state = LiteIconUpgradeState()
        let original = slot(0)
        _ = state.update([original])
        let candidate = state.nextRequest(where: { _ in true })
        let request = try #require(candidate)
        #expect(state.accept("full", for: request)[0].iconDataBase64 == "full")
        #expect(state.update([original])[0].iconDataBase64 == "full")
        #expect(state.nextRequest(where: { _ in true }) == nil)
        let replacement = slot(0, target: "/Applications/Safari.app")
        #expect(state.update([replacement])[0].iconDataBase64 == "preview")
        #expect(state.accept("stale", for: request)[0] == replacement)
        #expect(state.nextRequest(where: { _ in true }) == replacement)
        _ = state.update([])
        #expect(state.accept("stale", for: replacement)[0] == .empty(slot: 0))
    }

    @Test func changedPreviewInvalidatesUpgradeEvenForSameApplication() {
        var state = LiteIconUpgradeState()
        let original = slot(0)
        _ = state.update([original])
        _ = state.accept("full", for: original)
        let updated = slot(0, image: "new-preview")
        #expect(state.update([updated])[0] == updated)
        #expect(state.accept("stale", for: original)[0] == updated)
    }

    @Test func requestsAreSequentialWithBoundedFairRetries() {
        var state = LiteIconUpgradeState()
        _ = state.update([slot(0), slot(1), slot(2, image: "already-full")])
        let needsUpgrade: (LiteAppSlot) -> Bool = { $0.iconDataBase64 != "already-full" }
        #expect(state.nextRequest(where: needsUpgrade)?.slot == 0)
        #expect(state.nextRequest(where: needsUpgrade)?.slot == 1)
        #expect(state.nextRequest(where: needsUpgrade)?.slot == 0)
        #expect(state.nextRequest(where: needsUpgrade)?.slot == 1)
        #expect(state.nextRequest(where: needsUpgrade) == nil)
    }
}
