import Foundation
import Testing
@testable import AnimationMeetsVideo

/// How an export tells a mix read whole from one that stopped short
/// (F141, code-review-notes.md), without rejecting reads that are whole:
/// a last buffer that runs past the end, a track with no sound in the
/// range, buffers without a time.
struct AudioMixFaultsTests {
    @Test func aTrackReadToItsEndPasses() throws {
        let faults = AudioMixFaults()
        let reach = faults.reach(start: 0, end: 2)
        for buffer in 1...24 { reach.reach(Double(buffer) * 4096 / 48_000) }
        #expect(faults.shortTracks().isEmpty)
        try faults.check()
    }

    @Test func aTrackThatStoppedShortFails() {
        let faults = AudioMixFaults()
        let reach = faults.reach(start: 0, end: 2)
        reach.reach(0.1)
        #expect(faults.shortTracks().count == 1)
        #expect(throws: CompositionError.self) { try faults.check() }
    }

    @Test func aLastBufferRunningPastTheEndPasses() throws {
        let faults = AudioMixFaults()
        let reach = faults.reach(start: 0, end: 1.037)
        reach.reach(1.0)
        reach.reach(1.0 + 4096 / 48_000)
        try faults.check()
    }

    /// What a hold after the source audio leaves: a stamp hundreds of
    /// seconds on, which must not count as having got there.
    @Test func aStampWellPastTheEndFailsRatherThanCountingAsReached() {
        let faults = AudioMixFaults()
        let reach = faults.reach(start: 0, end: 2)
        reach.reach(0.1)
        reach.reach(628.65)
        #expect(reach.reached == 0.1)
        #expect(throws: CompositionError.self) { try faults.check() }
    }

    @Test func buffersWithoutATimeAreNeitherProgressNorFault() throws {
        let faults = AudioMixFaults()
        let unjudged = faults.reach(start: 0, end: 2)
        unjudged.reach(.nan)
        unjudged.reach(.infinity)
        // Can't be judged, so isn't failed.
        try faults.check()
        // Beside timed ones, the timed ones decide.
        let judged = faults.reach(start: 0, end: 2)
        judged.reach(.nan)
        judged.reach(0.5)
        #expect(faults.shortTracks().count == 1)
    }

    @Test func aTrackNeverHandedSoundInTheRangeFails() {
        let faults = AudioMixFaults()
        _ = faults.reach(start: 0, end: 2)
        #expect(throws: CompositionError.self) { try faults.check() }
    }

    @Test func aTrackWithNoSoundInTheRangeIsNotAskedToGetAnywhere() throws {
        let faults = AudioMixFaults()
        _ = faults.reach(start: 0, end: 1)
        _ = faults.reach(start: 5, end: 6)
        try faults.check(from: 2, through: 4)
    }

    @Test func aReadEndingBeforeTheTrackNeedsOnlyGetThere() throws {
        let faults = AudioMixFaults()
        let reach = faults.reach(start: 0.5, end: 10)
        reach.reach(3.0)
        try faults.check(through: 3)
        #expect(throws: CompositionError.self) { try faults.check(through: 5) }
    }

    /// A retimed track's stamps run short or past its end with the speed,
    /// and it is handed 85% to 97% of its length's frames: judged by its
    /// frames, against half its length.
    @Test func aRetimedTrackIsJudgedByItsFramesAlone() throws {
        let faults = AudioMixFaults()
        let whole = faults.reach(start: 0, end: 0.1, retimed: true)
        whole.reach(1.0966)
        whole.handed(4096, at: 48_000)
        try faults.check()
        let short = faults.reach(start: 0, end: 2, retimed: true)
        short.reach(1.9)
        short.handed(4096 * 9, at: 48_000)
        #expect(faults.shortTracks().count == 1)
    }

    @Test func aRecordedFaultFails() {
        let faults = AudioMixFaults()
        let reach = faults.reach(start: 0, end: 1)
        reach.reach(1)
        faults.record()
        #expect(throws: CompositionError.self) { try faults.check() }
    }
}
