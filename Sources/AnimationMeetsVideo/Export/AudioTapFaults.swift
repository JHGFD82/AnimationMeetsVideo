import Darwin
import Synchronization

/// Holds the app's audio taps' `process` callbacks on purpose, for the
/// tests that reproduce F131 (code-review-notes.md): a callback held long
/// enough leaves an offline read silent, then has MediaToolbox unprepare
/// the tap under it, then crashes AudioToolbox. It can also take a
/// buffer's prepared state away, as a `process` overlapping another gets
/// none, to show what the tap does then. Never armed in the app, where it
/// costs one relaxed atomic load a buffer at each place.
///
/// It also marks, for the test that counts what the taps allocate on the
/// audio thread (F129), each thread while it runs the app's own mixing,
/// leaving out MediaToolbox's getting of the source audio.
///
/// Process-wide, so only suites run alone arm it.
enum AudioTapFaults {
    /// Where in `process` a hold happens.
    enum Place: Int, Sendable {
        /// Before asking for the source audio.
        case beforeSourceAudio = 1
        /// Once the source audio is had, before returning it.
        case afterSourceAudio = 2
    }

    private static let place = Atomic<Int>(0)
    private static let passing = Atomic<Int>(0)
    private static let holds = Atomic<Int>(0)
    private static let microseconds = Atomic<Int>(0)
    private static let dropping = Atomic<Bool>(false)
    private static let dropPassing = Atomic<Int>(0)
    private static let drops = Atomic<Int>(0)

    /// Holds `count` `process` calls, the first after `passing` calls have
    /// gone through, for `milliseconds` each, at `place`.
    static func arm(holding count: Int = 1, for milliseconds: Int, at place: Place, after passing: Int = 2) {
        microseconds.store(milliseconds * 1000, ordering: .relaxed)
        self.passing.store(passing, ordering: .relaxed)
        holds.store(count, ordering: .relaxed)
        self.place.store(place.rawValue, ordering: .sequentiallyConsistent)
    }

    /// Has `count` `process` calls, the first after `passing` have gone
    /// through, go without their epoch.
    static func arm(droppingEpochsOf count: Int, after passing: Int = 2) {
        dropPassing.store(passing, ordering: .relaxed)
        drops.store(count, ordering: .relaxed)
        dropping.store(true, ordering: .sequentiallyConsistent)
    }

    static func disarm() {
        place.store(0, ordering: .sequentiallyConsistent)
        dropping.store(false, ordering: .sequentiallyConsistent)
    }

    /// Whether this `process` goes without its epoch.
    static func dropsEpoch() -> Bool {
        guard dropping.load(ordering: .relaxed) else { return false }
        if dropPassing.subtract(1, ordering: .relaxed).oldValue > 0 { return false }
        return drops.subtract(1, ordering: .relaxed).oldValue > 0
    }

    private static let marking = Atomic<Bool>(false)

    /// The thread-specific value that says a thread is in the app's own
    /// mixing, while `markMixing(_:)` is on: any value but nil.
    static let mixingKey: pthread_key_t = {
        var key = pthread_key_t()
        pthread_key_create(&key, nil)
        return key
    }()

    /// Has the taps mark the threads mixing (`mixingKey`), or stop.
    static func markMixing(_ on: Bool) {
        _ = mixingKey
        marking.store(on, ordering: .sequentiallyConsistent)
    }

    /// Called by the taps' `process` as this thread starts or stops the
    /// app's own mixing.
    static func mixing(_ on: Bool) {
        guard marking.load(ordering: .relaxed) else { return }
        pthread_setspecific(mixingKey, on ? UnsafeRawPointer(bitPattern: 1) : nil)
    }

    /// Called by the taps' `process` at `here`.
    static func hold(at here: Place) {
        guard place.load(ordering: .relaxed) == here.rawValue else { return }
        if passing.subtract(1, ordering: .relaxed).oldValue > 0 { return }
        guard holds.subtract(1, ordering: .relaxed).oldValue > 0 else { return }
        usleep(useconds_t(max(0, microseconds.load(ordering: .relaxed))))
    }
}
