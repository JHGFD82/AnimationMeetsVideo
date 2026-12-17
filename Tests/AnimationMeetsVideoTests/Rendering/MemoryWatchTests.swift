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
