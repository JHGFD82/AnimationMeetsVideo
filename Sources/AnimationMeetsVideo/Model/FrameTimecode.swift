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
    /// a sum of them, of frames ("36", "24*3"). A field may be left out
    /// (":12") or run over ("0:48"). Nil when it is neither.
    static func frames(_ text: String, frameRate: Double) -> Int? {
        let text = text.trimmingCharacters(in: .whitespaces)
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

    /// More than any timeline has, and few enough to multiply a frame by.
    private static let most = 1_000_000_000

    private static func framesPerSecond(_ rate: Double) -> Int {
        rate.isFinite ? max(1, Int(rate.rounded())) : 1
    }
}
