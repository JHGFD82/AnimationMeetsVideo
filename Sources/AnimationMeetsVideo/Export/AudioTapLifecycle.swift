import Darwin
import Synchronization

/// Runs one audio tap's callbacks and keeps what its `prepare` makes (an
/// `Epoch`, from one `prepare` to its `unprepare`) alive for as long as a
/// `process` may be using it.
///
/// MediaToolbox's header describes `prepare`, `process`, `unprepare` and
/// `finalize` in that order, and the taps used to rely on them never
/// overlapping. On the configuration tested they do: with one `process`
/// held for a few hundred milliseconds in an offline read
/// (`AVAssetReader`), `unprepare` came while it was still under way
/// (F131, code-review-notes.md). Whether that is allowed isn't documented.
///
/// The protocol, every operation sequentially consistent:
///
/// - A reader (`process`) registers (`processing` + 1), then loads
///   `current`, uses it, and deregisters.
/// - A change (`prepare`, `unprepare`) withdraws the old epoch by
///   exchanging `current`, then reads `processing`; only if it reads 0
///   does it free the old epoch, and any retired before. Otherwise it
///   retires them, for the next change that reads 0, or deinit.
///
/// In the single order of those operations, a reader still registered
/// when a change reads 0 registered after that read, so after the
/// exchange, and loads the new value: no reader can get an epoch a
/// change has decided to free. A reader that loaded the old one first had
/// registered first, and is seen. Readers borrow the epoch without
/// retaining it (`_withUnsafeGuaranteedRef`), so no release runs on the
/// audio thread and none can be the last. `AudioTapLifecycleTests` stop at
/// each boundary of both sides with the other side run in between.
///
/// What the protocol doesn't cover is handled by giving up something
/// rather than risking memory, and counted in `AudioTapCounts`:
///
/// - A change while another change is under way doesn't touch the
///   retired list, which only the change that found none under way owns;
///   the epoch it withdraws is leaked.
/// - A `process` while another is under way gets no epoch, so two never
///   change one epoch's filters and units at once; its buffer is
///   silenced, not passed through unmixed, where a muted clip would be
///   heard at full level (`silenced`).
/// - `finalize` while a callback is under way tells the tap not to free
///   the context, which is leaked.
///
/// Retired epochs are bounded by the changes made while a `process` is
/// under way, between two changes that find none; the most ever waiting
/// at once is counted. Nothing waits or locks on the audio thread: a few
/// atomic operations a buffer. The same atomics order the epoch's plain
/// fields for the Thread Sanitizer, which can't see MediaToolbox's own
/// ordering.
final class AudioTapLifecycle<Epoch: AnyObject>: @unchecked Sendable {
    // @unchecked: `retired` is touched only by the change that owns it
    // (`ownsChange`) and by deinit; everything else is atomic or set at
    // init.

    /// Where a test can run the other side in between (`interleave`).
    enum Point: Sendable {
        /// A reader has registered and not yet loaded the epoch.
        case registered
        /// A reader has loaded the epoch and not yet used it.
        case acquired
        /// A change has withdrawn the old epoch and not yet read whether a
        /// reader is under way.
        case withdrawn
        /// A change has read whether a reader is under way and not yet
        /// freed or retired the old epochs.
        case checked
    }

    private enum Change {
        case prepare, unprepare
    }

    private let counts: AudioTapCounts
    /// The mix's record of what went wrong, when it keeps one.
    private let faults: AudioMixFaults?
    /// Called at each `Point`, for tests only; nil in the app.
    private let interleave: (@Sendable (Point) -> Void)?
    /// The epoch `process` uses; nil outside `prepare` and `unprepare`.
    private let current = Atomic<Unmanaged<Epoch>?>(nil)
    /// Epochs withdrawn while a `process` was under way.
    private var retired: [Unmanaged<Epoch>] = []
    /// How many `process` callbacks are under way.
    private let processing = Atomic<Int>(0)
    /// How many `prepare` and `unprepare` callbacks are under way.
    private let preparing = Atomic<Int>(0)
    private let unpreparing = Atomic<Int>(0)
    /// Between a `prepare` and the next `unprepare`.
    private let prepared = Atomic<Bool>(false)

    init(counts: AudioTapCounts = .shared, faults: AudioMixFaults? = nil, interleave: (@Sendable (Point) -> Void)? = nil) {
        self.counts = counts
        self.faults = faults
        self.interleave = interleave
    }

    deinit {
        current.load(ordering: .sequentiallyConsistent)?.release()
        for epoch in retired { epoch.release() }
    }

    /// The `prepare` callback: `make` builds the epoch `process` uses from
    /// now on.
    func prepare(_ make: () -> Epoch) {
        let owns = willChange(.prepare)
        replace(with: Unmanaged.passRetained(make()), owning: owns)
        prepared.store(true, ordering: .sequentiallyConsistent)
        preparing.subtract(1, ordering: .sequentiallyConsistent)
    }

    /// The `unprepare` callback: `process` has no epoch from now on.
    func unprepare() {
        let owns = willChange(.unprepare)
        replace(with: nil, owning: owns)
        prepared.store(false, ordering: .sequentiallyConsistent)
        unpreparing.subtract(1, ordering: .sequentiallyConsistent)
    }

    /// The `process` callback: `body` gets the current epoch, which it may
    /// use until it returns and mustn't keep, or nil when the tap isn't
    /// prepared or another `process` is under way; its buffer should then
    /// be silenced, and `silenced` called.
    func process<Result>(_ body: (Epoch?) -> Result) -> Result {
        let began = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let before = processing.add(1, ordering: .sequentiallyConsistent).oldValue
        defer {
            processing.subtract(1, ordering: .sequentiallyConsistent)
            counts.timed(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) &- began)
        }
        interleave?(.registered)
        if before != 0 { fault(counts.processesOverlap) }
        if preparing.load(ordering: .sequentiallyConsistent) != 0 { counted(.prepare) }
        if unpreparing.load(ordering: .sequentiallyConsistent) != 0 { counted(.unprepare) }
        if !prepared.load(ordering: .sequentiallyConsistent) { fault(counts.processWithoutPrepare) }
        guard before == 0, let epoch = current.load(ordering: .sequentiallyConsistent) else {
            interleave?(.acquired)
            return body(nil)
        }
        interleave?(.acquired)
        return epoch._withUnsafeGuaranteedRef { body($0) }
    }

    /// The `finalize` callback. Returns whether the tap's context may be
    /// freed: not while a callback is under way, when it is leaked instead.
    func finalize() -> Bool {
        counts.finalized.add(1, ordering: .relaxed)
        guard processing.load(ordering: .sequentiallyConsistent) == 0,
              preparing.load(ordering: .sequentiallyConsistent) == 0,
              unpreparing.load(ordering: .sequentiallyConsistent) == 0
        else {
            fault(counts.finalizeWhileActive)
            return false
        }
        return true
    }

    /// The tap's source audio couldn't be had for a buffer, which is
    /// silenced.
    func sourceAudioFailed() {
        fault(counts.sourceAudioFailures)
    }

    /// A buffer was silenced for want of an epoch to mix it with.
    func silenced() {
        fault(counts.silencedBuffers)
    }

    /// How long getting the source audio took, in nanoseconds.
    func timedSourceAudio(_ nanoseconds: UInt64) {
        counts.timedSourceAudio(nanoseconds)
    }

    /// How long a buffer's sound effects took, in nanoseconds.
    func timedEffects(_ nanoseconds: UInt64) {
        counts.timedEffects(nanoseconds)
    }

    /// A `process` of `frames` at `sampleRate` took `nanoseconds` in all:
    /// its share of the time the buffer lasts, against the real-time
    /// budget playback has, counted process-wide and for the mix's
    /// `faults` (`AudioMixFaults.timing`).
    func budgeted(_ nanoseconds: UInt64, frames: Int, sampleRate: Double) {
        guard frames > 0, sampleRate > 0 else { return }
        let share = Double(nanoseconds) / (Double(frames) / sampleRate * 1e9)
        counts.budgeted(share: share, frames: frames)
        faults?.timed(share: share)
    }

    func didCreate() {
        counts.created.add(1, ordering: .relaxed)
    }

    /// How many epochs are retired, waiting for a change that finds no
    /// `process` under way.
    var retiredCount: Int { retired.count }

    /// Marks a change under way and counts what it overlaps. Returns
    /// whether it owns the retired list: no other change was under way.
    /// Of two changes that start together at least one sees the other, so
    /// both never own it.
    private func willChange(_ change: Change) -> Bool {
        let before: Int, others: Int
        switch change {
        case .prepare:
            before = preparing.add(1, ordering: .sequentiallyConsistent).oldValue
            others = unpreparing.load(ordering: .sequentiallyConsistent)
        case .unprepare:
            before = unpreparing.add(1, ordering: .sequentiallyConsistent).oldValue
            others = preparing.load(ordering: .sequentiallyConsistent)
        }
        let owns = before == 0 && others == 0
        if !owns { fault(counts.changesOverlap) }
        if processing.load(ordering: .sequentiallyConsistent) != 0 { counted(change) }
        return owns
    }

    /// Publishes `new` and frees the epoch it withdraws, and any retired
    /// before, unless a reader may have one (see the type's protocol). A
    /// change that doesn't own the retired list leaks what it withdraws.
    private func replace(with new: Unmanaged<Epoch>?, owning owns: Bool) {
        let old = current.exchange(new, ordering: .sequentiallyConsistent)
        interleave?(.withdrawn)
        guard owns else {
            if old != nil { counts.leakedEpochs.add(1, ordering: .relaxed) }
            return
        }
        if let old { retired.append(old) }
        let quiet = processing.load(ordering: .sequentiallyConsistent) == 0
        interleave?(.checked)
        guard quiet else {
            counts.retired(retired.count)
            return
        }
        for epoch in retired { epoch.release() }
        retired.removeAll(keepingCapacity: true)
    }

    /// A change seen while a `process` was under way, by either side.
    private func counted(_ change: Change) {
        switch change {
        case .prepare: fault(counts.prepareDuringProcess)
        case .unprepare: fault(counts.unprepareDuringProcess)
        }
    }

    /// Counts something that went wrong, and tells the mix.
    private func fault(_ count: borrowing Atomic<Int>) {
        count.add(1, ordering: .relaxed)
        faults?.record()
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
        /// Epochs withdrawn by a change that overlapped another, leaked.
        var leakedEpochs = 0
        /// Buffers silenced for want of an epoch to mix them with.
        var silencedBuffers = 0
        /// The most epochs one tap had retired at once.
        var mostRetired = 0
        /// How many `process` calls took up to 1, 2, 5, 10, 20, 50, 100
        /// and 300 ms, and longer, as `AudioTapCounts.bucketBounds`.
        var processTimes = [Int](repeating: 0, count: AudioTapCounts.bucketBounds.count + 1)
        /// The longest `process` took, in seconds.
        var longestProcess = 0.0
        /// The longest getting its source audio took, in seconds.
        var longestSourceAudio = 0.0
        /// The longest a buffer's sound effects took, in seconds.
        var longestEffects = 0.0
        /// The most frames one `process` was asked for.
        var mostFrames = 0
        /// The most of its buffer's own length one `process` took: over 1,
        /// playing would fall behind.
        var worstBudget = 0.0
        /// How many `process` calls took over half, and over all, of their
        /// buffer's own length.
        var overHalfBudget = 0
        var overWholeBudget = 0

        /// How many took longer than 100 ms.
        var slowProcesses: Int { processTimes.suffix(2).reduce(0, +) }

        /// Callbacks seen overlapping or out of order.
        var violations: Int {
            processWithoutPrepare + processesOverlap + prepareDuringProcess + unprepareDuringProcess
                + changesOverlap + finalizeWhileActive
        }

        /// The counts alone, without the times, which vary run to run.
        var untimed: Snapshot {
            var snapshot = self
            snapshot.processTimes = Snapshot().processTimes
            snapshot.longestProcess = 0
            snapshot.longestSourceAudio = 0
            snapshot.longestEffects = 0
            snapshot.worstBudget = 0
            snapshot.overHalfBudget = 0
            snapshot.overWholeBudget = 0
            return snapshot
        }

        var description: String {
            let labels = AudioTapCounts.bucketBounds.map { "≤\($0 / 1_000_000) ms" } + ["more"]
            let times = zip(labels, processTimes).filter { $0.1 > 0 }.map { "\($0.0): \($0.1)" }.joined(separator: ", ")
            return "taps created \(created), finalized \(finalized); source audio failed \(sourceAudioFailures) times; "
                + "process times [\(times)], longest \(String(format: "%.1f", longestProcess * 1000)) ms "
                + "(source audio \(String(format: "%.1f", longestSourceAudio * 1000)) ms, "
                + "effects \(String(format: "%.1f", longestEffects * 1000)) ms); most frames \(mostFrames), "
                + "worst \(String(format: "%.1f", worstBudget * 100))% of a buffer's length, "
                + "\(overHalfBudget) over half of it and \(overWholeBudget) over all of it; "
                + "process without prepare \(processWithoutPrepare), processes overlapping \(processesOverlap), "
                + "prepare during process \(prepareDuringProcess), unprepare during process \(unprepareDuringProcess), "
                + "changes overlapping \(changesOverlap), finalize while active \(finalizeWhileActive); "
                + "most retired \(mostRetired), leaked \(leakedEpochs), buffers silenced \(silencedBuffers)"
        }
    }

    /// The upper ends of `Snapshot.processTimes`' buckets, in nanoseconds.
    static let bucketBounds: [UInt64] = [1, 2, 5, 10, 20, 50, 100, 300].map { $0 * 1_000_000 }

    fileprivate let processWithoutPrepare = Atomic<Int>(0)
    fileprivate let processesOverlap = Atomic<Int>(0)
    fileprivate let prepareDuringProcess = Atomic<Int>(0)
    fileprivate let unprepareDuringProcess = Atomic<Int>(0)
    fileprivate let changesOverlap = Atomic<Int>(0)
    fileprivate let finalizeWhileActive = Atomic<Int>(0)
    fileprivate let sourceAudioFailures = Atomic<Int>(0)
    fileprivate let created = Atomic<Int>(0)
    fileprivate let finalized = Atomic<Int>(0)
    fileprivate let leakedEpochs = Atomic<Int>(0)
    fileprivate let silencedBuffers = Atomic<Int>(0)
    private let mostRetired = Atomic<Int>(0)
    private let longestProcess = Atomic<UInt64>(0)
    private let longestSourceAudio = Atomic<UInt64>(0)
    private let longestEffects = Atomic<UInt64>(0)
    private let mostFrames = Atomic<UInt64>(0)
    /// `Snapshot.worstBudget` in millionths.
    private let worstBudget = Atomic<UInt64>(0)
    private let overHalfBudget = Atomic<Int>(0)
    private let overWholeBudget = Atomic<Int>(0)
    // One atomic per bucket; `Atomic` can't go in an array.
    private let bucket0 = Atomic<Int>(0), bucket1 = Atomic<Int>(0), bucket2 = Atomic<Int>(0)
    private let bucket3 = Atomic<Int>(0), bucket4 = Atomic<Int>(0), bucket5 = Atomic<Int>(0)
    private let bucket6 = Atomic<Int>(0), bucket7 = Atomic<Int>(0), bucket8 = Atomic<Int>(0)

    private func bucket(_ index: Int) -> Int {
        switch index {
        case 0: bucket0.load(ordering: .relaxed)
        case 1: bucket1.load(ordering: .relaxed)
        case 2: bucket2.load(ordering: .relaxed)
        case 3: bucket3.load(ordering: .relaxed)
        case 4: bucket4.load(ordering: .relaxed)
        case 5: bucket5.load(ordering: .relaxed)
        case 6: bucket6.load(ordering: .relaxed)
        case 7: bucket7.load(ordering: .relaxed)
        default: bucket8.load(ordering: .relaxed)
        }
    }

    /// Counts a `process` that took `nanoseconds`: an add to its bucket, a
    /// load, and a store only for a new longest.
    fileprivate func timed(_ nanoseconds: UInt64) {
        let bounds = Self.bucketBounds
        let index = bounds.firstIndex { nanoseconds <= $0 } ?? bounds.count
        switch index {
        case 0: bucket0.add(1, ordering: .relaxed)
        case 1: bucket1.add(1, ordering: .relaxed)
        case 2: bucket2.add(1, ordering: .relaxed)
        case 3: bucket3.add(1, ordering: .relaxed)
        case 4: bucket4.add(1, ordering: .relaxed)
        case 5: bucket5.add(1, ordering: .relaxed)
        case 6: bucket6.add(1, ordering: .relaxed)
        case 7: bucket7.add(1, ordering: .relaxed)
        default: bucket8.add(1, ordering: .relaxed)
        }
        Self.raise(longestProcess, to: nanoseconds)
    }

    fileprivate func timedSourceAudio(_ nanoseconds: UInt64) {
        Self.raise(longestSourceAudio, to: nanoseconds)
    }

    fileprivate func timedEffects(_ nanoseconds: UInt64) {
        Self.raise(longestEffects, to: nanoseconds)
    }

    fileprivate func budgeted(share: Double, frames: Int) {
        Self.raise(mostFrames, to: UInt64(frames))
        Self.raise(worstBudget, to: UInt64(max(0, min(share, 1e6)) * 1e6))
        if share > 0.5 { overHalfBudget.add(1, ordering: .relaxed) }
        if share > 1 { overWholeBudget.add(1, ordering: .relaxed) }
    }

    /// Back to nothing counted, for a probe run alone to measure from.
    func reset() {
        processWithoutPrepare.store(0, ordering: .relaxed)
        processesOverlap.store(0, ordering: .relaxed)
        prepareDuringProcess.store(0, ordering: .relaxed)
        unprepareDuringProcess.store(0, ordering: .relaxed)
        changesOverlap.store(0, ordering: .relaxed)
        finalizeWhileActive.store(0, ordering: .relaxed)
        sourceAudioFailures.store(0, ordering: .relaxed)
        created.store(0, ordering: .relaxed)
        finalized.store(0, ordering: .relaxed)
        leakedEpochs.store(0, ordering: .relaxed)
        silencedBuffers.store(0, ordering: .relaxed)
        mostRetired.store(0, ordering: .relaxed)
        longestProcess.store(0, ordering: .relaxed)
        longestSourceAudio.store(0, ordering: .relaxed)
        longestEffects.store(0, ordering: .relaxed)
        mostFrames.store(0, ordering: .relaxed)
        worstBudget.store(0, ordering: .relaxed)
        overHalfBudget.store(0, ordering: .relaxed)
        overWholeBudget.store(0, ordering: .relaxed)
        bucket0.store(0, ordering: .relaxed)
        bucket1.store(0, ordering: .relaxed)
        bucket2.store(0, ordering: .relaxed)
        bucket3.store(0, ordering: .relaxed)
        bucket4.store(0, ordering: .relaxed)
        bucket5.store(0, ordering: .relaxed)
        bucket6.store(0, ordering: .relaxed)
        bucket7.store(0, ordering: .relaxed)
        bucket8.store(0, ordering: .relaxed)
    }

    fileprivate func retired(_ count: Int) {
        var most = mostRetired.load(ordering: .relaxed)
        while count > most {
            let (exchanged, now) = mostRetired.compareExchange(expected: most, desired: count, ordering: .relaxed)
            if exchanged { break }
            most = now
        }
    }

    private static func raise(_ longest: borrowing Atomic<UInt64>, to value: UInt64) {
        var current = longest.load(ordering: .relaxed)
        while value > current {
            let (exchanged, now) = longest.compareExchange(expected: current, desired: value, ordering: .relaxed)
            if exchanged { break }
            current = now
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
            leakedEpochs: leakedEpochs.load(ordering: .relaxed),
            silencedBuffers: silencedBuffers.load(ordering: .relaxed),
            mostRetired: mostRetired.load(ordering: .relaxed),
            processTimes: (0...Self.bucketBounds.count).map(bucket),
            longestProcess: Double(longestProcess.load(ordering: .relaxed)) / 1e9,
            longestSourceAudio: Double(longestSourceAudio.load(ordering: .relaxed)) / 1e9,
            longestEffects: Double(longestEffects.load(ordering: .relaxed)) / 1e9,
            mostFrames: Int(mostFrames.load(ordering: .relaxed)),
            worstBudget: Double(worstBudget.load(ordering: .relaxed)) / 1e6,
            overHalfBudget: overHalfBudget.load(ordering: .relaxed),
            overWholeBudget: overWholeBudget.load(ordering: .relaxed)
        )
    }
}
