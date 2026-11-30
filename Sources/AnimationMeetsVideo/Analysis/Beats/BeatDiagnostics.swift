import Accelerate
import Foundation

/// What detection weighed in placing a song's beats, for logging against
/// annotated music (`BeatDetector.detect(url:progress:diagnostics:)`).
/// Nothing reads it to decide anything: it is there so the first run on
/// annotated songs can say how often a planned change would fire, and
/// whether it would be right, before it is made.
struct BeatDiagnostics: Sendable, Equatable {
    /// The curve the beats were placed on; nil when none were found.
    var source: BeatTracker.Source?
    var beatsPerMinute: Double?
    /// The pulse check's view of the flux, whether it passed or not, so
    /// its thresholds can be placed among real songs; nil for audio too
    /// short or with nothing standing out.
    var pulse: BeatTracker.Confidence?
    /// Tempos whose score over the whole song is within
    /// `BeatTracker.candidateMargin` of the best, best first, with their
    /// scores (`BeatTracker.tempoCandidates`), so the margin a
    /// tie-breaker would need can be read off real songs. A fast one drop
    /// scores 100 BPM 1, 75 BPM 0.95 and 150 BPM 0.89 on the transient
    /// curve: its hats support every multiple of 200 ms, and only the bar
    /// says which divides it.
    var tempoCandidates: [TempoCandidate]
    /// The transient curve's strongest repetition at two to four times the
    /// best tempo's period, in seconds: usually the bar. A tie-breaker would
    /// prefer the tied tempo whose period divides it.
    var barSeconds: Double?
    /// `BeatTracker.gridAgreement` of the beats on the transient curve.
    /// Fitted to the input, so it can't tell a pulse from none; it may show
    /// a tempo fitted at 3:2 or 2:3, which scored 0.33 against 0.62 or more
    /// for every correct one on synthetic kits.
    var gridAgreement: Double?

    struct TempoCandidate: Sendable, Equatable {
        var beatsPerMinute: Double
        /// Over the best candidate's, which is 1.
        var score: Double
    }
}

extension BeatTracker {
    /// How close to the best tempo's score another must be to be logged as
    /// a candidate: wide, so real songs show what margin a tie-breaker
    /// would need.
    static let candidateMargin = 0.15

    /// The tempos `curve` supports about as well as the best over the whole
    /// song, and its bar (see `BeatDiagnostics`): its autocorrelation at
    /// every period in the tempo range, weighted toward `preferredBPM` as
    /// `periods` weighs a stretch's, scaled so the best is 1; the local
    /// peaks within `candidateMargin` of it, best first. Empty for a curve
    /// too short or with nothing standing out.
    static func tempoCandidates(
        of curve: [Float], framesPerSecond: Double
    ) -> (candidates: [BeatDiagnostics.TempoCandidate], barSeconds: Double?) {
        guard framesPerSecond.isFinite, framesPerSecond > 0, let onsets = prepared(curve, framesPerSecond: framesPerSecond)
        else { return ([], nil) }
        let shortest = max(2, Int((framesPerSecond * 60 / maximumBPM).rounded(.down)))
        let longest = Int((framesPerSecond * 60 / minimumBPM).rounded(.up))
        guard shortest < longest, 4 * longest < onsets.count else { return ([], nil) }
        func correlation(_ lag: Int) -> Double {
            var sum: Float = 0
            onsets.withUnsafeBufferPointer { buffer in
                vDSP_dotpr(buffer.baseAddress!, 1, buffer.baseAddress! + lag, 1, &sum, vDSP_Length(onsets.count - lag))
            }
            return Double(sum) / Double(onsets.count - lag)
        }
        let preferred = framesPerSecond * 60 / preferredBPM
        let lags = Array(shortest...longest)
        let scores = lags.map { lag -> Double in
            let octaves = log2(Double(lag) / preferred) / 1.4
            return correlation(lag) * exp(-0.5 * octaves * octaves)
        }
        guard let best = scores.max(), best > 0 else { return ([], nil) }
        let peaks = scores.indices.filter { index in
            (index == 0 || scores[index] >= scores[index - 1]) && (index == scores.count - 1 || scores[index] >= scores[index + 1])
                && scores[index] >= (1 - candidateMargin) * best
        }.sorted { scores[$0] > scores[$1] }
        let candidates = peaks.map {
            BeatDiagnostics.TempoCandidate(beatsPerMinute: framesPerSecond * 60 / Double(lags[$0]), score: scores[$0] / best)
        }
        guard let top = peaks.first else { return ([], nil) }
        let period = lags[top]
        let longLags = Array((2 * period)...min(4 * period + 1, onsets.count / 2))
        let bar = longLags.max { correlation($0) < correlation($1) }
        return (candidates, bar.map { Double($0) / framesPerSecond })
    }

    /// How much of what is heard falls on the beats: the share of the
    /// height of `curve`'s peaks, standing above the surrounding second
    /// (`prepared`), from the first beat to the last, within `gridReach`
    /// seconds of a beat or of the point halfway to the next. For logging
    /// only (`BeatDiagnostics`): the chain was fitted to the curve, so a
    /// chain laid over random hits that pass the pulse check scores as
    /// high (0.63 to 0.75 on synthetic decoys) as correct kits at half
    /// tempo or swung (0.62 to 0.76). Nil with fewer than two beats or
    /// nothing standing out.
    static func gridAgreement(of frames: [Int], on curve: [Float], framesPerSecond: Double) -> Double? {
        guard frames.count >= 2, let first = frames.first, let last = frames.last, last > first,
              let onsets = prepared(curve, framesPerSecond: framesPerSecond)
        else { return nil }
        let reach = gridReach * framesPerSecond
        var points: [Double] = []
        for (beat, next) in zip(frames, frames.dropFirst()) { points += [Double(beat), Double(beat + next) / 2] }
        points.append(Double(last))
        let margin = Int(reach.rounded(.up))
        var on = 0.0, all = 0.0, point = 0
        let low = max(1, first - margin), high = min(onsets.count - 1, last + margin + 1)
        guard low < high else { return nil }
        for frame in low..<high {
            let value = onsets[frame]
            guard value > 0, value >= onsets[frame - 1], value >= onsets[frame + 1] else { continue }
            while point + 1 < points.count, points[point + 1] <= Double(frame) { point += 1 }
            let after = point + 1 < points.count ? abs(points[point + 1] - Double(frame)) : .infinity
            all += Double(value)
            if min(abs(Double(frame) - points[point]), after) <= reach { on += Double(value) }
        }
        return all > 0 ? on / all : nil
    }

    static let gridReach = 0.02
}
