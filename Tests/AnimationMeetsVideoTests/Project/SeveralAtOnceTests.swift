import CoreMedia
import Foundation
import os
import Testing
@testable import AnimationMeetsVideo

/// Files read several at once as a project opens and its first build
/// starts (docs/code-review-notes.md, F198).
struct SeveralAtOnceTests {
    @Test func valuesComeInOrderAndNoMoreRunThanAsked() async {
        let running = OSAllocatedUnfairLock(initialState: (now: 0, most: 0))
        let values = await severalAtOnce(Array(0..<40), width: 4) { item in
            running.withLock { $0.now += 1; $0.most = max($0.most, $0.now) }
            // The first of them end last.
            for _ in 0..<(40 - item) { await Task.yield() }
            running.withLock { $0.now -= 1 }
            return item * 2
        }
        #expect(values == (0..<40).map { $0 * 2 })
        #expect(running.withLock { $0.most } <= 4)
        #expect(await severalAtOnce([Int]()) { $0 }.isEmpty)
        // Each is counted as it is done.
        var counts: [Int] = []
        _ = await severalAtOnce(Array(0..<10), onDone: { counts.append($0) }) { $0 }
        #expect(counts == Array(1...10))
    }

    /// What a build has read for it ahead: the files its timeline and those
    /// nested in it play, and no others.
    @Test func theFilesATimelinePlaysAreThoseOfItsNestedOnesToo() throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        func media(_ name: String) -> MediaClip {
            MediaClip(
                name: name, kind: .video, url: fixture.directory.appending(path: name),
                duration: CMTime(value: 10, timescale: 1), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
            )
        }
        let inner = media("inner.mov"), outer = media("outer.mov"), unused = media("unused.mov")
        let first = fixture.project.importClip(inner, intoTimeline: fixture.timelineID)
        let placed = try #require(first)
        let nested = fixture.project.nestClips([placed.clipID], in: fixture.timelineID, named: "Inside")
        #expect(nested != nil)
        _ = fixture.project.importClip(outer, intoTimeline: fixture.timelineID)
        fixture.project.clips.append(unused)
        let files = fixture.project.filesPlayed(in: fixture.timelineID)
        #expect(files == Set([inner, outer].compactMap(\.url)))
    }
}
