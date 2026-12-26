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
                    isGenerated: $0.isGenerated, holds: $0.holds, isAlone: $0.isAlone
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
            onEase: { mark, choice in
                let lane = mark.time
                if let picks, picks.picked.count > 1, picks.contains(id, source(lane)) { picks.easePicked(choice) } else { edits.ease([source(lane)], choice) }
            },
            timelineTime: { geometry.timeline(fromLane: $0) },
            picking: picks.map { picks in picking(picks, source: source) },
            clipboard: picks.map { picks in
                // On one of several picked, Copy takes them all.
                let several = { (mark: KeyframeMark) in picks.picked.count > 1 && picks.contains(id, source(mark.time)) }
                return KeyframeLaneClipboard(
                    count: { several($0) ? picks.picked.count : 1 },
                    copy: { picks.copy?(several($0) ? picks.pickedByLane : [id: [source($0.time)]]) },
                    paste: { _ in picks.paste?(id) }
                )
            }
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

/// The ruler over the effects panel's lanes, in the timeline's time, with
/// the clip's own frames between brackets. Pressing or dragging on it moves the timeline's
/// playhead, as far as the frame after the clip.
struct PanelRuler: View {
    let geometry: ClipLaneGeometry
    let onSeek: (CMTime) -> Void

    static let height: CGFloat = 18

    /// A tick: where it is in the lanes, and the timeline's time there for
    /// one that is labelled.
    struct Tick: Equatable {
        var x: CGFloat
        var label: CMTime?
    }

    /// Ticks on the timeline's frames, counted from the timeline's start
    /// as the playhead is, not the clip's: a clip that starts between two
    /// labelled frames has its first label at the next. The labelled ones
    /// are at least 80 points apart, with up to four between.
    static func ticks(in geometry: ClipLaneGeometry) -> [Tick] {
        let frame = geometry.timeline.frameDuration
        let frameWidth = Double(geometry.pixelsPerSecond) * frame.seconds
        guard frame > .zero, frameWidth > 0 else { return [] }
        let second = max(1, Int(geometry.timeline.frameRate.rounded()))
        let steps = [1, 2, 5, 10].filter { $0 < second } + [1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 1800, 3600].map { $0 * second }
        let step = steps.first { Double($0) * frameWidth >= 80 } ?? steps[steps.count - 1]
        let minor = step / ([5, 4, 3, 2].first { step % $0 == 0 } ?? 1)
        let first = (geometry.clip.startOffset.seconds / frame.seconds - 1e-6) / Double(minor)
        var ticks: [Tick] = []
        var number = Int(first.rounded(.up)) * minor
        while true {
            let time = CMTimeMultiply(frame, multiplier: Int32(clamping: number))
            guard time < geometry.clip.endOffset else { return ticks }
            ticks.append(Tick(
                x: CGFloat(max(0, geometry.lane(fromTimeline: time).seconds)) * geometry.pixelsPerSecond,
                label: number % step == 0 ? time : nil
            ))
            number += minor
        }
    }

    var body: some View {
        Canvas { context, size in
            for tick in Self.ticks(in: geometry) {
                let height: CGFloat = tick.label == nil ? 3 : 6
                context.fill(Path(CGRect(x: tick.x, y: size.height - height, width: 1, height: height)), with: .color(Design.textTertiary))
                guard let label = tick.label else { continue }
                context.draw(
                    Text(label.timecode(frameRate: geometry.timeline.frameRate)).font(Design.Typeface.numericMicro).foregroundStyle(Design.textTertiary),
                    at: CGPoint(x: tick.x + 3, y: size.height / 2 - 1), anchor: .leading
                )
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

/// The playhead's head on the ruler over the lanes, and its line down
/// through it to `LanePlayheadLine`'s. Laid out beside the ruler's window
/// rather than in it, so at the clip's first frame it is whole.
struct LanePlayheadHead: View {
    let playback: PlaybackModel?
    let parked: CMTime
    let geometry: ClipLaneGeometry

    @Environment(LaneViewport.self) private var viewport

    private static let size = CGSize(width: 11, height: 9)

    var body: some View {
        let time = playback.map { $0.isPlaying ? $0.currentTime : parked } ?? parked
        let x = geometry.x(ofTimeline: time).map { $0 - viewport.scrollX }
        ZStack(alignment: .bottomLeading) {
            Color.clear
            if let x, x >= -0.5, x <= viewport.viewWidth {
                Rectangle()
                    .frame(width: 1)
                    .offset(x: x)
                Path { path in
                    path.move(to: .zero)
                    path.addLine(to: CGPoint(x: Self.size.width, y: 0))
                    path.addLine(to: CGPoint(x: Self.size.width / 2, y: Self.size.height))
                    path.closeSubpath()
                }
                .frame(width: Self.size.width, height: Self.size.height)
                .offset(x: x + 0.5 - Self.size.width / 2)
            }
        }
        .foregroundStyle(Design.playhead)
        .frame(width: viewport.viewWidth, alignment: .leading)
        .rubberBandStretch(viewport.zoomBand)
        .rubberBandScroll(viewport.scrollBand, length: viewport.viewWidth)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
