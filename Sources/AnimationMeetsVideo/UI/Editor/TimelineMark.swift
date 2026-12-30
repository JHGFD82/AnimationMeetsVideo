import SwiftUI

/// The app's mark: a few bars of its own timeline, in the three clip tones
/// over the same groove the editor uses. Drawn rather than illustrated,
/// because the timeline is what the app is.
struct TimelineMark: View {
    var scale: CGFloat = 1
    /// How far along the playhead is, 0...1, on the loading screen: the
    /// bars it hasn't reached are dim. Nil parks it where it would be on a
    /// real timeline.
    var progress: Double?

    /// Its width at a scale of 1.
    static let width: CGFloat = 196
    private static let parked: CGFloat = 112
    private static let playheadWidth: CGFloat = 1.5
    private static let unreached = 0.3

    private struct Bar {
        let tone: Design.ClipTone
        let width: CGFloat
    }

    private let bars: [Bar] = [
        Bar(tone: .video, width: 86),
        Bar(tone: .nested, width: 44),
        Bar(tone: .video, width: 62),
        Bar(tone: .audio, width: 150),
    ]

    private var playheadX: CGFloat {
        let travel = Self.width - Self.playheadWidth
        return (progress.map { travel * min(max($0, 0), 1) } ?? Self.parked) * scale
    }

    var body: some View {
        tracks
            .opacity(progress == nil ? 1 : Self.unreached)
            .overlay(alignment: .leading) {
                if progress != nil {
                    tracks.mask(alignment: .leading) { Rectangle().frame(width: playheadX) }
                }
            }
            .overlay(alignment: .topLeading) {
                Rectangle()
                    .fill(Design.playhead)
                    .frame(width: Self.playheadWidth * scale, height: 27 * scale)
                    .offset(x: playheadX)
            }
            .accessibilityHidden(true)
    }

    private var tracks: some View {
        VStack(alignment: .leading, spacing: 2 * scale) {
            HStack(spacing: 2 * scale) {
                ForEach(Array(bars.prefix(3).enumerated()), id: \.offset) { _, item in
                    block(item, height: 14)
                }
            }
            Groove(subtle: true)
                .frame(width: Self.width * scale)
            block(bars[3], height: 9)
        }
    }

    private func block(_ item: Bar, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 2 * scale, style: .continuous)
            .fill(Design.clipFill(item.tone.color, selected: false))
            .overlay {
                RoundedRectangle(cornerRadius: 2 * scale, style: .continuous)
                    .strokeBorder(Design.bevelEdge, lineWidth: 1)
            }
            .frame(width: item.width * scale, height: height * scale)
    }
}
