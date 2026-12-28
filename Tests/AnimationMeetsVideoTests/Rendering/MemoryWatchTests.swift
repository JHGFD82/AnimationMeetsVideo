import CoreImage
import Foundation
import os
import Testing
@testable import AnimationMeetsVideo

/// A warning that memory is low reaches every cache of pictures (F183 in
/// code-review-notes.md). Each test has a watch of its own: the shared one
/// would empty the caches of tests running beside it.
struct MemoryWatchTests {
    private final class Owner {}

    @Test func aWarningEmptiesTheCachesStillThere() {
        let watch = MemoryWatch()
        let emptied = OSAllocatedUnfairLock(initialState: [String]())
        let kept = Owner()
        watch.add(kept) { emptied.withLock { $0.append("kept") } }
        do {
            let gone = Owner()
            watch.add(gone) { emptied.withLock { $0.append("gone") } }
            #expect(watch.watches(gone))
        }
        watch.memoryIsLow()
        withExtendedLifetime(kept) {}
        #expect(emptied.withLock { $0 } == ["kept"])
    }

    @MainActor @Test func everyPictureCacheHearsIt() {
        let clips = ClipPictureCache(budget: 1 << 20)
        let scrub = ScrubCache()
        #expect(MemoryWatch.shared.watches(clips))
        #expect(MemoryWatch.shared.watches(scrub))
        #expect(MemoryWatch.shared.watches(StillImages.shared))
    }

    /// The time a watch goes by, moved by the test.
    private final class Time: Sendable {
        private let seconds = OSAllocatedUnfairLock(initialState: 1000.0)
        var now: Double { seconds.withLock { $0 } }
        func pass(_ more: Double) { seconds.withLock { $0 += more } }
    }

    // F243: a warning emptied every cache, which filled again at once.
    @Test func eachWarningHasThemKeepHalfAndACriticalOneNothing() {
        let time = Time()
        let watch = MemoryWatch(now: { time.now })
        let asked = OSAllocatedUnfairLock(initialState: [MemoryWatch.Relief]())
        let owner = Owner()
        watch.add(owner, relieve: { relief in asked.withLock { $0.append(relief) } })
        #expect(watch.share == 1 && watch.quietLeft == 0)
        for _ in 0..<3 { watch.memoryIsShort() }
        watch.memoryIsLow()
        withExtendedLifetime(owner) {}
        #expect(asked.withLock { $0 } == [.trim(to: 0.5), .trim(to: 0.25), .trim(to: 0.25), .empty])
        #expect(watch.share == 0.25)
    }

    @Test func afterAWarningNothingIsMadeAheadForAWhileAndTheShareGrowsBack() {
        let time = Time()
        let watch = MemoryWatch(now: { time.now })
        watch.memoryIsLow()
        #expect(watch.quietLeft == MemoryWatch.quietSeconds)
        time.pass(MemoryWatch.quietSeconds)
        #expect(watch.quietLeft == 0 && watch.share == 0.25)
        time.pass(MemoryWatch.recoverySeconds)
        #expect(watch.share == 0.5)
        time.pass(MemoryWatch.recoverySeconds)
        #expect(watch.share == 1)
    }

    @Test func theShareStaysDownUntilTheSystemSaysItIsOver() {
        let time = Time()
        let watch = MemoryWatch(now: { time.now })
        watch.pressureChanged(to: .warning)
        time.pass(MemoryWatch.recoverySeconds * 10)
        #expect(watch.share == 0.5)
        watch.pressureChanged(to: .normal)
        #expect(watch.share == 0.5)
        time.pass(MemoryWatch.recoverySeconds)
        #expect(watch.share == 1)
    }

    @MainActor @Test func theAppHoldingTooMuchTrimsOnceForAsLongAsItDoes() {
        let time = Time()
        let watch = MemoryWatch(now: { time.now })
        let asked = OSAllocatedUnfairLock(initialState: [MemoryWatch.Relief]())
        let owner = Owner()
        watch.add(owner, relieve: { relief in asked.withLock { $0.append(relief) } })
        var held: UInt64 = 50
        let keeper = MemoryKeeper(watch: watch, limit: 100, footprint: { held })
        keeper.look()
        #expect(watch.share == 1)
        held = 101
        for _ in 0..<20 {
            keeper.look()
            time.pass(10)
        }
        #expect(asked.withLock { $0 } == [.trim(to: 0.5)])
        // Drawing ahead goes on, within half.
        #expect(watch.share == 0.5 && watch.quietLeft == 0)
        held = 50
        keeper.look()
        time.pass(MemoryWatch.recoverySeconds)
        #expect(watch.share == 1)
        withExtendedLifetime(owner) {}
    }

    @Test func theAppCanTellWhatItHolds() {
        #expect(MemoryKeeper.footprint > 1 << 20)
    }

    /// The watch holds no cache: an export's goes with the export.
    @Test func aCacheWatchedIsLetGo() {
        weak var cache: ClipPictureCache?
        do {
            let made = ClipPictureCache(budget: 1 << 20)
            cache = made
            #expect(cache != nil)
        }
        #expect(cache == nil)
    }
}
