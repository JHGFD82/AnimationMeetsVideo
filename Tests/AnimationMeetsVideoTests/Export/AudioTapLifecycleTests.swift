import Foundation
import Synchronization
import Testing
@testable import AnimationMeetsVideo

/// An audio tap's lifecycle never hands a `process` an epoch it has
/// decided to free, frees each one once no `process` can have it, and
/// counts each callback ordering MediaToolbox's header describes being
/// broken. Driven on one thread: at each boundary of one side
/// (`AudioTapLifecycle.Point`) the whole of the other side runs, so every
/// interleaving of a reader with a change at those boundaries is made,
/// among them the one a reclamation protocol most often gets wrong, a
/// reader arriving after a change has decided to free (F131,
/// code-review-notes.md).
struct AudioTapLifecycleTests {
    typealias Lifecycle = AudioTapLifecycle<Probe>

    /// Which probes are alive, by identity, so a reader's epoch is checked
    /// without being touched.
    final class Tally: Sendable {
        private let live = Synchronization.Mutex<Set<ObjectIdentifier>>([])
        private let freedCount = Atomic<Int>(0)
        var freed: Int { freedCount.load(ordering: .relaxed) }
        func isLive(_ probe: Probe) -> Bool { live.withLock { $0.contains(ObjectIdentifier(probe)) } }
        fileprivate func made(_ probe: Probe) { live.withLock { _ = $0.insert(ObjectIdentifier(probe)) } }
        fileprivate func freed(_ probe: Probe) {
            live.withLock { _ = $0.remove(ObjectIdentifier(probe)) }
            freedCount.add(1, ordering: .relaxed)
        }
    }

    /// An epoch that says when it is freed.
    final class Probe {
        let name: String
        private let tally: Tally
        init(_ name: String, in tally: Tally) {
            self.name = name
            self.tally = tally
            tally.made(self)
        }
        deinit { tally.freed(self) }
    }

    /// Runs an action once at a point, given the lifecycle it was hit in.
    final class Script: @unchecked Sendable {
        weak var tap: Lifecycle?
        private var actions: [Lifecycle.Point: (Lifecycle) -> Void] = [:]
        func at(_ point: Lifecycle.Point, _ action: @escaping (Lifecycle) -> Void) { actions[point] = action }
        func fire(_ point: Lifecycle.Point) {
            guard let action = actions.removeValue(forKey: point), let tap else { return }
            action(tap)
        }
    }

    private func watched() -> (Lifecycle, AudioTapCounts, Script) {
        let counts = AudioTapCounts()
        let script = Script()
        let tap = Lifecycle(counts: counts) { script.fire($0) }
        script.tap = tap
        return (tap, counts, script)
    }

    /// A reader as `process` uses it: what it got, and whether that was
    /// alive while it used it.
    private static func read(_ tap: Lifecycle, _ tally: Tally) -> (name: String?, wasLive: Bool) {
        tap.process { epoch in
            guard let epoch else { return (nil, true) }
            return (epoch.name, tally.isLive(epoch))
        }
    }

    @Test func theDocumentedOrderFreesEachEpochAtItsUnprepareAndCountsNothing() {
        let tally = Tally()
        let (tap, counts, _) = watched()
        tap.didCreate()
        // Two epochs, as a format change can make.
        for epoch in ["first", "second"] {
            tap.prepare { Probe(epoch, in: tally) }
            for _ in 0..<3 { #expect(Self.read(tap, tally) == (epoch, true)) }
            tap.unprepare()
        }
        #expect(tally.freed == 2)
        #expect(tap.finalize())
        #expect(counts.snapshot.untimed == AudioTapCounts.Snapshot(created: 1, finalized: 1))
    }

    enum Change: CaseIterable, Sendable {
        case prepare, unprepare
    }

    /// Every boundary of a reader with a whole change run in it, and every
    /// boundary of a change with a whole reader run in it.
    @Test(arguments: Change.allCases, [Lifecycle.Point.registered, .acquired, .withdrawn, .checked])
    func aReaderNeverHasAnEpochItsChangeFrees(change: Change, at point: Lifecycle.Point) {
        let tally = Tally()
        let (tap, _, script) = watched()
        tap.prepare { Probe("old", in: tally) }
        let changeIt: (Lifecycle) -> Void = { tap in
            switch change {
            case .prepare: tap.prepare { Probe("new", in: tally) }
            case .unprepare: tap.unprepare()
            }
        }
        let newName: String? = change == .prepare ? "new" : nil
        var reader: (name: String?, wasLive: Bool)?

        switch point {
        case .registered, .acquired:
            // The change comes while the reader is under way.
            script.at(point, changeIt)
            reader = Self.read(tap, tally)
            // Withdrawn before the reader loaded, it gets what replaced
            // it; loaded first, it keeps the old one, alive.
            #expect(reader?.name == (point == .registered ? newName : "old"))
            #expect(reader?.wasLive == true)
            // The change saw the reader, so the old epoch waited.
            #expect(tap.retiredCount == 1)
            #expect(tally.freed == 0)
            // The next change with no reader frees it.
            tap.unprepare()
            #expect(tap.retiredCount == 0)
            #expect(tally.freed == (change == .prepare ? 2 : 1))
        case .withdrawn, .checked:
            // A reader comes in the middle of the change: after the old
            // epoch was withdrawn, or after the change read that no reader
            // was under way and before it freed.
            script.at(point) { tap in reader = Self.read(tap, tally) }
            changeIt(tap)
            #expect(reader?.name == newName)
            #expect(reader?.wasLive == true)
            // The reader had finished by the time the change looked, or
            // never had the old epoch: it is freed at once.
            #expect(tap.retiredCount == 0)
            #expect(tally.freed == 1)
        }
    }

    /// One side of a two-thread schedule, on a thread of its own that stops
    /// at each of its points until let on.
    final class Stepper: @unchecked Sendable {
        private let stepped = DispatchSemaphore(value: 0)
        private let proceed = DispatchSemaphore(value: 0)
        private var started = false
        private let body: @Sendable () -> Void
        init(_ body: @escaping @Sendable () -> Void) { self.body = body }

        /// Runs the side on to its next point, or to its end. False if it
        /// didn't get there.
        func advance() -> Bool {
            if started {
                proceed.signal()
            } else {
                started = true
                Thread { [self] in
                    body()
                    stepped.signal()
                }.start()
            }
            return stepped.wait(timeout: .now() + 5) == .success
        }

        /// Called by the side's thread at a point.
        func arrive() {
            stepped.signal()
            proceed.wait()
        }
    }

    /// Both sides of a schedule, for the hook to reach.
    final class Schedule: @unchecked Sendable {
        var reader: Stepper?
        var change: Stepper?
        var result: (name: String?, wasLive: Bool)?
    }

    /// Every order of a reader's three steps (registering, loading, using)
    /// with a change's three (withdrawing, reading whether a reader is
    /// under way, freeing or retiring), as R and C.
    static let schedules: [String] = {
        var schedules: [String] = []
        func extend(_ schedule: String, readers: Int, changes: Int) {
            if readers == 0, changes == 0 { schedules.append(schedule) }
            if readers > 0 { extend(schedule + "R", readers: readers - 1, changes: changes) }
            if changes > 0 { extend(schedule + "C", readers: readers, changes: changes - 1) }
        }
        extend("", readers: 3, changes: 3)
        return schedules
    }()

    /// A reader and a change on two threads, stepped through every order
    /// of their steps: among them a change that reads no reader under way,
    /// then a reader that registers and loads, then the change freeing,
    /// then the reader using what it loaded.
    @Test(arguments: Change.allCases, schedules)
    func aReaderOnAnotherThreadNeverHasAFreedEpoch(change: Change, schedule: String) {
        let tally = Tally()
        let steps = Schedule()
        let tap = Lifecycle(counts: AudioTapCounts()) { point in
            switch point {
            case .registered, .acquired: steps.reader?.arrive()
            case .withdrawn, .checked: steps.change?.arrive()
            }
        }
        tap.prepare { Probe("old", in: tally) }
        steps.reader = Stepper { steps.result = Self.read(tap, tally) }
        steps.change = Stepper {
            switch change {
            case .prepare: tap.prepare { Probe("new", in: tally) }
            case .unprepare: tap.unprepare()
            }
        }
        for side in schedule {
            let stepper = side == "R" ? steps.reader : steps.change
            #expect(stepper?.advance() == true, "\(side) didn't step in \(schedule)")
        }
        steps.reader = nil
        steps.change = nil

        // The reader loads in its second step and the change withdraws in
        // its first: whichever came first decides what the reader had.
        let order = Array(schedule)
        let load = order.indices.filter { order[$0] == "R" }[1]
        let withdrawal = order.firstIndex(of: "C")!
        let readerLoadedOld = load < withdrawal
        #expect(steps.result?.name == (readerLoadedOld ? "old" : (change == .prepare ? "new" : nil)), "\(schedule)")
        #expect(steps.result?.wasLive == true, "\(schedule)")
        // Whatever was retired goes at the next quiet change.
        tap.unprepare()
        #expect(tap.retiredCount == 0)
        #expect(tally.freed == (change == .prepare ? 2 : 1))
    }

    @Test func aChangeMadeDuringAnotherLeavesTheRetiredListAndLeaksWhatItWithdraws() {
        let tally = Tally()
        let (tap, counts, script) = watched()
        tap.prepare { Probe("first", in: tally) }
        // Inside the second prepare, after it withdrew the first, a third
        // comes: it doesn't own the retired list, so it leaks the second.
        script.at(.withdrawn) { tap in tap.prepare { Probe("third", in: tally) } }
        tap.prepare { Probe("second", in: tally) }
        #expect(Self.read(tap, tally) == ("third", true))
        #expect(counts.snapshot.changesOverlap == 1)
        #expect(counts.snapshot.leakedEpochs == 1)
        // The first, withdrawn by the owner with no reader, is freed; the
        // second never is; the third goes with the tap.
        #expect(tally.freed == 1)
        tap.unprepare()
        #expect(tally.freed == 2)
    }

    @Test func aProcessDuringAnotherGetsNoEpoch() {
        let tally = Tally()
        let (tap, counts, _) = watched()
        tap.prepare { Probe("one", in: tally) }
        let inner = tap.process { outer in (outer?.name, Self.read(tap, tally).name) }
        #expect(inner.0 == "one")
        #expect(inner.1 == nil)
        #expect(counts.snapshot.processesOverlap == 1)
    }

    /// The rejected `process` finishing leaves the first one registered: a
    /// change made after it, inside the first, still retires the epoch the
    /// first holds rather than freeing it.
    @Test func aRejectedProcessFinishingLeavesTheFirstRegistered() {
        let tally = Tally()
        let (tap, _, _) = watched()
        tap.prepare { Probe("held", in: tally) }
        let alive = tap.process { outer -> Bool in
            #expect(Self.read(tap, tally).name == nil)
            tap.unprepare()
            #expect(tap.retiredCount == 1)
            return outer.map(tally.isLive) ?? false
        }
        #expect(alive)
        #expect(tally.freed == 0)
        tap.prepare { Probe("next", in: tally) }
        #expect(tally.freed == 1)
    }

    @Test func finalizeDuringACallbackKeepsTheContext() {
        let (tap, counts, _) = watched()
        tap.prepare { Probe("one", in: Tally()) }
        #expect(tap.process { _ in tap.finalize() } == false)
        #expect(counts.snapshot.finalizeWhileActive == 1)
        #expect(tap.finalize())
    }

    @Test func retiredEpochsGoWithTheTap() {
        let tally = Tally()
        do {
            let (tap, counts, _) = watched()
            tap.prepare { Probe("held", in: tally) }
            tap.process { _ in tap.unprepare() }
            #expect(counts.snapshot.mostRetired == 1)
            #expect(tap.finalize())
            #expect(tally.freed == 0)
        }
        #expect(tally.freed == 1)
    }

    @Test func aTapNeverPreparedCanBeFinalized() {
        let (tap, counts, _) = watched()
        tap.didCreate()
        #expect(tap.finalize())
        #expect(counts.snapshot.violations == 0)
    }

    @Test func eachProcessIsTimed() {
        let (tap, counts, _) = watched()
        tap.prepare { Probe("one", in: Tally()) }
        tap.process { _ in }
        #expect(counts.snapshot.slowProcesses == 0)
        tap.process { _ in _ = usleep(120_000) }
        let snapshot = counts.snapshot
        #expect(snapshot.slowProcesses == 1)
        #expect(snapshot.processTimes.reduce(0, +) == 2)
        #expect(snapshot.longestProcess >= 0.12)
        tap.timedSourceAudio(3_000_000)
        #expect(counts.snapshot.longestSourceAudio == 0.003)
    }

    @Test func sourceAudioFailuresAreCountedButAreNotViolations() {
        let (tap, counts, _) = watched()
        tap.prepare { Probe("one", in: Tally()) }
        tap.process { _ in tap.sourceAudioFailed() }
        #expect(counts.snapshot.sourceAudioFailures == 1)
        #expect(counts.snapshot.violations == 0)
    }
}
