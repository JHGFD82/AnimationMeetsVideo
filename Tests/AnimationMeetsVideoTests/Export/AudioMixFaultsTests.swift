import Foundation
import Testing
@testable import AnimationMeetsVideo

/// How an export tells a mix read whole from one that stopped short
/// (F141, code-review-notes.md), without rejecting reads that are whole:
/// a last buffer that runs past the end, a track with no sound in the
/// range, buffers without a time, a retimed track's stamps running on
/// with its speed, a read starting partway.
struct AudioMixFaultsTests {
    static let buffer = 4096.0 / 48_000

    /// Hands `reach` buffers from `start` up to `end` seconds, each
    /// stamped where it ends, or with `stamp` instead when given.
    private func read(_ reach: AudioMixFaults.Reach, from start: Double = 0, to end: Double, stamp: Double? = nil) {
        var at = start
        while at < end - 1e-9 {
            let frames = min(4096, Int(((end - at) * 48_000).rounded(.up)))
            at += Double(frames) / 48_000
            reach.reach(stamp ?? at)
            reach.handed(frames, at: 48_000)
        }
    }

    @Test func aTrackReadToItsEndPasses() throws {
        let faults = AudioMixFaults()
        read(faults.reach(start: 0, end: 2), to: 2)
        #expect(faults.shortTracks().isEmpty)
        try faults.check()
    }

    @Test func aTrackThatStoppedShortFails() {
        let faults = AudioMixFaults()
        read(faults.reach(start: 0, end: 2), to: 0.1)
        #expect(faults.shortTracks().count == 1)
        #expect(throws: CompositionError.self) { try faults.check() }
    }

    @Test func aLastBufferRunningPastTheEndPasses() throws {
        let faults = AudioMixFaults()
        read(faults.reach(start: 0, end: 1.037), to: 1.0 + Self.buffer)
        try faults.check()
    }

    /// What a hold after the source audio leaves: a stamp hundreds of
    /// seconds on, which must not count as having got there.
    @Test func aStampWellPastTheEndFailsRatherThanCountingAsReached() {
        let faults = AudioMixFaults()
        let reach = faults.reach(start: 0, end: 2)
        read(reach, to: 0.1)
        read(reach, from: 0.1, to: 2, stamp: 628.65)
        #expect(reach.reached < 0.2)
        #expect(throws: CompositionError.self) { try faults.check() }
    }

    /// Without a time, its frames still say how far it got.
    @Test func buffersWithoutATimeAreJudgedByTheirFrames() throws {
        let faults = AudioMixFaults()
        read(faults.reach(start: 0, end: 2), to: 2, stamp: .nan)
        try faults.check()
        let short = faults.reach(start: 0, end: 2)
        read(short, to: 0.5, stamp: .infinity)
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
        read(faults.reach(start: 0.5, end: 10), to: 3)
        try faults.check(through: 3)
        #expect(throws: CompositionError.self) { try faults.check(through: 5) }
    }

    /// Its frames are counted from the read's first, not the composition's.
    @Test func aReadStartingPartwayIsHandedFromItsStart() throws {
        let faults = AudioMixFaults()
        read(faults.reach(start: 0, end: 20, stretches: [.init(start: 0, end: 20, rate: 0.5)]), from: 15, to: 20)
        try faults.check(from: 15)
        let own = AudioMixFaults()
        read(own.reach(start: 0, end: 20), from: 15, to: 20)
        try own.check(from: 15)
    }

    /// The hole the half-length rule left (F141): a retimed track whose
    /// read stopped three quarters of the way was saved.
    @Test func aRetimedTrackStoppingThreeQuartersOfTheWayFails() {
        let faults = AudioMixFaults()
        read(faults.reach(start: 0, end: 4, stretches: [.init(start: 0, end: 4, rate: 0.5)]), to: 3)
        #expect(faults.shortTracks().count == 1)
        #expect(throws: CompositionError.self) { try faults.check() }
    }

    /// Its stamps run on past its sound with its speed, through the drain:
    /// measured 11.2 s at 32 times. Not a fault; hundreds of seconds is.
    @Test func aRetimedTracksStampsMayRunOnWithItsSpeed() throws {
        let faults = AudioMixFaults()
        let fast = faults.reach(start: 0, end: 2, stretches: [.init(start: 0, end: 2, rate: 32)])
        read(fast, to: 2)
        read(fast, from: 2, to: 2.25, stamp: 13.2)
        try faults.check()
        let held = AudioMixFaults()
        let reach = held.reach(start: 0, end: 2, stretches: [.init(start: 0, end: 2, rate: 32)])
        read(reach, to: 1.9)
        read(reach, from: 1.9, to: 2.25, stamp: 628.65)
        #expect(throws: CompositionError.self) { try held.check() }
        // At its own speed, a stamp more than a second on is.
        let own = AudioMixFaults()
        let ownReach = own.reach(start: 0, end: 2)
        read(ownReach, to: 2)
        read(ownReach, from: 2, to: 2.1, stamp: 3.2)
        #expect(throws: CompositionError.self) { try own.check() }
    }

    /// A read ending inside a slowed stretch is handed short of its end by
    /// what the stage holds back there, about a tenth of a second of
    /// source: allowed, and no more.
    @Test func aReadEndingInsideARetimedStretchIsAllowedWhatTheStageHoldsBack() throws {
        let faults = AudioMixFaults()
        let slowed = AudioMixFaults.Reach.Stretch(start: 0, end: 2, rate: 0.25)
        // 0.12 s of source is 0.48 s of the composition at a quarter speed.
        read(faults.reach(start: 0, end: 2, stretches: [slowed]), from: 0.5, to: 1.1)
        try faults.check(from: 0.5, through: 1.5)
        let further = AudioMixFaults()
        read(further.reach(start: 0, end: 2, stretches: [slowed]), from: 0.5, to: 0.9)
        #expect(throws: CompositionError.self) { try further.check(from: 0.5, through: 1.5) }
        // Read to its end, nothing is allowed.
        let whole = AudioMixFaults()
        read(whole.reach(start: 0, end: 2, stretches: [slowed]), to: 1.6)
        #expect(throws: CompositionError.self) { try whole.check() }
    }

    @Test func aRecordedFaultFails() {
        let faults = AudioMixFaults()
        read(faults.reach(start: 0, end: 1), to: 1)
        faults.record()
        #expect(throws: CompositionError.self) { try faults.check() }
    }
}
