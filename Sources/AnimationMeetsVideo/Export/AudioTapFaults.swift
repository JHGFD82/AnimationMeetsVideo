import Darwin
import Synchronization

/// Holds the app's audio taps' `process` callbacks on purpose, for the
/// tests that reproduce F131 (code-review-notes.md): a callback held long
/// enough leaves an offline read silent, then has MediaToolbox unprepare
/// the tap under it, then crashes AudioToolbox. Never armed in the app,
/// where it costs one relaxed atomic load a buffer at each place.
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

    /// Holds `count` `process` calls, the first after `passing` calls have
    /// gone through, for `milliseconds` each, at `place`.
    static func arm(holding count: Int = 1, for milliseconds: Int, at place: Place, after passing: Int = 2) {
        microseconds.store(milliseconds * 1000, ordering: .relaxed)
        self.passing.store(passing, ordering: .relaxed)
        holds.store(count, ordering: .relaxed)
        self.place.store(place.rawValue, ordering: .sequentiallyConsistent)
    }

    static func disarm() {
        place.store(0, ordering: .sequentiallyConsistent)
    }

    /// Called by the taps' `process` at `here`.
    static func hold(at here: Place) {
        guard place.load(ordering: .relaxed) == here.rawValue else { return }
        if passing.subtract(1, ordering: .relaxed).oldValue > 0 { return }
        guard holds.subtract(1, ordering: .relaxed).oldValue > 0 else { return }
        usleep(useconds_t(max(0, microseconds.load(ordering: .relaxed))))
    }
}
