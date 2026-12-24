import CoreMedia
import SwiftUI

/// Maps the selected clip's trimmed range onto the effects panel's lanes,
/// which all show the same stretch of time: from the clip's start to its
/// end, and the frame after it, the next clip's first (`ClipSpanMarks`). Keyframes count in the clip's source time, so a keyframe's place in
/// the lane is how far it is past the trim start.
struct ClipLaneGeometry {
    let clip: TimelineClip
    let timeline: Timeline
    /// The width of the clip in every lane, without the frame after it.
    let width: CGFloat
    /// The iteration of a looped clip the lane's keyframes are in, for its
    /// speed's, which repeat in every one; nil for the others, which run
    /// across the clip.
    var iteration: TimelineClip?

    /// What the lane's source times are placed by.
    var timed: TimelineClip { iteration ?? clip }

    /// The lanes' geometry for the clip's speed.
    var forSpeed: ClipLaneGeometry {
        var geometry = self
        if clip.loop != nil { geometry.iteration = clip.shownIteration }
        return geometry
    }

    var duration: Double { max(clip.placedDuration.seconds, 0.001) }
    var pixelsPerSecond: CGFloat { width / CGFloat(duration) }
    /// The width of the frame after the clip, past `width`.
    var nextFrameWidth: CGFloat { max(pixelsPerSecond * CGFloat(timeline.frameDuration.seconds), ClipSpanMarks.leastFrameWidth) }
    /// The whole width of every lane.
    var laneWidth: CGFloat { width + nextFrameWidth }

    /// How much of `window`, the lanes' width before zooming, the clip
    /// has, leaving room for the frame after it.
    static func clipWidth(of clip: TimelineClip, in timeline: Timeline, window: CGFloat) -> CGFloat {
        let duration = max(clip.placedDuration.seconds, 0.001), frame = timeline.frameDuration.seconds
        let trueWidth = window * CGFloat(frame / (duration + frame))
        return window - max(trueWidth, ClipSpanMarks.leastFrameWidth)
    }

    /// A source time as a time in the lane (0 at the clip's start), where it
    /// is shown, which differs from its distance from the trim start when
    /// the clip is retimed (`TimelineClip.shownSourceTime`).
    func lane(fromSource time: CMTime) -> CMTime {
        CMTimeSubtract(timed.timelineTime(forShownSourceTime: time, frame: timeline.frameDuration), clip.startOffset)
    }

    func source(fromLane time: CMTime) -> CMTime {
        let shown = timed.shownSourceTime(atTimelineTime: CMTimeAdd(clip.startOffset, time), frame: timeline.frameDuration)
        guard let iteration else { return shown }
        // One dragged past the iteration stops at its edge.
        return CMTimeMinimum(CMTimeMaximum(shown, iteration.trimStart), iteration.trimEnd)
    }

    /// A timeline time as a time in the lane.
    func lane(fromTimeline time: CMTime) -> CMTime {
        CMTimeSubtract(time, clip.startOffset)
    }

    func timeline(fromLane time: CMTime) -> CMTime {
        CMTimeAdd(clip.startOffset, time)
    }

    /// The markers on the clip and, along it, on its timeline and the
    /// timeline's sections.
    var markers: [PlacedMarker] {
        timeline.placedMarkers(ofClips: [clip.id]).filter { $0.time >= clip.startOffset && $0.time < clip.endOffset }
    }

    /// Where a keyframe dragged to `time` of the timeline goes: onto a
    /// marker within 8 points, as edges snap on the timeline and while
    /// they do, else onto the nearest frame.
    func snappedToMarker(_ time: CMTime) -> CMTime {
        let near = Preferences.isSnapping ? markers.map(\.time).min { abs(CMTimeSubtract($0, time).seconds) < abs(CMTimeSubtract($1, time).seconds) } : nil
        let isClose = near.map { abs(CMTimeSubtract($0, time).seconds) * Double(pixelsPerSecond) <= 8 } ?? false
        return timeline.snappedToFrame(isClose ? near ?? time : time)
    }

    /// The x of a timeline time in a lane, nil when it is outside the clip.
    func x(ofTimeline time: CMTime) -> CGFloat? {
        let seconds = lane(fromTimeline: time).seconds
        guard seconds >= 0, seconds <= duration else { return nil }
        return CGFloat(seconds) * pixelsPerSecond
    }

    /// The timeline time at a lane's x, on the timeline's frames and within
    /// the clip.
    func timelineTime(atX x: CGFloat) -> CMTime {
        let seconds = Double(x / pixelsPerSecond).clamped(between: 0, and: duration)
        let raw = timeline(fromLane: CMTime(seconds: seconds, preferredTimescale: 48_000))
        return CMTimeMinimum(CMTimeMaximum(timeline.snappedToFrame(raw), clip.startOffset), clip.endOffset)
    }

    /// The clip's source time shown at `time` in the timeline, held inside
    /// the clip so edits made with the playhead elsewhere land on its edge.
    func clampedSource(atTimeline time: CMTime) -> CMTime {
        let shown = clip.shownSourceTime(
            atTimelineTime: CMTimeMinimum(CMTimeMaximum(time, clip.startOffset), clip.endOffset), frame: timeline.frameDuration
        )
        return CMTimeMinimum(CMTimeMaximum(shown, clip.trimStart), clip.trimEnd)
    }
}

/// A control's keyframes in a lane of the effects panel: the same diamonds
/// and interactions as the timeline's lanes, picked with the other lanes'
/// keyframes (`LaneKeyframePicks`, from the environment). Times going in
/// and out of the edits are source times.
struct ParameterLane: View {
    /// The parameter the lane shows, which names it among the lanes.
    let id: ParameterKey
    /// The keyframes, with source times.
    let marks: [KeyframeMark]
    let geometry: ClipLaneGeometry
    /// The playhead, on a frame, in the timeline's time.
    let playhead: CMTime
    let height: CGFloat
    let onSeek: (CMTime) -> Void
    let edits: LaneKeyframeEdits

    @Environment(LaneKeyframePicks.self) private var picks: LaneKeyframePicks?

    var body: some View {
        let clip = geometry.timed
        let inside = marks.filter { mark in
            guard mark.time >= clip.trimStart, mark.time <= clip.trimEnd else { return false }
            // An iteration can begin before the clip does, or end after it.
            return geometry.iteration == nil || (0...geometry.duration).contains(geometry.lane(fromSource: mark.time).seconds)
        }
        let before = marks.filter { $0.time < clip.trimStart }.count
        let after = marks.filter { $0.time > clip.trimEnd }.count
        // Each diamond's source time, by its time in the lane, so a pick
        // names the keyframe exactly.
        let sources = Dictionary(inside.map { (geometry.lane(fromSource: $0.time), $0.time) }, uniquingKeysWith: { first, _ in first })
        let source = { (lane: CMTime) in sources[lane] ?? geometry.source(fromLane: lane) }
        let _ = picks?.register(id, times: marks.map(\.time), geometry: geometry, edits: edits)
        KeyframeLane(
            marks: inside.map {
                KeyframeMark(
                    time: geometry.lane(fromSource: $0.time), easedIn: $0.easedIn, easedOut: $0.easedOut,
                    isGenerated: $0.isGenerated, holds: $0.holds
                )
            },
            currentTime: geometry.lane(fromTimeline: playhead),
            pixelsPerSecond: geometry.pixelsPerSecond,
            width: geometry.laneWidth,
            height: height,
            snap: { lane in
                geometry.lane(fromTimeline: geometry.snappedToMarker(geometry.timeline(fromLane: lane)))
            },
            onSeek: { lane in onSeek(geometry.timeline(fromLane: lane)) },
            onMove: { from, to, copy in edits.move(source(from.time), geometry.source(fromLane: to), copy) },
            // On one of several picked, the menu acts on them all.
            onDelete: { mark in
                let lane = mark.time
                if let picks, picks.picked.count > 1, picks.contains(id, source(lane)) { picks.deletePicked() } else { edits.delete([source(lane)]) }
            },
            onEase: { mark, preset in
                let lane = mark.time
                if let picks, picks.picked.count > 1, picks.contains(id, source(lane)) { picks.easePicked(preset) } else { edits.ease([source(lane)], preset) }
            },
            timelineTime: { geometry.timeline(fromLane: $0) },
            picking: picks.map { picks in picking(picks, source: source) }
        )
        .overlay(alignment: .leading) { hiddenCount(before, systemImage: "chevron.left") }
        .overlay(alignment: .trailing) { hiddenCount(after, systemImage: "chevron.right") }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { picks?.place(id, at: $0) }
        .onDisappear { picks?.forget(id) }
    }

    private func picking(_ picks: LaneKeyframePicks, source: @escaping (CMTime) -> CMTime) -> KeyframePicking {
        let key = { (lane: CMTime) in LaneKeyframePicks.Key(lane: id, time: source(lane)) }
        return KeyframePicking(
            isPicked: { picks.contains(id, source($0)) },
            click: { picks.click(key($0), $1) },
            pressForDrag: { picks.pressForDrag(key($0), $1) },
            drag: { picks.drag(by: $0) },
            endDrag: { picks.endDrag(commit: $0) },
            shift: { picks.dragShift },
            nudge: { lane, frames in
                if !picks.contains(id, source(lane)) { picks.click(key(lane), .only) }
                picks.nudge(frames: frames)
            }
        )
    }

    /// Keyframes outside the trimmed range are kept but don't play; this
    /// marks that some are there.
    @ViewBuilder
    private func hiddenCount(_ count: Int, systemImage: String) -> some View {
        if count > 0 {
            HStack(spacing: 1) {
                Image(systemName: systemImage)
                Text("\(count)")
            }
            .font(Design.Typeface.glyphTiny)
            .foregroundStyle(Design.textTertiary)
            .padding(.horizontal, 3)
            .allowsHitTesting(false)
            .help("\(count) keyframe\(count == 1 ? "" : "s") outside the trimmed clip, kept but not played")
        }
    }
}

/// The ruler over the effects panel's lanes, with the clip's own frames
/// between brackets. Pressing or dragging on it moves the timeline's
/// playhead, as far as the frame after the clip.
struct PanelRuler: View {
    let geometry: ClipLaneGeometry
    let onSeek: (CMTime) -> Void

    static let height: CGFloat = 18

    /// Steps the ticks are spaced by, in seconds.
    private static let steps: [Double] = [0.04, 0.1, 0.25, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600]

    var body: some View {
        Canvas { context, size in
            let pps = Double(geometry.pixelsPerSecond)
            let step = Self.steps.first { $0 * pps >= 56 } ?? Self.steps.last!
            var seconds = 0.0
            while seconds < geometry.duration - 1e-9 {
                let x = CGFloat(seconds * pps)
                context.fill(Path(CGRect(x: x, y: size.height - 5, width: 1, height: 5)), with: .color(Design.textTertiary))
                let label = CMTime(seconds: seconds, preferredTimescale: 600)
                    .compactTimecode(frameRate: geometry.timeline.frameRate)
                context.draw(
                    Text(label).font(Design.Typeface.numericMicro).foregroundStyle(Design.textTertiary),
                    at: CGPoint(x: x + 3, y: size.height / 2 - 1), anchor: .leading
                )
                seconds += step
            }
            for marker in geometry.markers {
                guard let x = geometry.x(ofTimeline: marker.time) else { continue }
                MarkerPennant.draw(in: &context, atX: x, minY: 0, height: size.height)
            }
            ClipSpanMarks.drawNextFrame(in: &context, x: geometry.width, width: geometry.nextFrameWidth, minY: 0, height: size.height)
            ClipSpanMarks.drawBrackets(in: &context, from: 0, to: geometry.width, height: size.height)
        }
        .frame(width: geometry.laneWidth, height: Self.height)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in onSeek(geometry.timelineTime(atX: value.location.x)) }
        )
        .help("Drag to move the playhead. The brackets hold the clip; the shaded frame after it is the next clip's first.")
    }
}

/// The playhead's line down the effects panel's lanes: at `parked`, or
/// while the player plays, where it is, so that following it redraws only
/// this line (as the timeline's `LivePlayheadRail` does). It draws in the
/// lanes' own coordinates, inside a `LaneWindow`.
struct LanePlayheadLine: View {
    let playback: PlaybackModel?
    let parked: CMTime
    let geometry: ClipLaneGeometry

    var body: some View {
        let time = playback.map { $0.isPlaying ? $0.currentTime : parked } ?? parked
        if let x = geometry.x(ofTimeline: time) {
            Rectangle()
                .fill(Design.playhead)
                .frame(width: 1)
                .offset(x: x)
        }
    }
}
