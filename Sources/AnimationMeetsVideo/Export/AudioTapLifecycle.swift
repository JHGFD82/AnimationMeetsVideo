import Darwin
import Synchronization

/// Runs one audio tap's callbacks and keeps what its `prepare` makes (an
/// `Epoch`, from one `prepare` to its `unprepare`) alive for as long as a
/// `process` may be using it.
///
/// MediaToolbox's header describes `prepare`, `process`, `unprepare` and
/// `finalize` in that order, and the taps used to rely on them never
/// overlapping. They do: when a `process` overruns by a few hundred
/// milliseconds, an offline read (`AVAssetReader`, export) calls
/// `unprepare` while that `process` is still under way (F131,
/// code-review-notes.md). So an epoch is published through an atomic
/// pointer, and `unprepare`, or a `prepare` replacing it, frees the old one
/// only if no `process` has started and not yet returned; otherwise it is
/// retired, and freed at the next change that finds none under way, or
/// when the tap goes. Nothing waits or locks on the audio thread: a few
/// atomic operations a buffer.
///
/// What makes them overlap is a slow `process`: one held for 300 ms or
/// more in an offline read was followed by `unprepare` and then a crash
/// inside AudioToolbox, in its own code; 200 ms left the read silent; a
/// slow `prepare` did neither. So each `process` is timed, and the
/// longest, and any over `slowProcess`, counted.
///
/// Each side of a pair marks itself before checking the other, with
/// sequentially consistent atomics, so `unprepare` can't miss a `process`
/// that read the old epoch, and an overlap is counted by at least one side
/// whichever starts first. Overlaps and callbacks out of order are counted
/// in `AudioTapCounts`. The same atomics order the epoch's plain fields
/// for the Thread Sanitizer, which can't see MediaToolbox's own ordering.
final class AudioTapLifecycle<Epoch: AnyObject>: @unchecked Sendable {
    // @unchecked: `retired` is touched only by `prepare` and `unprepare`,
    // which MediaToolbox runs one at a time (counted if not), and deinit;
    // everything else is atomic or set at init.

    private enum Change: Int {
        case none, prepare, unprepare
    }

    private let counts: AudioTapCounts
    /// The epoch `process` uses; nil outside `prepare` and `unprepare`.
    private let current = Atomic<Unmanaged<Epoch>?>(nil)
    /// Epochs replaced while a `process` was under way.
    private var retired: [Unmanaged<Epoch>] = []
    /// How many `process` callbacks are under way.
    private let processing = Atomic<Int>(0)
    /// A `Change` under way.
    private let changing = Atomic<Int>(Change.none.rawValue)
    /// Between a `prepare` and the next `unprepare`.
    private let prepared = Atomic<Bool>(false)

    init(counts: AudioTapCounts = .shared) {
        self.counts = counts
    }

    deinit {
        current.load(ordering: .sequentiallyConsistent)?.release()
        for epoch in retired { epoch.release() }
    }

    /// The `prepare` callback: `make` builds the epoch `process` uses from
    /// now on.
    func prepare(_ make: () -> Epoch) {
        willChange(.prepare)
        replace(with: Unmanaged.passRetained(make()))
        prepared.store(true, ordering: .sequentiallyConsistent)
        changing.store(Change.none.rawValue, ordering: .sequentiallyConsistent)
    }

    /// The `unprepare` callback: `process` has no epoch from now on.
    func unprepare() {
        willChange(.unprepare)
        replace(with: nil)
        prepared.store(false, ordering: .sequentiallyConsistent)
        changing.store(Change.none.rawValue, ordering: .sequentiallyConsistent)
    }

    /// The `process` callback: `body` gets the current epoch, nil if the
    /// tap isn't prepared, which it may use until it returns.
    func process<Result>(_ body: (Epoch?) -> Result) -> Result {
        let began = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let before = processing.add(1, ordering: .sequentiallyConsistent).oldValue
        defer {
            processing.subtract(1, ordering: .sequentiallyConsistent)
            counts.timed(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) &- began)
        }
        if before != 0 { counts.processesOverlap.add(1, ordering: .relaxed) }
        if let change = Change(rawValue: changing.load(ordering: .sequentiallyConsistent)), change != .none {
            counted(change)
        }
        if !prepared.load(ordering: .sequentiallyConsistent) { counts.processWithoutPrepare.add(1, ordering: .relaxed) }
        return body(current.load(ordering: .sequentiallyConsistent)?.takeUnretainedValue())
    }

    /// The `finalize` callback, before the tap's context is released.
    func finalize() {
        if processing.load(ordering: .sequentiallyConsistent) != 0
            || changing.load(ordering: .sequentiallyConsistent) != Change.none.rawValue {
            counts.finalizeWhileActive.add(1, ordering: .relaxed)
        }
        counts.finalized.add(1, ordering: .relaxed)
    }

    /// The tap's source audio couldn't be had for a buffer, which leaves
    /// the buffer as the framework gave it.
    func sourceAudioFailed() {
        counts.sourceAudioFailures.add(1, ordering: .relaxed)
    }

    func didCreate() {
        counts.created.add(1, ordering: .relaxed)
    }

    /// How many epochs are retired, waiting for a quiet change.
    var retiredCount: Int { retired.count }

    private func willChange(_ change: Change) {
        let before = changing.exchange(change.rawValue, ordering: .sequentiallyConsistent)
        if before != Change.none.rawValue { counts.changesOverlap.add(1, ordering: .relaxed) }
        if processing.load(ordering: .sequentiallyConsistent) != 0 { counted(change) }
    }

    /// Publishes `new` and frees the epoch it replaces, and any retired
    /// before, unless a `process` that may have read one is under way.
    /// Checked after the exchange: a `process` that read the old epoch had
    /// marked itself first, so it is seen; one that starts later reads
    /// `new`.
    private func replace(with new: Unmanaged<Epoch>?) {
        let old = current.exchange(new, ordering: .sequentiallyConsistent)
        if let old { retired.append(old) }
        guard processing.load(ordering: .sequentiallyConsistent) == 0 else { return }
        for epoch in retired { epoch.release() }
        retired.removeAll(keepingCapacity: true)
    }

    /// A change seen while a `process` was under way, by either side.
    private func counted(_ change: Change) {
        switch change {
        case .prepare: counts.prepareDuringProcess.add(1, ordering: .relaxed)
        case .unprepare: counts.unprepareDuringProcess.add(1, ordering: .relaxed)
        case .none: break
        }
    }
}

/// What the taps' lifecycles have counted, across every tap that reports
/// to it: `shared` for the app's, a test's own for a test's.
final class AudioTapCounts: Sendable {
    static let shared = AudioTapCounts()

    struct Snapshot: Equatable, Sendable, CustomStringConvertible {
        var processWithoutPrepare = 0
        var processesOverlap = 0
        var prepareDuringProcess = 0
        var unprepareDuringProcess = 0
        var changesOverlap = 0
        var finalizeWhileActive = 0
        var sourceAudioFailures = 0
        var created = 0
        var finalized = 0
        /// The longest `process` took, in seconds.
        var longestProcess = 0.0
        /// How many took longer than `AudioTapCounts.slowProcess`.
        var slowProcesses = 0

        /// Callbacks seen overlapping or out of order. `AudioTapLifecycle`
        /// keeps the taps' own memory safe through them; the framework's
        /// may not be (F131).
        var violations: Int {
            processWithoutPrepare + processesOverlap + prepareDuringProcess + unprepareDuringProcess
                + changesOverlap + finalizeWhileActive
        }

        var description: String {
            "taps created \(created), finalized \(finalized); source audio failed \(sourceAudioFailures) times; "
                + "longest process \(Int((longestProcess * 1000).rounded())) ms, \(slowProcesses) over 100 ms; "
                + "process without prepare \(processWithoutPrepare), processes overlapping \(processesOverlap), "
                + "prepare during process \(prepareDuringProcess), unprepare during process \(unprepareDuringProcess), "
                + "prepare and unprepare overlapping \(changesOverlap), finalize while active \(finalizeWhileActive)"
        }
    }

    fileprivate let processWithoutPrepare = Atomic<Int>(0)
    fileprivate let processesOverlap = Atomic<Int>(0)
    fileprivate let prepareDuringProcess = Atomic<Int>(0)
    fileprivate let unprepareDuringProcess = Atomic<Int>(0)
    fileprivate let changesOverlap = Atomic<Int>(0)
    fileprivate let finalizeWhileActive = Atomic<Int>(0)
    fileprivate let sourceAudioFailures = Atomic<Int>(0)
    fileprivate let created = Atomic<Int>(0)
    fileprivate let finalized = Atomic<Int>(0)
    private let longestProcess = Atomic<UInt64>(0)
    private let slowProcesses = Atomic<Int>(0)

    /// A `process` this long is counted as slow: half the 200 ms that
    /// already silenced an offline read.
    static let slowProcess: UInt64 = 100_000_000

    /// Counts a `process` that took `nanoseconds`: a load a buffer, and a
    /// store only for a new longest.
    fileprivate func timed(_ nanoseconds: UInt64) {
        if nanoseconds > Self.slowProcess { slowProcesses.add(1, ordering: .relaxed) }
        var longest = longestProcess.load(ordering: .relaxed)
        while nanoseconds > longest {
            let (exchanged, now) = longestProcess.compareExchange(
                expected: longest, desired: nanoseconds, ordering: .relaxed
            )
            if exchanged { break }
            longest = now
        }
    }

    var snapshot: Snapshot {
        Snapshot(
            processWithoutPrepare: processWithoutPrepare.load(ordering: .relaxed),
            processesOverlap: processesOverlap.load(ordering: .relaxed),
            prepareDuringProcess: prepareDuringProcess.load(ordering: .relaxed),
            unprepareDuringProcess: unprepareDuringProcess.load(ordering: .relaxed),
            changesOverlap: changesOverlap.load(ordering: .relaxed),
            finalizeWhileActive: finalizeWhileActive.load(ordering: .relaxed),
            sourceAudioFailures: sourceAudioFailures.load(ordering: .relaxed),
            created: created.load(ordering: .relaxed),
            finalized: finalized.load(ordering: .relaxed),
            longestProcess: Double(longestProcess.load(ordering: .relaxed)) / 1e9,
            slowProcesses: slowProcesses.load(ordering: .relaxed)
        )
    }
}
