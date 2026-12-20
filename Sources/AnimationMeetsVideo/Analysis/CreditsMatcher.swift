import CoreMedia
import Foundation

/// What is known of an episode that a repeated stretch can be told by:
/// how much its picture changes at every frame, and how loud it is. Both
/// are worked out as it is imported, so finding credits reads no media.
struct CreditsTrace: Sendable {
    /// In the time of the file in use, as `AssetAnalysis.tracks` are.
    var scores: ChangeScoreTrack?
    /// In original time.
    var audio: AudioEnvelope?
    /// What turns the scores' time into original time.
    var mapping = OriginalTimeMapping.identity
}

/// Where an episode has the same stretch as another, in its original time.
struct CreditsMatch: Equatable, Sendable {
    enum Agreement: Equatable, Sendable {
        /// The pictures change alike all the way through.
        case same
        /// The pictures match but for some of it, first at this many
        /// seconds into it: another cut of the same credits.
        case partly(differsAt: Double)
        /// The sound matches, and the pictures are too still to compare.
        case soundOnly
        /// The sound matches over other pictures, as when an ending's song
        /// plays over the last scene of an episode.
        case otherPictures
    }

    var range: CMTimeRange
    var agreement: Agreement

    /// Whether it is surely the same footage, so hiding it hides nothing
    /// that can't be found elsewhere.
    var isSameFootage: Bool { agreement == .same }
}

/// Finds a stretch of one episode in others, by how the picture changes
/// from frame to frame: the same footage changes alike, whatever is heard
/// over it. Sound finds it where the pictures are too still, and what it
/// finds over other pictures is told apart. See docs/credits.md for what
/// was measured to set the limits here.
enum CreditsMatcher {
    /// Shorter than this, unrelated footage can change alike by chance: one
    /// cut looks like any other.
    static let shortest = 12.0

    /// Both signals are compared at the loudness envelope's rate.
    private static let rate = Double(AudioEnvelope.windowsPerSecond)
    /// How far past its ends an episode is looked in, for credits that run
    /// up to its first or last frame and are cut a little shorter there.
    private static let overhang = Int(rate)

    /// Of pictures: 1 is the same. Unrelated footage can reach this in a
    /// short stretch, but not in most of its pieces.
    private static let pictureMatch = 0.55
    /// Of every piece of them, so that a part that differs is noticed.
    private static let picturePieceMatch = 0.5
    private static let picturePiece = Int(4 * rate)
    /// Fewer alike, and what matched is a cut or two that happen to fall
    /// together.
    private static let picturePiecesNeeded = 0.66
    /// Of sound, and of nearly every piece of it: effects over the song
    /// change some.
    private static let soundMatch = 0.8
    private static let soundPieceMatch = 0.7
    private static let soundPiece = Int(2 * rate)
    private static let soundPiecesNeeded = 0.9
    /// A change this small (of 255) is grain or a slow drift, which is
    /// encoded differently from one episode to the next.
    private static let stillScore: UInt8 = 2
    /// Between frames, at `rate`: a tenth of a second.
    private static let longestGap = 10.0

    /// Finds `range` of `source` in each candidate. Nil for those without
    /// it.
    static func find(_ range: CMTimeRange, in source: CreditsTrace, among candidates: [CreditsTrace]) throws -> [CreditsMatch?] {
        guard range.duration.seconds >= shortest else { return candidates.map { _ in nil } }
        let from = Int((range.start.seconds * rate).rounded()), count = Int((range.duration.seconds * rate).rounded())
        let pictures = source.scores.flatMap { pictureSignal($0, mapping: source.mapping).slice(from: from, count: count) }
        let sound = source.audio.flatMap { soundSignal($0).slice(from: from, count: count) }
        return try candidates.map { candidate in
            try Task.checkCancellation()
            return find(range, pictures: pictures, sound: sound, in: candidate)
        }
    }

    private static func find(_ range: CMTimeRange, pictures: [Double]?, sound: [Double]?, in candidate: CreditsTrace) -> CreditsMatch? {
        let theirPictures = candidate.scores.map { pictureSignal($0, mapping: candidate.mapping) }
        if let pictures, let theirPictures, let found = best(pictures, in: theirPictures.values), found.score >= pictureMatch,
           let pieces = comparePictures(pictures, with: theirPictures.values, at: found.index), pieces.alike >= picturePiecesNeeded {
            let agreement: CreditsMatch.Agreement = pieces.differsAt.map { .partly(differsAt: $0) } ?? .same
            return match(range, at: theirPictures.start + found.index, agreement, in: candidate)
        }
        guard let sound, let theirSound = candidate.audio.map(soundSignal),
              let found = best(sound, in: theirSound.values), found.score >= soundMatch,
              soundAgrees(sound, with: theirSound.values, at: found.index)
        else { return nil }
        let start = theirSound.start + found.index
        var agreement = CreditsMatch.Agreement.soundOnly
        if let pictures, let theirPictures, comparePictures(pictures, with: theirPictures.values, at: start - theirPictures.start) != nil {
            agreement = .otherPictures
        }
        return match(range, at: start, agreement, in: candidate)
    }

    /// The stretch as long as `range` from `start`, its ends on the
    /// candidate's frames.
    private static func match(_ range: CMTimeRange, at start: Int, _ agreement: CreditsMatch.Agreement, in candidate: CreditsTrace) -> CreditsMatch? {
        // Moved by how far it is, not to where it is, so what rounding
        // `range` to the rate took off isn't lost.
        let moved = CMTime(value: Int64(start) - Int64((range.start.seconds * rate).rounded()), timescale: CMTimeScale(rate))
        func frame(_ time: CMTime) -> CMTime {
            guard let scores = candidate.scores else { return time }
            return candidate.mapping.original(fromFile: scores.boundary(nearest: candidate.mapping.file(fromOriginal: time)))
        }
        let first = frame(CMTimeAdd(range.start, moved)), end = frame(CMTimeAdd(range.end, moved))
        let from = CMTimeMaximum(first, .zero)
        guard end > from else { return nil }
        return CreditsMatch(range: CMTimeRange(start: from, end: end), agreement: agreement)
    }

    // MARK: - Widening

    /// The furthest outside a mark that frames shared with it are looked
    /// for, in seconds.
    private static let widest = 1.0

    /// `range` and `matches` begun earlier, or ended later, where the files
    /// have the same frames just outside them, up to a cut in each: a mark
    /// begun at the second of two quick cuts leaves what is between them in
    /// every episode. Done only when most of the files agree how much.
    static func widen(
        _ range: CMTimeRange, in source: CreditsTrace, matches: [CreditsMatch?], among candidates: [CreditsTrace]
    ) -> (CMTimeRange, [CreditsMatch?]) {
        guard let scores = source.scores else { return (range, matches) }
        var range = range, matches = matches
        let same = matches.indices.filter { matches[$0]?.isSameFootage == true }
        for step in [-1, 1] {
            func edge(_ range: CMTimeRange) -> CMTime { step < 0 ? range.start : range.end }
            func moved(_ range: CMTimeRange, to time: CMTime) -> CMTimeRange {
                step < 0 ? CMTimeRange(start: time, end: range.end) : CMTimeRange(start: range.start, end: time)
            }
            let from = scores.frame(nearest: source.mapping.file(fromOriginal: edge(range)))
            var frames: [Int: Int] = [:]
            for index in same {
                guard let theirs = candidates[index].scores, let match = matches[index] else { continue }
                let there = theirs.frame(nearest: candidates[index].mapping.file(fromOriginal: edge(match.range)))
                frames[index] = sharedFrames(scores, from: from, theirs, from: there, step: step)
            }
            let counts = Dictionary(grouping: frames.values, by: { $0 }).mapValues(\.count)
            guard let most = counts.max(by: { $0.value < $1.value }), most.key > 0, most.value * 2 > same.count else { continue }
            range = moved(range, to: source.mapping.original(fromFile: scores.time(at: from + step * most.key)))
            for (index, count) in frames where count == most.key {
                guard let theirs = candidates[index].scores, let match = matches[index] else { continue }
                let there = theirs.frame(nearest: candidates[index].mapping.file(fromOriginal: edge(match.range)))
                let time = candidates[index].mapping.original(fromFile: theirs.time(at: there + step * count))
                matches[index]?.range = moved(match.range, to: time)
            }
        }
        return (range, matches)
    }

    /// How many frames on from `a` and `b` the two go on changing alike, up
    /// to the last cut they have together. 0 without enough change between
    /// to tell: two still pictures are alike too.
    private static func sharedFrames(_ ours: ChangeScoreTrack, from a: Int, _ theirs: ChangeScoreTrack, from b: Int, step: Int) -> Int {
        guard ours.times.indices.contains(a), theirs.times.indices.contains(b) else { return 0 }
        var shared = 0, moving = 0
        for count in 1... {
            let i = a + step * count, j = b + step * count
            guard ours.times.indices.contains(i), theirs.times.indices.contains(j),
                  abs(ours.times[i] - ours.times[a]) <= Int64(widest * Double(ours.timescale))
            else { break }
            let x = ours.scores[i], y = theirs.scores[j]
            if min(x, y) >= cutScore, moving >= 3 { shared = count }
            guard abs(Double(x).squareRoot() - Double(y).squareRoot()) < 1.5 else { break }
            if min(x, y) > stillScore { moving += 1 }
        }
        return shared
    }

    /// A change at least this big is a cut, for `sharedFrames`.
    private static let cutScore: UInt8 = 30

    // MARK: - Signals

    /// Values at `rate`, from the one at `start`.
    private struct Signal {
        var start: Int
        var values: [Double]

        func slice(from: Int, count: Int) -> [Double]? {
            let low = from - start
            guard count > 1, low >= 0, low + count <= values.count else { return nil }
            return Array(values[low..<(low + count)])
        }
    }

    /// The picture changes, joined from each frame to the next. As a spike
    /// at each frame they gave any two videos that move all the time the
    /// same comb, 24 teeth a second, and so a match. Their square roots, so
    /// cuts don't drown what moves between them.
    private static func pictureSignal(_ track: ChangeScoreTrack, mapping: OriginalTimeMapping) -> Signal {
        guard let last = track.times.indices.last else { return Signal(start: 0, values: []) }
        func place(_ index: Int) -> Double { mapping.original(fromFile: track.time(at: index)).seconds * rate }
        func value(_ index: Int) -> Double { track.scores[index] > stillScore ? Double(track.scores[index]).squareRoot() : 0 }
        let start = min(Int(place(0).rounded(.down)), 0) - overhang
        var values = [Double](repeating: 0, count: Int(place(last).rounded(.up)) - start + 1 + overhang)
        var here = place(0)
        for index in track.times.indices.dropLast() {
            let next = place(index + 1), gap = next - here
            defer { here = next }
            // Nothing is known between frames far apart.
            guard gap > 0, gap <= longestGap else { continue }
            let from = value(index), to = value(index + 1)
            guard from > 0 || to > 0 else { continue }
            for slot in stride(from: here.rounded(.up), to: next, by: 1) {
                values[Int(slot) - start] = from + (to - from) * (slot - here) / gap
            }
        }
        return Signal(start: start, values: values)
    }

    private static func soundSignal(_ envelope: AudioEnvelope) -> Signal {
        let silence = [Double](repeating: 0, count: overhang)
        return Signal(start: Int(envelope.startWindow) - overhang, values: silence + envelope.levels.map(Double.init) + silence)
    }

    // MARK: - Comparing

    /// Where `query` correlates best with a stretch of `signal`, each less
    /// its own mean, and how well: 1 is exactly alike.
    private static func best(_ query: [Double], in signal: [Double]) -> (index: Int, score: Double)? {
        let count = query.count
        guard count > 1, signal.count >= count else { return nil }
        let mean = query.reduce(0, +) / Double(count), centered = query.map { $0 - mean }
        let energy = centered.reduce(0) { $0 + $1 * $1 }
        guard energy > 1e-6 else { return nil }
        let products = AudioAlignment.crossCorrelation(centered, signal)
        var sum = 0.0, squares = 0.0
        for value in signal[..<count] { sum += value; squares += value * value }
        var best: (index: Int, score: Double)?
        for index in 0...(signal.count - count) {
            let theirs = squares - sum * sum / Double(count)
            // Next to nothing there matches nothing, rather than anything.
            if theirs > energy * 0.01 {
                let score = products[index + count - 1] / (energy * theirs).squareRoot()
                if score > best?.score ?? 0 { best = (index, score) }
            }
            guard index + count < signal.count else { break }
            let gone = signal[index], come = signal[index + count]
            sum += come - gone
            squares += come * come - gone * gone
        }
        return best
    }

    /// Looks at every piece of the pictures by itself: nil when too few of
    /// them move to say, else where they first differ and the share alike.
    private static func comparePictures(_ query: [Double], with signal: [Double], at index: Int) -> (differsAt: Double?, alike: Double)? {
        var compared = 0, pieces = 0, alike = 0
        var differs: Int?
        for (start, piece, theirs) in self.pieces(of: query, with: signal, at: index, length: picturePiece) {
            pieces += 1
            let moves = piece.contains { $0 > 0 }, theyMove = theirs.contains { $0 > 0 }
            guard moves || theyMove else { continue }
            compared += 1
            if correlation(piece, theirs) >= picturePieceMatch { alike += 1 } else { differs = differs ?? start }
        }
        guard compared > 0, compared * 2 >= pieces else { return nil }
        return (differs.map { Double($0) / rate }, Double(alike) / Double(compared))
    }

    private static func soundAgrees(_ query: [Double], with signal: [Double], at index: Int) -> Bool {
        let pieces = pieces(of: query, with: signal, at: index, length: soundPiece)
        let alike = pieces.filter { correlation($0.piece, $0.theirs) > soundPieceMatch }.count
        return Double(alike) >= Double(pieces.count) * soundPiecesNeeded
    }

    /// Overlapping by half, with the stretch of `signal` each is against.
    private static func pieces(
        of query: [Double], with signal: [Double], at index: Int, length: Int
    ) -> [(start: Int, piece: ArraySlice<Double>, theirs: ArraySlice<Double>)] {
        stride(from: 0, through: max(0, query.count - length), by: length / 2).compactMap { start in
            let end = min(start + length, query.count)
            guard index + start >= 0, index + end <= signal.count else { return nil }
            return (start, query[start..<end], signal[(index + start)..<(index + end)])
        }
    }

    private static func correlation(_ a: ArraySlice<Double>, _ b: ArraySlice<Double>) -> Double {
        let count = Double(a.count)
        let meanA = a.reduce(0, +) / count, meanB = b.reduce(0, +) / count
        var product = 0.0, energyA = 0.0, energyB = 0.0
        for (x, y) in zip(a, b) {
            product += (x - meanA) * (y - meanB)
            energyA += (x - meanA) * (x - meanA)
            energyB += (y - meanB) * (y - meanB)
        }
        guard energyA > 1e-9, energyB > 1e-9 else { return energyA < 1e-9 && energyB < 1e-9 ? 1 : 0 }
        return product / (energyA * energyB).squareRoot()
    }
}

private extension ChangeScoreTrack {
    /// The frame nearest to `time`, or one past the last for the end.
    func frame(nearest time: CMTime) -> Int {
        let target = boundary(nearest: time).seconds
        var low = 0, high = times.count
        while low < high {
            let middle = (low + high) / 2
            if self.time(at: middle).seconds < target - 1e-4 { low = middle + 1 } else { high = middle }
        }
        return low
    }

    /// The start of the frame nearest to `time`, or the end of the last.
    func boundary(nearest time: CMTime) -> CMTime {
        guard let last = times.last, times.count > 1 else { return time }
        let target = time.seconds * Double(timescale)
        var low = 0, high = times.count
        while low < high {
            let middle = (low + high) / 2
            if Double(times[middle]) < target { low = middle + 1 } else { high = middle }
        }
        let next = low < times.count ? times[low] : last + (last - times[times.count - 2])
        let before = low > 0 ? times[low - 1] : next
        return CMTime(value: target - Double(before) < Double(next) - target ? before : next, timescale: timescale)
    }
}
