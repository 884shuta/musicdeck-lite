import Foundation
import Testing
@testable import MusicDeckHost

@MainActor
struct MusicPlaybackResponsivenessTests {
    @Test func slowMusicWorkDoesNotBlockTheMainQueueUsedByBluetooth() async {
        let queue = DispatchQueue(label: "MusicDeckTests.slowPlayer")
        let releaseWorker = DispatchSemaphore(value: 0)
        let mainResponded = DispatchSemaphore(value: 0)
        let result = WaitResult()
        queue.async { releaseWorker.wait() }
        // Release after a bounded wait even if a regression blocks the main queue.
        DispatchQueue.global().async {
            result.set(mainResponded.wait(timeout: .now() + 2) == .success)
            releaseWorker.signal()
        }
        var expected = TrackInfo.empty
        expected.title = "New track"
        let sample = expected
        let music = MusicController(scriptQueue: queue, nowPlayingReader: { _, _ in sample })
        let fetched: TrackInfo = await withCheckedContinuation { continuation in
            music.execute(command: "unsupported-test-command")
            music.fetchNowPlayingAsync(previousTrackID: nil, promptIfNeeded: false) { track, _ in
                continuation.resume(returning: track)
            }
            DispatchQueue.main.async { mainResponded.signal() }
        }
        #expect(result.get())
        #expect(fetched == expected)
    }
}

private final class WaitResult: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set(_ value: Bool) { lock.lock(); self.value = value; lock.unlock() }
    func get() -> Bool { lock.lock(); defer { lock.unlock() }; return value }
}
