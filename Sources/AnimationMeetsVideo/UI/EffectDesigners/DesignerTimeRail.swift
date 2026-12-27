import CoreMedia
import SwiftUI

/// The one timeline a designer has: the stretch it works on, drawn as the
/// timeline itself is and from the same parts. Its ruler, the loop bar under
/// it, the clip worked on with its neighbors faded either side, the markers
/// and the music's beats, and the timeline's own playhead down through
/// `lanes`, what the designer shows along that time. See docs/timeline.md,
/// "In the designers".
struct DesignerTimeRail<Lanes: View>: View {
    let hud: KeyframeGraphHUDs
    let timeline: Timeline
    /// What is shown across a width.
    let viewport: (CGFloat) -> TimelineViewport
    /// Where a loop region may be drawn here.
    let limits: CMTimeRange
    /// The clips worked on, whose own markers show, beside the timeline's
    /// and its sections', and which the others on their layer are faded
    /// next to.
    let markedClips: Set<UUID>
    @ViewBuilder let lanes: (TimelineViewport) -> Lanes

    init(
        hud: KeyframeGraphHUDs, timeline: Timeline, viewport: @escaping (CGFloat) -> TimelineViewport, limits: CMTimeRange, markedClips: Set<UUID>,
        @ViewBuilder lanes: @escaping (TimelineViewport) -> Lanes
    ) {
        self.hud = hud
        self.timeline = timeline
        self.viewport = viewport
        self.limits = limits
        self.markedClips = markedClips
        self.lanes = lanes
    }

    /// All of `window`, in the timeline's seconds, across the width.
    init(
        hud: KeyframeGraphHUDs, timeline: Timeline, window: ClosedRange<Double>, limits: CMTimeRange, markedClips: Set<UUID>,
        @ViewBuilder lanes: @escaping (TimelineViewport) -> Lanes
    ) {
        self.init(
            hud: hud, timeline: timeline, viewport: { TimelineViewport(showing: window, of: timeline, width: $0) },
            limits: limits, markedClips: markedClips, lanes: lanes
        )
    }

    /// Where a drag of the loop region snapped.
    @State private var snapTime: CMTime?

    var body: some View {
        GeometryReader { geometry in
            let viewport = self.viewport(geometry.size.width)
            DesignerBeats(project: hud.project, timeline: timeline) { beats in
                VStack(spacing: 0) {
                    DesignerRuler(hud: hud, timeline: timeline, viewport: viewport)
                    if let playback = hud.playback {
                        DesignerLoopRow(hud: hud, playback: playback, timeline: timeline, limits: limits, viewport: viewport, beats: beats, snapTime: $snapTime)
                    } else {
                        // The bar empty, in a picture of a designer.
                        Color.black.opacity(0.22).frame(height: LoopBar.height).background(Design.Surface.raised.color)
                    }
                    DesignerClipLane(project: hud.project, timeline: timeline, clips: markedClips, viewport: viewport)
                    lanes(viewport)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .overlay(alignment: .topLeading) { marks(beats, viewport, height: geometry.size.height) }
            }
        }
        .clipped()
    }

    private func marks(_ beats: [BeatMarker], _ viewport: TimelineViewport, height: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            if !beats.isEmpty {
                BeatMarkerOverlay(
                    markers: beats, framing: hud.project.beatFraming, frameRate: timeline.frameRate, viewport: viewport,
                    rulerHeight: DesignerRuler.height, height: height
                )
            }
            DesignerMarkerFlags(markers: timeline.placedMarkers(ofClips: markedClips), viewport: viewport)
            DesignerPlayhead(hud: hud, viewport: viewport, snapTime: snapTime, height: height)
        }
        .frame(width: viewport.width, height: height, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The ruler, which a click or a drag moves the playhead along. With the
/// focus, the left and right arrows move it a frame (ten with Shift), and
/// VoiceOver adjusts it a frame at a time.
struct DesignerRuler: View {
    let hud: KeyframeGraphHUDs
    let timeline: Timeline
    let viewport: TimelineViewport

    /// The timeline's own.
    static let height: CGFloat = 28
    private static let keys: Set<KeyEquivalent> = [.leftArrow, .rightArrow]

    @FocusState private var isFocused: Bool

    var body: some View {
        TimelineRuler(duration: timeline.duration, frameRate: timeline.frameRate, viewport: viewport)
            .frame(height: Self.height)
            .background(Design.Surface.raised.color)
            // The arrows are the ruler's while it has the focus, so it
            // says so.
            .overlay {
                Rectangle()
                    .strokeBorder(Design.accent, lineWidth: 1)
                    .opacity(isFocused ? 1 : 0)
                    .decorative()
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local).onChanged { drag in
                isFocused = true
                hud.onSeek(Self.time(atX: drag.location.x, in: viewport, of: timeline))
            })
            .focusable()
            .focused($isFocused)
            .focusEffectDisabled()
            .claimsKeys(Self.keys, while: $isFocused)
            .onKeyPress(keys: Self.keys) { press in
                let steps = press.modifiers.contains(.shift) ? 10 : 1
                step(frames: press.key == .leftArrow ? -steps : steps)
                return .handled
            }
            .help("Drag to move the playhead; with the ruler clicked, \u{2190} \u{2192} move it a frame")
            .accessibilityHidden(true)
            .overlay { Value(hud: hud, frameRate: timeline.frameRate, step: step) }
    }

    /// The frame under `x`, within what shows and the timeline.
    static func time(atX x: CGFloat, in viewport: TimelineViewport, of timeline: Timeline) -> CMTime {
        let seconds = viewport.seconds(atX: x.clamped(between: 0, and: viewport.width))
            .clamped(between: 0, and: max(0, timeline.duration.seconds))
        return timeline.snappedToFrame(CMTime(seconds: seconds, preferredTimescale: 600_000))
    }

    private func step(frames: Int) {
        let moved = CMTimeAdd(timeline.snappedToFrame(hud.playhead), CMTimeMultiply(timeline.frameDuration, multiplier: Int32(frames)))
        hud.onSeek(CMTimeMaximum(.zero, moved))
    }

    /// The playhead to VoiceOver. A view of its own, since it alone follows
    /// it.
    private struct Value: View {
        let hud: KeyframeGraphHUDs
        let frameRate: Double
        let step: (Int) -> Void

        var body: some View {
            Color.clear
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Playhead")
                .accessibilityValue(hud.playhead.timecode(frameRate: frameRate))
                .accessibilityHint("Adjust to move the playhead a frame")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: step(1)
                    case .decrement: step(-1)
                    @unknown default: break
                    }
                }
        }
    }
}

/// The loop bar in a designer: the timeline's region, as everywhere
/// (docs/loop-region.md). A view of its own, since it alone reads the loop.
private struct DesignerLoopRow: View {
    let hud: KeyframeGraphHUDs
    let playback: PlaybackModel
    let timeline: Timeline
    let limits: CMTimeRange
    let viewport: TimelineViewport
    let beats: [BeatMarker]
    @Binding var snapTime: CMTime?

    /// How far a dragged edge snaps, as on the timeline: 8 points.
    private static let snapDistance: CGFloat = 8

    var body: some View {
        let loop = playback.loop
        LoopBar(
            region: loop.region,
            timeline: timeline,
            limits: limits,
            x: { viewport.x(atSeconds: $0.seconds) },
            time: { CMTime(seconds: max(0, viewport.seconds(atX: $0)), preferredTimescale: 600) },
            snap: snapped,
            onSnapIndicator: { snapTime = $0 },
            onDraw: { region in
                loop.draw(region)
                TimelineAreaLayout.showLoopRow()
            },
            onAdjust: { loop.adjust(to: $0) },
            onRemove: { hud.deleteLoop() },
            onToggle: { hud.toggleLoop(over: limits, timeline: timeline) },
            isSelected: hud.isLoopSelected,
            onSelect: { hud.isLoopSelected = true },
            onSetColor: { loop.setColor($0) },
            onPickColor: { loop.pickColor() }
        )
        .frame(width: viewport.width, height: LoopBar.height)
        // The rail the bar's ink is worked out over (`Design.InkSurface.rail`).
        .background(Design.Surface.raised.color)
        // A press anywhere else lets go of it, so that Delete is that
        // thing's again.
        .onClickAnywhere(isActive: hud.isLoopSelected, outside: true) { hud.isLoopSelected = false }
        .onDisappear { hud.isLoopSelected = false }
    }

    /// The timeline's edges, the markers, the playhead and the beats shown.
    private func snapped(_ time: CMTime) -> CMTime? {
        guard Preferences.isSnapping else { return nil }
        let drawn = BeatMarkerOverlay.drawnMarkers(beats, pixelsPerSecond: viewport.pixelsPerSecond).map(\.time)
        let tolerance = CMTime(seconds: Double(Self.snapDistance / viewport.pixelsPerSecond), preferredTimescale: 600_000)
        return hud.project.snapTargets(in: timeline.id, playhead: hud.playhead, markers: drawn).nearest(to: time, within: tolerance, framed: true)
    }
}

/// The markers' flags at the ruler's foot, as on the timeline, with their
/// faint lines down from it. Only shown: they are moved on the timeline.
private struct DesignerMarkerFlags: View {
    let markers: [PlacedMarker]
    let viewport: TimelineViewport

    var body: some View {
        if !markers.isEmpty {
            Canvas { context, size in
                for marker in markers {
                    let x = viewport.x(atSeconds: marker.time.seconds)
                    guard x > -MarkerPennant.size.width, x < size.width + 1 else { continue }
                    let foot = DesignerRuler.height
                    context.fill(
                        Path(CGRect(x: x - 0.5, y: foot, width: 1, height: max(0, size.height - foot))),
                        with: .color(Design.timelineMarker.opacity(0.4))
                    )
                    MarkerPennant.draw(in: &context, atX: x, minY: foot - TimelineMarkerLane.height - 2, height: TimelineMarkerLane.height)
                }
            }
        }
    }
}

/// The timeline's playhead, which runs on the player's clock. A view of its
/// own, since it alone reads where it is.
private struct DesignerPlayhead: View {
    let hud: KeyframeGraphHUDs
    let viewport: TimelineViewport
    let snapTime: CMTime?
    let height: CGFloat

    var body: some View {
        LivePlayheadRail(
            playback: hud.playback, parked: hud.playhead, viewport: viewport,
            snapX: snapTime.map { viewport.x(atSeconds: $0.seconds) }, height: height
        )
    }
}
