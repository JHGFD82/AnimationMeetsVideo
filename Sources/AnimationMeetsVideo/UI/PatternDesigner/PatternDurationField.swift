import CoreMedia
import SwiftUI

/// A pattern's length in frames, to type, drag or step: large first in its
/// settings, and small in the Pattern Designer's strip. Where footage ends
/// the pattern it is only shown. A pattern of one frame with keyframes is
/// offered enough frames to show them in.
struct PatternDurationField: View {
    @Binding var project: EditingProject
    let timeline: Timeline
    let isLarge: Bool

    var body: some View {
        let frames = timeline.durationInFrames
        let typeface = isLarge ? Design.Typeface.display : Design.Typeface.numeric
        HStack(spacing: Design.Space.step) {
            if let shortest = project.shortestLength(of: timeline) {
                let range = framesAllowed(from: shortest)
                NumericField(
                    value: Double(frames), unit: " frames", fractionDigits: 0, typeface: typeface,
                    label: { Self.name(Int($0.rounded())) }, dragStep: 0.1, dragRange: Double(range.lowerBound)...Double(range.upperBound),
                    accessibilityName: "Duration"
                ) { setFrames($0, within: range) }
                Stepper("Duration", value: Binding(get: { frames }, set: { setFrames(Double($0), within: range) }), in: range)
                    .labelsHidden()
                    .controlSize(.small)
                    .help("Make the pattern a frame shorter or longer")
                    .accessibilityValue(Self.name(frames))
                if let offered = project.framesToOffer(timeline) {
                    Button("Make It \(offered) Frames") { setFrames(Double(offered), within: range) }
                        .controlSize(.small)
                        .fixedSize()
                        .help("Give the pattern a second, so that its keyframes have time to show")
                }
            } else {
                Text(Self.name(frames))
                    .font(typeface)
                    .foregroundStyle(Design.textPrimary)
                    .fixedSize()
                    .help("It lasts as long as what is in it. Trim that to change it.")
                    .accessibilityLabel("Duration")
                    .accessibilityValue(Self.name(frames))
            }
        }
    }

    /// From the shortest it can be to a day.
    private func framesAllowed(from shortest: CMTime) -> ClosedRange<Int> {
        let least = max(1, Int((shortest.seconds / timeline.frameDuration.seconds).rounded()))
        return least...max(least, Int(86_400 / timeline.frameDuration.seconds))
    }

    private func setFrames(_ frames: Double, within range: ClosedRange<Int>) {
        let frames = frames.rounded().clamped(between: Double(range.lowerBound), and: Double(range.upperBound))
        guard frames.isFinite else { return }
        project.setLength(ofPattern: timeline.id, to: CMTimeMultiply(timeline.frameDuration, multiplier: Int32(frames)))
    }

    static func name(_ frames: Int) -> String { frames == 1 ? "1 frame" : "\(frames) frames" }
}
