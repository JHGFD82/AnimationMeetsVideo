import Synchronization

/// Whether every tap of one audio mix mixed all of its track: none failed
/// to mix a buffer (its source audio couldn't be had, it had no prepared
/// state to mix with, its callbacks overlapped), and each was handed its
/// track's sound up to the track's end. An export reads through a mix with
/// one of these and fails when it falls short, rather than saving what
/// came out: when a tap's `process` runs late in an offline read,
/// `AVAssetReader` unprepares the tap, stops, and says it completed, with
/// the rest of the sound silent (F131, code-review-notes.md). Held after
/// the tap has its audio, nothing in the tap fails, and the next source
/// audio comes stamped hundreds of seconds past the track's end, so a
/// stamp past the end counts as a fault rather than as reaching it, and
/// how far each tap truly got is what tells. Playback and the scrubbers don't keep one; a lost
/// buffer there is a moment's dropout.
final class AudioMixFaults: Sendable {
    /// How far one tap's track should be read, and how far it was.
    final class Reach: Sendable {
        /// Where the track's sound ends, in the composition's seconds.
        let end: Double
        /// The furthest end of a buffer the tap was handed, as the bits of
        /// a Double: for those at or past 0, the bits order as the values.
        private let furthest = Atomic<UInt64>(0)
        /// Buffers stamped past the end by more than `slack`.
        private let pastTheEnd = Atomic<Int>(0)

        init(end: Double) {
            self.end = end
        }

        var reached: Double { Double(bitPattern: furthest.load(ordering: .relaxed)) }
        var stampedPastTheEnd: Int { pastTheEnd.load(ordering: .relaxed) }

        /// How far past its end a track's last buffer may be stamped: it
        /// can run on by up to a buffer, about 85 ms.
        static let slack = 1.0

        /// Called from the tap's `process` with where its buffer ends: a
        /// load, and a store only when it is further.
        func reach(_ seconds: Double) {
            guard seconds.isFinite, seconds <= end + Self.slack else {
                pastTheEnd.add(1, ordering: .relaxed)
                return
            }
            guard seconds > 0 else { return }
            let bits = seconds.bitPattern
            var current = furthest.load(ordering: .relaxed)
            while bits > current {
                let (exchanged, now) = furthest.compareExchange(expected: current, desired: bits, ordering: .relaxed)
                if exchanged { break }
                current = now
            }
        }
    }

    /// How far short of its end a track may stop: a buffer is about 85 ms.
    static let tolerance = 0.05

    private let faults = Atomic<Int>(0)
    private let reaches = Synchronization.Mutex<[Reach]>([])

    /// How many buffers or callbacks went wrong.
    var count: Int { faults.load(ordering: .relaxed) }

    /// Called from a tap's callbacks: an atomic add, nothing else.
    func record() {
        faults.add(1, ordering: .relaxed)
    }

    /// A record of how far a track ending at `end` seconds is read, for
    /// its tap; made with the mix, not while it plays.
    func reach(end: Double) -> Reach {
        let reach = Reach(end: end)
        reaches.withLock { $0.append(reach) }
        return reach
    }

    /// The tracks that stopped short of their ends, or of `limit` when the
    /// read stops there, or were handed sound stamped past them: each
    /// one's end and how far it got.
    func shortTracks(through limit: Double = .infinity) -> [(end: Double, reached: Double)] {
        reaches.withLock { reaches in
            reaches.compactMap { reach in
                let end = min(reach.end, limit)
                return reach.reached < end - Self.tolerance || reach.stampedPastTheEnd > 0 ? (end, reach.reached) : nil
            }
        }
    }

    /// Throws if anything went wrong, or a track stopped short of its end,
    /// or of `limit` when the read stops there.
    func check(through limit: Double = .infinity) throws {
        guard count == 0, shortTracks(through: limit).isEmpty else {
            throw CompositionError.exportFailed(
                "Some of the sound couldn't be mixed, so the export stopped rather than save it with silence in it. Try exporting again."
            )
        }
    }
}
