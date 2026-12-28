import CoreMedia
import SwiftUI

/// The playhead drawn over the tracks. While playing it runs on the
/// player's own clock (`PlayheadRail.Following`), so following it redraws
/// nothing, not even this view; parked, it shows `parked`.
struct LivePlayheadRail: View {
    /// Nil in a picture of a designer, which has no player.
    let playback: PlaybackModel?
    let parked: CMTime
    let viewport: TimelineViewport
    /// Called with the playhead's time when it leaves the view while
    /// playing (including when playing starts with it out of view), so the
    /// timeline can page after it. Nil not to follow.
    var onLeaveView: ((CMTime) -> Void)?
    let snapX: CGFloat?
    let height: CGFloat

    var body: some View {
        let x = viewport.x(atSeconds: parked.seconds)
        PlayheadRail(
            playheadX: x,
            isPlayheadVisible: (-1...(viewport.width + 1)).contains(x),
            snapX: snapX,
            height: height,
            following: playback.flatMap { playback in
                guard playback.isPlaying else { return nil }
                return PlayheadRail.Following(
                    player: playback.player,
                    pixelsPerSecond: viewport.pixelsPerSecond,
                    originX: viewport.x(atSeconds: 0),
                    seconds: viewport.contentSeconds,
                    generation: playback.followGeneration,
                    isLooping: playback.loop.activeRange != nil,
                    onLeaveView: onLeaveView
                )
            }
        )
        .frame(width: viewport.width, height: height)
    }
}

/// The timeline's playhead where time isn't laid out evenly across, as in a
/// graph or a lane of a retimed or looped clip: placed by `x` on each
/// display frame while the player plays, since one steady motion across
/// (`PlayheadRail.Following`) won't do, and at `parked` otherwise. A view of
/// its own wherever it is used, since it alone follows playing.
struct PlacedPlayheadRail: View {
    let playback: PlaybackModel?
    let parked: CMTime
    let width: CGFloat
    let height: CGFloat
    /// Whether its head shows, on the ruler at the top.
    let hasHead: Bool
    /// Where a timeline time is across `width`; nil for one not on it.
    let x: (CMTime) -> CGFloat?

    /// Room either side for half the head.
    private static let margin: CGFloat = 8

    var body: some View {
        let playing = playback.flatMap { $0.isPlaying ? $0 : nil }
        SwiftUI.TimelineView(.animation(paused: playing == nil)) { _ in
            rail(at: playing.map { $0.player.currentTime() }.flatMap { $0.isNumeric ? $0 : nil } ?? parked)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func rail(at time: CMTime) -> some View {
        let x = self.x(time).flatMap { $0 >= -0.5 && $0 <= width + 0.5 ? $0 : nil }
        return PlayheadRail(
            playheadX: (x ?? 0) + Self.margin, isPlayheadVisible: x != nil, snapX: nil, height: height,
            // Off the top without one.
            headTop: hasHead ? 0 : -20
        )
        .frame(width: width + Self.margin * 2, height: height)
        .offset(x: -Self.margin)
    }
}

/// The playhead's timecode in the timeline's header, following the player
/// while it plays, like `LivePlayheadRail`.
struct PlayheadTimecode: View {
    let playback: PlaybackModel
    let parked: CMTime
    let frameRate: Double

    var body: some View {
        Text((playback.isPlaying ? playback.currentTime : parked).timecode(frameRate: frameRate))
            .font(Design.Typeface.numericSmall)
            .foregroundStyle(Design.textSecondary)
    }
}

/// The ruler as VoiceOver reaches it: the playhead, whose value is its
/// timecode and which adjusting steps a frame. A view of its own so that
/// the ruler's drawing isn't built again as the playhead moves.
struct PlayheadAccessibilityElement: View {
    let playhead: PlayheadState
    let frameRate: Double
    let step: (_ frames: Int) -> Void

    var body: some View {
        Color.clear
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Playhead")
            .accessibilityValue(playhead.time.timecode(frameRate: frameRate))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: step(1)
                case .decrement: step(-1)
                @unknown default: break
                }
            }
    }
}
