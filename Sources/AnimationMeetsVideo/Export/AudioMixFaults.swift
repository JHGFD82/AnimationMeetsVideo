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
/// stamp well past the end counts as a fault rather than as reaching it.
///
/// Measured on this machine (F141): every track, retimed or not, is
/// handed frames from the read's first, gaps and all, to its sound's end
/// and past it, a retimed one through the stretch that drains its
/// time-pitch stage (`RetimedSoundFlush`, F142, F146). So each is judged
/// first by its frames, which must cover its sound from where the read
/// starts. A track at its own speed is stamped to its end exactly, and is
/// judged by its stamps too. A retimed one isn't: its stamps run past its
/// sound's end with its speed, a third of a second at twice it, 11 s at
/// 32 times, so only a stamp well past that is a fault. A read that ends
/// inside a retimed stretch is handed short of its end by what the stage
/// holds back, about 0.1 s of source; no export reads so. Playback and the
/// scrubbers don't keep one; a lost buffer there is a moment's dropout.
final class AudioMixFaults: Sendable {
    /// How far one tap's track should be read, and how far it was.
    final class Reach: Sendable {
        /// Where the track's sound starts and ends, in the composition's
        /// seconds: its first and last segments that aren't empty, up to
        /// the drain that may follow.
        let start: Double
        let end: Double
        /// Played at another speed, through a time-pitch algorithm, so its
        /// stamps aren't the composition's time.
        let retimed: Bool
        /// Its stretches played at another speed, in the composition's
        /// seconds, with how many seconds of source each plays a second.
        let stretches: [Stretch]
        /// The furthest end of a buffer the tap was handed, as the bits of
        /// a Double: for those at or past 0, the bits order as the values.
        private let furthest = Atomic<UInt64>(0)
        /// Buffers stamped past the end by more than `pastTheEndMargin`.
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

        struct Stretch: Sendable {
            var start: Double
            var end: Double
            var rate: Double
        }

        init(start: Double, end: Double, retimed: Bool = false, stretches: [Stretch] = []) {
            self.start = start
            self.end = end
            self.retimed = retimed || !stretches.isEmpty
            self.stretches = stretches
            let fastest = stretches.map(\.rate).max() ?? 1
            pastTheEndMargin = self.retimed ? 1 + fastest / 2 : 1
        }

        /// How many seconds of sound it was handed, from the read's start.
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

        /// How far past its end a buffer may be stamped before it counts as
        /// a fault, in seconds. At its own speed a last buffer runs on by
        /// up to one, about 85 ms. Retimed, buffers run on through the
        /// drain and past it with the speed: measured to 0.38 s at 4 times,
        /// 1.33 s at 10, 4.5 s at 20 and 11.2 s at 32; a tap held after its
        /// source audio is stamped hundreds of seconds on (F141).
        let pastTheEndMargin: Double

        /// Called from the tap's `process` with where its buffer ends: a
        /// load, and a store only when it is further.
        func reach(_ seconds: Double) {
            guard seconds.isFinite else {
                unstamped.add(1, ordering: .relaxed)
                return
            }
            guard seconds <= end + pastTheEndMargin else {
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

        /// What the time-pitch stage holds back of a read ending at `limit`,
        /// in the composition's seconds: nothing unless it ends inside a
        /// retimed stretch, where up to `heldBack` of its source is.
        func heldBack(endingAt limit: Double) -> Double {
            guard let stretch = stretches.first(where: { $0.start < limit && limit < $0.end }) else { return 0 }
            return Self.heldBack / stretch.rate
        }

        /// Seconds of source a time-pitch stage holds back where a read
        /// stops inside its stretch: measured to 0.107 s keeping pitch.
        static let heldBack = 0.12

        /// Why its read from `start` to `limit` fell short, or nil when it
        /// didn't or has no sound there.
        func shortfall(from start: Double, through limit: Double) -> String? {
            guard end > start, self.start < limit else { return nil }
            let end = min(self.end, limit)
            if stampedPastTheEnd > 0 {
                return "\(stampedPastTheEnd) buffers stamped more than \(pastTheEndMargin) s past its end at \(self.end) s"
            }
            let expected = end - start, handed = handedSeconds
            let allowed = AudioMixFaults.tolerance + heldBack(endingAt: limit)
            if handed < expected - allowed {
                return "handed \(handed) s of the \(expected) s from \(start) s to \(end) s, allowing \(allowed) s"
            }
            if !retimed, stampedBuffers > 0, reached < end - AudioMixFaults.tolerance {
                return "stamped to \(reached) s of \(end) s"
            }
            return nil
        }
    }

    /// How far short of its end a track may stop: a buffer is about 85 ms.
    static let tolerance = 0.05

    /// How long its taps' `process` calls took against the length of the
    /// buffer each was asked for. Offline, AudioToolbox unprepared a tap
    /// under a call held a fifth of a second, and with two tapped tracks
    /// then crashed (F131, code-review-notes.md): this says how near a read
    /// came. Every call is counted, those that failed or were silenced too.
    struct Timing: Equatable, Sendable, CustomStringConvertible {
        var processes = 0
        /// Calls that took over half their buffer's length, and over all of
        /// it: playing, the latter puts playback behind.
        var overHalf = 0
        var overWhole = 0
        /// The most of its buffer's length one call took.
        var worst = 0.0

        var description: String {
            "\(processes) tap calls, \(overHalf) over half their buffer's length and \(overWhole) over all of it, "
                + "the longest \(String(format: "%.1f", worst * 100))% of it"
        }
    }

    private let processes = Atomic<Int>(0)
    private let overHalf = Atomic<Int>(0)
    private let overWhole = Atomic<Int>(0)
    /// `Timing.worst` in millionths.
    private let worstShare = Atomic<UInt64>(0)

    /// Called from a tap's `process` with the share of its buffer's length
    /// it took: an add, two compares, and a store only for a new worst.
    func timed(share: Double) {
        processes.add(1, ordering: .relaxed)
        if share > 0.5 { overHalf.add(1, ordering: .relaxed) }
        if share > 1 { overWhole.add(1, ordering: .relaxed) }
        let millionths = UInt64(max(0, min(share, 1e6)) * 1e6)
        var current = worstShare.load(ordering: .relaxed)
        while millionths > current {
            let (exchanged, now) = worstShare.compareExchange(expected: current, desired: millionths, ordering: .relaxed)
            if exchanged { break }
            current = now
        }
    }

    var timing: Timing {
        Timing(
            processes: processes.load(ordering: .relaxed), overHalf: overHalf.load(ordering: .relaxed),
            overWhole: overWhole.load(ordering: .relaxed), worst: Double(worstShare.load(ordering: .relaxed)) / 1e6
        )
    }

    private let faults = Atomic<Int>(0)
    private let reaches = Synchronization.Mutex<[Reach]>([])

    /// How many buffers or callbacks went wrong.
    var count: Int { faults.load(ordering: .relaxed) }

    /// Called from a tap's callbacks: an atomic add, nothing else.
    func record() {
        faults.add(1, ordering: .relaxed)
    }

    /// A record of how far a track whose sound runs from `start` to `end`
    /// seconds, `retimed` or with `stretches` at other speeds, is read, for
    /// its tap; made with the mix, not while it plays.
    func reach(start: Double, end: Double, retimed: Bool = false, stretches: [Reach.Stretch] = []) -> Reach {
        let reach = Reach(start: start, end: end, retimed: retimed, stretches: stretches)
        reaches.withLock { $0.append(reach) }
        return reach
    }

    /// Every track's record, in the order the mix made them.
    var recorded: [Reach] { reaches.withLock { $0 } }

    /// The tracks read from `start` to `limit` that fell short, each with
    /// why: handed less than their sound from `start` to their end, or to
    /// `limit` when the read stops first; stamped well past their end; or,
    /// at their own speed, stamped short of it. A track with no sound in
    /// the range isn't asked to get anywhere.
    func shortTracks(from start: Double = 0, through limit: Double = .infinity) -> [String] {
        reaches.withLock { reaches in
            reaches.compactMap { $0.shortfall(from: start, through: limit) }
        }
    }

    /// Throws if anything went wrong, or a track read from `start` to
    /// `limit` fell short (`shortTracks`), logging why. Logs how long the
    /// taps' calls took either way (`timing`).
    func check(from start: Double = 0, through limit: Double = .infinity) throws {
        exportLog.notice("A mix read's taps: \(self.timing.description, privacy: .public)")
        let short = shortTracks(from: start, through: limit)
        guard count == 0, short.isEmpty else {
            exportLog.error("A mix read fell short: \(self.count) faults; \(short.joined(separator: "; "), privacy: .public)")
            throw CompositionError.exportFailed(
                "Some of the sound couldn't be mixed, so the export stopped rather than save it with silence in it. Try exporting again."
            )
        }
    }
}
