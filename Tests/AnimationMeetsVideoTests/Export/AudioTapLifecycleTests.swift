import Foundation
import Synchronization
import Testing
@testable import AnimationMeetsVideo

/// An audio tap's lifecycle frees a prepared epoch only once no `process`
/// can be using it, and counts each callback ordering MediaToolbox's
/// header describes being broken, whichever side starts first. Driven on
/// one thread: a callback made inside `process`'s body is one that
/// overlaps it, as an offline read's `unprepare` does when a `process`
/// overruns (F131, code-review-notes.md).
struct AudioTapLifecycleTests {
    /// How many probes have been freed.
    final class Tally: Sendable {
        private let freed = Atomic<Int>(0)
        var count: Int { freed.load(ordering: .relaxed) }
        func add() { freed.add(1, ordering: .relaxed) }
    }

    /// An epoch that says when it is freed.
    final class Probe {
        let freed: Tally
        let name: String
        init(_ name: String, freed: Tally) {
            self.name = name
            self.freed = freed
        }
        deinit { freed.add() }
    }

    private func watched() -> (AudioTapLifecycle<Probe>, AudioTapCounts) {
        let counts = AudioTapCounts()
        return (AudioTapLifecycle<Probe>(counts: counts), counts)
    }

    @Test func theDocumentedOrderFreesEachEpochAtItsUnprepareAndCountsNothing() {
        let freed = Tally()
        let (tap, counts) = watched()
        tap.didCreate()
        // Two epochs, as a format change can make.
        for epoch in ["first", "second"] {
            tap.prepare { Probe(epoch, freed: freed) }
            for _ in 0..<3 {
                let seen = tap.process { $0?.name }
                #expect(seen == epoch)
            }
            tap.unprepare()
            #expect(tap.process { $0 } == nil)
        }
        #expect(freed.count == 2)
        tap.finalize()
        var snapshot = counts.snapshot
        snapshot.longestProcess = 0
        #expect(snapshot == AudioTapCounts.Snapshot(processWithoutPrepare: 2, created: 1, finalized: 1))
    }

    @Test func aSlowProcessIsTimedAndCounted() {
        let (tap, counts) = watched()
        tap.prepare { Probe("one", freed: Tally()) }
        tap.process { _ in }
        #expect(counts.snapshot.slowProcesses == 0)
        tap.process { _ in usleep(120_000) }
        #expect(counts.snapshot.slowProcesses == 1)
        #expect(counts.snapshot.longestProcess >= 0.12)
        #expect(counts.snapshot.violations == 0)
    }

    @Test func anEpochUnpreparedUnderAProcessLivesUntilNoneIsUnderWay() {
        let freed = Tally()
        let (tap, counts) = watched()
        tap.prepare { Probe("held", freed: freed) }
        tap.process { epoch in
            tap.unprepare()
            // Still the process's to use.
            #expect(epoch?.name == "held")
            #expect(freed.count == 0)
            #expect(tap.retiredCount == 1)
        }
        #expect(counts.snapshot.unprepareDuringProcess == 1)
        // The next change with nothing under way frees it.
        tap.prepare { Probe("next", freed: freed) }
        #expect(freed.count == 1)
        #expect(tap.retiredCount == 0)
        tap.unprepare()
        #expect(freed.count == 2)
    }

    @Test func anEpochReplacedUnderAProcessLivesUntilNoneIsUnderWay() {
        let freed = Tally()
        let (tap, counts) = watched()
        tap.prepare { Probe("old", freed: freed) }
        tap.process { epoch in
            tap.prepare { Probe("new", freed: freed) }
            #expect(epoch?.name == "old")
            #expect(freed.count == 0)
        }
        // A process starting now gets the new one.
        #expect(tap.process { $0?.name } == "new")
        #expect(counts.snapshot.prepareDuringProcess == 1)
        tap.unprepare()
        #expect(freed.count == 2)
    }

    @Test func retiredEpochsGoWithTheTap() {
        let freed = Tally()
        do {
            let (tap, _) = watched()
            tap.prepare { Probe("held", freed: freed) }
            tap.process { _ in tap.unprepare() }
            tap.finalize()
            #expect(freed.count == 0)
        }
        #expect(freed.count == 1)
    }

    @Test func aTapNeverPreparedCanBeFinalized() {
        let (tap, counts) = watched()
        tap.didCreate()
        tap.finalize()
        #expect(counts.snapshot.violations == 0)
    }

    @Test func overlappingProcessesAreCounted() {
        let (tap, counts) = watched()
        tap.prepare { Probe("one", freed: Tally()) }
        tap.process { _ in tap.process { _ in } }
        #expect(counts.snapshot.processesOverlap == 1)
    }

    @Test func finalizeWhileAProcessRunsIsCounted() {
        let (tap, counts) = watched()
        tap.prepare { Probe("one", freed: Tally()) }
        tap.process { _ in tap.finalize() }
        #expect(counts.snapshot.finalizeWhileActive == 1)
        #expect(counts.snapshot.finalized == 1)
    }

    @Test func sourceAudioFailuresAreCountedButAreNotViolations() {
        let (tap, counts) = watched()
        tap.prepare { Probe("one", freed: Tally()) }
        tap.process { _ in tap.sourceAudioFailed() }
        #expect(counts.snapshot.sourceAudioFailures == 1)
        #expect(counts.snapshot.violations == 0)
    }
}
