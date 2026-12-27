import CoreMedia
import Foundation

/// A number of frames written as a timecode, and read back as typed: for a
/// field whose value is a moment. Frames are counted at the rate rounded to
/// whole frames, as `CMTime.timecode(frameRate:)` counts them.
enum FrameTimecode {
    /// "1:12", "12:05:00", or "\u{2212}0:03" before zero.
    static func text(_ frames: Int, frameRate: Double) -> String {
        let base = framesPerSecond(frameRate)
        let time = CMTime(value: CMTimeValue(abs(frames)), timescale: CMTimeScale(base))
        return (frames < 0 ? "\u{2212}" : "") + time.compactTimecode(frameRate: Double(base))
    }

    /// The frames `text` says: a timecode of two to four fields, frames
    /// last ("1:12", "12:05:00", ";" doing for ":"), or a plain number, or
    /// a sum of them, of frames ("36", "24*3"), or amounts with their units
    /// ("3m 2s", "20f", "1.5s"). A field may be left out (":12", "3:") or
    /// run over ("0:48"), and so may an amount ("48f"). Nil when it is none
    /// of these.
    static func frames(_ text: String, frameRate: Double) -> Int? {
        let text = text.trimmingCharacters(in: .whitespaces)
        if let amounts = unitFrames(text, frameRate: frameRate) { return amounts }
        guard text.contains(where: { $0 == ":" || $0 == ";" }) else {
            guard let number = NumericExpression.evaluate(text), number.isFinite, abs(number) <= Double(most) else { return nil }
            return Int(number.rounded())
        }
        let isNegative = text.hasPrefix("-") || text.hasPrefix("\u{2212}")
        let fields = (isNegative ? text.dropFirst() : text[...])
            .split(omittingEmptySubsequences: false) { $0 == ":" || $0 == ";" }
        guard (2...4).contains(fields.count), fields.contains(where: { !$0.isEmpty }),
              fields.allSatisfy({ $0.count <= 6 && $0.allSatisfy { $0.isASCII && $0.isNumber } })
        else { return nil }
        let numbers = fields.map { Int($0) ?? 0 }
        let seconds = numbers.dropLast().reduce(0) { $0 * 60 + $1 }
        let frames = seconds * framesPerSecond(frameRate) + numbers[numbers.count - 1]
        guard frames <= most else { return nil }
        return isNegative ? -frames : frames
    }

    /// The frames of amounts with their units, in hours, minutes, seconds
    /// and frames, each at most once: "1h 3m", "3m2s", "2.5 s". A part of a
    /// frame goes to the nearest. Units count as a timecode's fields do, so
    /// "3m" is 3:00:00 whatever the rate. Nil when it isn't all of those.
    private static func unitFrames(_ text: String, frameRate: Double) -> Int? {
        let isNegative = text.hasPrefix("-") || text.hasPrefix("\u{2212}")
        var rest = (isNegative ? text.dropFirst() : text[...]).drop(while: \.isWhitespace)
        let second = Double(framesPerSecond(frameRate))
        var total = 0.0, used: Set<Double> = []
        guard !rest.isEmpty else { return nil }
        while !rest.isEmpty {
            let number = rest.prefix { $0.isASCII && ($0.isNumber || $0 == ".") }
            rest = rest.dropFirst(number.count).drop(while: \.isWhitespace)
            let unit = rest.prefix(while: \.isLetter)
            rest = rest.dropFirst(unit.count).drop(while: \.isWhitespace)
            let frames: Double
            switch unit.lowercased() {
            case "h", "hr", "hrs", "hour", "hours": frames = 3_600 * second
            case "m", "min", "mins", "minute", "minutes": frames = 60 * second
            case "s", "sec", "secs", "second", "seconds": frames = second
            case "f", "fr", "frame", "frames": frames = 1
            default: return nil
            }
            guard let amount = Double(number), used.insert(frames).inserted else { return nil }
            total += amount * frames
        }
        guard total <= Double(most) else { return nil }
        let frames = Int(total.rounded())
        return isNegative ? -frames : frames
    }

    /// More than any timeline has, and few enough to multiply a frame by.
    private static let most = 1_000_000_000

    private static func framesPerSecond(_ rate: Double) -> Int {
        rate.isFinite ? max(1, Int(rate.rounded())) : 1
    }
}
