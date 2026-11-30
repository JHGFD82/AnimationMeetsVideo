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
/// how far each tap truly got is what tells.
///
/// Measured on this machine: a track at its own speed is stamped and
/// handed frames to its end exactly, from the composition's start, gaps
/// and all. A retimed one isn't: its stamps run short or past the end
/// with the speed (by 0.03 s to 1 s), and it is handed 85% to 97% of its
/// length's frames. So a retimed track is judged by its frames alone, and
/// only against half its length; the reads that stop early stop at a
/// tenth or less. Playback and the scrubbers don't keep one; a lost
/// buffer there is a moment's dropout.
final class AudioMixFaults: Sendable {
    /// How far one tap's track should be read, and how far it was.
    final class Reach: Sendable {
        /// Where the track's sound starts and ends, in the composition's
        /// seconds: its first and last segments that aren't empty.
        let start: Double
        let end: Double
        /// Played at another speed, through a time-pitch algorithm, so its
        /// stamps aren't the composition's time.
        let retimed: Bool
        /// The furthest end of a buffer the tap was handed, as the bits of
        /// a Double: for those at or past 0, the bits order as the values.
        private let furthest = Atomic<UInt64>(0)
        /// Buffers stamped past the end by more than `slack`.
        private let pastTheEnd = Atomic<Int>(0)
        /// Buffers stamped with a time that isn't one (invalid or
        /// indefinite), which say nothing of how far it got.
        private let unstamped = Atomic<Int>(0)
        /// Buffers stamped with a time it could have reached.
        private let stamped = Atomic<Int>(0)
        /// The frames it was handed, and their rate as the bits of a
        /// Double.
        private let frames = Atomic<Int>(0)
        private let rate = Atomic<UInt64>(0)

        init(start: Double, end: Double, retimed: Bool = false) {
            self.start = start
            self.end = end
            self.retimed = retimed
        }

        /// How many seconds of sound it was handed, from the composition's
        /// start.
        var handedSeconds: Double {
            let rate = Double(bitPattern: self.rate.load(ordering: .relaxed))
            return rate > 0 ? Double(frames.load(ordering: .relaxed)) / rate : 0
        }

        /// Called from the tap's `process` with the frames it was handed
        /// and their rate: an add, and a store of the rate.
        func handed(_ count: Int, at sampleRate: Double) {
            frames.add(count, ordering: .relaxed)
            rate.store(sampleRate.bitPattern, ordering: .relaxed)
        }

        var reached: Double { Double(bitPattern: furthest.load(ordering: .relaxed)) }
        var stampedPastTheEnd: Int { pastTheEnd.load(ordering: .relaxed) }
        var unstampedBuffers: Int { unstamped.load(ordering: .relaxed) }
        var stampedBuffers: Int { stamped.load(ordering: .relaxed) }

        /// How far past its end a track's last buffer may be stamped: it
        /// can run on by up to a buffer, about 85 ms.
        static let slack = 1.0

        /// Called from the tap's `process` with where its buffer ends: a
        /// load, and a store only when it is further.
        func reach(_ seconds: Double) {
            guard seconds.isFinite else {
                unstamped.add(1, ordering: .relaxed)
                return
            }
            guard seconds <= end + Self.slack else {
                pastTheEnd.add(1, ordering: .relaxed)
                return
            }
            stamped.add(1, ordering: .relaxed)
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

    /// A record of how far a track whose sound runs from `start` to `end`
    /// seconds, `retimed` or not, is read, for its tap; made with the mix,
    /// not while it plays.
    func reach(start: Double, end: Double, retimed: Bool = false) -> Reach {
        let reach = Reach(start: start, end: end, retimed: retimed)
        reaches.withLock { $0.append(reach) }
        return reach
    }

    /// The tracks read from `from` to `limit` that stopped short of their
    /// ends, or of `limit` when the read stops first, or were handed sound
    /// stamped well past them: each one's end and how far it got. A track
    /// with no sound in the range isn't asked to get anywhere; one whose
    /// buffers all came without a time can't be judged, so isn't either.
    func shortTracks(from start: Double = 0, through limit: Double = .infinity) -> [(end: Double, reached: Double)] {
        reaches.withLock { reaches in
            reaches.compactMap { reach in
                guard reach.end > start, reach.start < limit else { return nil }
                if reach.retimed {
                    let end = min(reach.end, limit)
                    return reach.handedSeconds < end / 2 ? (end, reach.handedSeconds) : nil
                }
                if reach.stampedPastTheEnd > 0 { return (reach.end, reach.reached) }
                if reach.stampedBuffers == 0, reach.unstampedBuffers > 0 { return nil }
                let end = min(reach.end, limit)
                return reach.reached < end - Self.tolerance ? (end, reach.reached) : nil
            }
        }
    }

    /// Throws if anything went wrong, or a track read from `start` to
    /// `limit` stopped short (`shortTracks`).
    func check(from start: Double = 0, through limit: Double = .infinity) throws {
        guard count == 0, shortTracks(from: start, through: limit).isEmpty else {
            throw CompositionError.exportFailed(
                "Some of the sound couldn't be mixed, so the export stopped rather than save it with silence in it. Try exporting again."
            )
        }
    }
}
