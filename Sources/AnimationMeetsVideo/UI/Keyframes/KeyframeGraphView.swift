import AppKit
import CoreMedia
import Observation
import SwiftUI

/// One parameter's keyframes as a value graph, for its HUD panel: a line
/// per component over the parameter's time (a clip's source time, or the
/// timeline's), each keyframe a point on it. Drag a point to move the
/// keyframe in time (on frames) and value; Shift keeps it to one
/// direction. Click a point to select it and show the bezier handles of
/// its eased sides; Command-click adds a point or takes it out, Shift-click
/// picks the points from the last clicked, and dragging in empty space
/// draws a lasso (with Shift or Command, adding to what is picked). A
/// drag, the arrow keys, Delete and the presets act on every point picked.
/// Dragging a handle shapes that side's ease and swings
/// the other side's handle to stay in line with it, at its own length;
/// with Option it moves alone. A handle dragged onto its keyframe goes,
/// leaving that side linear. Option-click a point to switch it between
/// linear and bezier (Easy Ease); Option-drag one pulls a handle out of a
/// linear side, the side the drag heads to. Escape cancels a drag. Click
/// elsewhere to move the playhead there and select nothing; double-click
/// to add a keyframe, or select the one there. The arrow keys move the
/// selected keyframes a frame or a point at a time (ten with Shift), and
/// Delete deletes them. The buttons act on the selected keyframes, or the
/// one at the playhead; the right-click menu on the keyframe under the
/// pointer (with the others picked when it is one of them), or else the
/// same.
///
/// The sliders under the graph zoom values and time, each step by the same
/// ratio wherever the zoom is, time no further out than the clip and its
/// keyframes, some of which may be outside it (`KeyframeReach`); pinching
/// zooms time about the pointer (values with Option), and scrolling moves
/// the view, one way per swipe. The legend's chips show or hide each
/// component, and Separate Scales draws each on its own scale. Linked with
/// other graphs in one panel (`link`), time is theirs together: zooming or
/// scrolling it in one moves them all. The panel then has one time slider
/// and one row of presets for them all (`KeyframeGraphStack`), and each
/// graph's own row names it, with its value slider and Unlink.
struct KeyframeGraphView: View {
    let hud: KeyframeGraphHUDs
    let key: ParameterKey
    let input: GraphInput
    /// The panel's graphs, which hold this one's selection; with others,
    /// this one shares its time with them.
    var link: KeyframeGraphLink?
    /// The designer supplies its own glyph and skimming control, and has
    /// its backdrop behind the plot.
    var isInDesigner = false

    /// The keyframes as a drag in progress leaves them, drawn instead of
    /// the project's and saved when the drag ends.
    @State private var draft: AnimatedValue<ComponentValue>?
    /// A finished drag's keyframes, drawn until the project has them, so
    /// the old ones don't show for a frame on release.
    @State private var committed: AnimatedValue<ComponentValue>?
    /// Lets go of `committed` if its edit never lands; the last one only.
    @State private var commitFallback: Task<Void, Never>?
    @State private var drag: Drag?
    /// Escape cancelled the drag in progress: the rest of it does nothing.
    @State private var dragCancelled = false
    @State private var ownSelected = SelectionSet<CMTime>()
    /// The lasso being dragged across the plot.
    @State private var lassoRect: CGRect?
    /// Scroll the graph across, and up and down, with a drag held at an
    /// edge of it.
    @State private var acrossEdges = EdgeStepper()
    @State private var valueEdges = EdgeStepper()
    @State private var viewport = KeyframeGraphViewport()
    /// The pinch's magnification when it last changed the zoom.
    @State private var lastMagnification: CGFloat?
    /// What the pinch zooms, chosen as it starts: values with Option, else
    /// time.
    @State private var pinchAxis: Axis?
    /// The way a trackpad swipe scrolls, chosen by its first movement, so a
    /// diagonal swipe through time doesn't drift the values.
    @State private var scrollAxis: Axis?
    @State private var lastScrollPhase: ScrollInputPhase?
    @State private var pointer = GraphPointer()
    @FocusState private var isFocused: Bool
    /// The zooms' edges: past them the plot stretches and springs back.
    @State private var timeBand = RubberBandZoom()
    @State private var valueBand = RubberBandZoom()
    /// Time's scroll edge: past the clip's ends the plot slides on and
    /// springs back. Values scroll without end, so they have none.
    @State private var timeScrollBand = RubberBandScroll()
    /// The keyframes and what is worked out from them, kept while
    /// scrolling and zooming redraw the graph.
    @State private var cache = KeyframeGraphCache()
    /// The same for the result drawn behind a base.
    @State private var resultCache = KeyframeGraphCache()
    /// Whether the loop bar shows, here as in the timeline.
    @AppStorage(Preferences.timelineAreaLayout) private var areaLayout = TimelineAreaLayout()
    /// How a retimed clip's time is laid out across (`GraphTimeBasis`).
    @AppStorage(Preferences.keyframeGraphTimeBasis) private var timeBasis = GraphTimeBasis.timeline

    private enum Target: Equatable {
        case keyframe(CMTime, component: Int)
        case handle(segment: Int, outgoing: Bool)
        /// Option on a keyframe: a click switches it between linear and
        /// bezier; a drag pulls a handle out of the side it heads to.
        case pull(CMTime)
        /// Empty space: a click moves the playhead there, a drag draws a
        /// lasso.
        case scrub

        /// The keyframe it is, if it is one.
        var keyframeTime: CMTime? {
            switch self {
            case .keyframe(let time, _), .pull(let time): time
            case .handle, .scrub: nil
            }
        }
    }

    /// Closer than this on screen, a dragged handle goes and its side turns
    /// linear.
    private static let collapseDistance: CGFloat = 6
    /// How near a point a click must be to take it.
    private static let reach: CGFloat = 8

    private struct Drag {
        var target: Target
        var layout: KeyframeGraphLayout
        var original: AnimatedValue<ComponentValue>
        var segments: [KeyframeGraphLayout.Segment]
        /// Where the dragged keyframes are now, by where they were;
        /// selected there when the drag ends.
        var moved: [CMTime: CMTime]?
        /// The way Shift keeps the drag to, chosen once it has gone far
        /// enough to tell.
        var lockedAxis: Axis?
        /// The selection before the drag, which Escape puts back.
        var selectedBefore: SelectionSet<CMTime>
        /// What the press meant with the keys held as it began.
        var click: SelectClick
        /// Where it began, scrolled along with the graph.
        var start: CGPoint
        /// How far across it has scrolled since, in the keys' seconds.
        var scrolledSeconds = 0.0
    }

    private static let palette: [Color] = [Design.statusDanger, Design.statusDone, Design.accent, Design.keyframe]

    /// Everything the graph needs about the parameter right now.
    private struct Context {
        var value: AnimatedValue<ComponentValue>
        var offset: [Double]
        var timeline: Timeline
        var axis: ParameterTimeAxis
        var segments: [KeyframeGraphLayout.Segment]
        /// The parameter's span with room past its ends, out to keyframes
        /// outside it, and the time shown at first, which fits those inside.
        var padded: ClosedRange<Double>
        var fit: ClosedRange<Double>
        /// The link's shared time in the parameter's, while linked.
        var sharedTimes: ClosedRange<Double>?
        /// The values' fit for a set of components, kept between redraws.
        var fitValues: (_ components: [Int]) -> ClosedRange<Double>
        /// A retimed clip's time laid out as the timeline plays it, in
        /// timeline time.
        var warp: GraphTimeWarp?
        /// What the method makes of a base, drawn faint behind it.
        var result: AnimatedValue<ComponentValue>?
    }

    /// The link when the graph shares its time with others in it.
    private var shared: KeyframeGraphLink? {
        link?.isLinked == true ? link : nil
    }

    /// The selected keyframes, kept in the link for the panel's presets.
    /// Picking others lets go of the loop region.
    private var picked: SelectionSet<CMTime> {
        get { link.map { $0.selected[key] ?? SelectionSet() } ?? ownSelected }
        nonmutating set {
            let changed = newValue != picked
            if let link { link.selected[key] = newValue } else { ownSelected = newValue }
            if changed, hud.isLoopSelected { hud.isLoopSelected = false }
        }
    }

    /// Where keyframes may be set.
    private var reach: KeyframeReach { !isInDesigner ? .timeline : hud.goesPastClip ? .anywhere : .clip }

    /// Whether the loop bar is under the time row: on the graph with the
    /// row, with a player to loop, while the loop row shows.
    private var showsLoopBar: Bool { showsTimeRow && hud.playback != nil && areaLayout.showsLoop }

    /// Whether the clip is in a row of its own over the graph, as in the
    /// other designers.
    private func showsClip(_ c: Context) -> Bool { isInDesigner && showsTimeRow && c.axis.clip != nil }

    /// The keyframe selected on its own, whose handles show.
    private var selected: CMTime? { picked.single }

    /// Whether the time row is over this graph: the top one of a panel,
    /// since linked graphs share their time.
    private var showsTimeRow: Bool { shared?.keys.first.map { $0 == key } ?? true }

    var body: some View {
        let source = cache.source(of: key, in: hud.project)
        if let timeline = hud.project.timeline(id: key.timelineID), let stored = source.stored, let axis = source.axis {
            let c = context(draft ?? committed ?? stored, timeline: timeline, axis: axis)
            VStack(spacing: 0) {
                toolbar(c)
                if shared == nil {
                    HStack(spacing: Design.Space.step) {
                        KeyframeEasePresets(hud: hud, key: key, targets: presetTargets(c), axis: c.axis, timeline: c.timeline)
                    }
                    .font(Design.Typeface.label)
                    .controlSize(.small)
                    .padding(.horizontal, Design.Space.rail)
                    .padding(.vertical, Design.Space.close)
                    .rail(.raised)
                }
                GeometryReader { geometry in
                    // The time row over the first graph of a panel, to
                    // drag the playhead along whether or not it skims,
                    // and the loop bar under it.
                    let row = (showsTimeRow ? GraphTimeRow.height : 0) + (showsLoopBar ? LoopBar.height : 0) + (showsClip(c) ? GraphClipRow.height : 0)
                    let size = CGSize(width: geometry.size.width, height: max(1, geometry.size.height - row))
                    let layout = drag?.layout ?? layout(c, size: size)
                    VStack(spacing: 0) {
                        if showsTimeRow {
                            GraphTimeRow(hud: hud, axis: c.axis, timeline: c.timeline, layout: layout)
                        }
                        if showsLoopBar, let playback = hud.playback {
                            GraphLoopBar(
                                hud: hud, playback: playback, axis: c.axis, timeline: c.timeline, layout: layout,
                                keyframes: c.value.keyframes.map(\.time), pastClip: isInDesigner && hud.goesPastClip,
                                onSelect: { picked.clear() }
                            )
                        }
                        if showsClip(c) {
                            GraphClipRow(project: hud.project, axis: c.axis, timeline: c.timeline, layout: layout)
                        }
                        graph(c, layout: layout)
                            .rubberBand(timeBandBinding, axis: .horizontal)
                            .rubberBand($valueBand, axis: .vertical)
                            .rubberBandScroll(shared?.timeScrollBand ?? timeScrollBand, length: layout.plot.width)
                            .rubberBandSettling(timeScrollBandBinding)
                            .clipped()
                            .frame(height: size.height)
                    }
                    .overlay(alignment: .topLeading) {
                        GraphBeats(hud: hud, axis: c.axis, timeline: c.timeline, layout: layout, rulerHeight: showsTimeRow ? GraphTimeRow.height : 0, top: row)
                    }
                    .overlay(alignment: .topLeading) {
                        GraphPlayhead(hud: hud, axis: c.axis, layout: layout, hasHead: showsTimeRow, top: row)
                    }
                    .onChange(of: input.scroll) { _, scroll in
                        guard let scroll else { return }
                        // Linked graphs share the panel's input: the one
                        // under the pointer takes the scroll.
                        if shared != nil, let at = scroll.location, !geometry.frame(in: .global).contains(at) { return }
                        scrolled(scroll, c, layout: layout)
                    }
                }
                // Behind the plot rather than in it, so it stays still
                // while the graph scrolls and zooms over it.
                .background { if isInDesigner { DesignerBackdrop(art: .keyframeDesigner) } }
                if shared == nil {
                    Groove()
                    zoomBar(c)
                }
            }
            // The plot is looked into, as the track area is; the bars
            // around it are rails.
            .background(Design.Surface.sunken.color)
            .onChange(of: stored) { _, stored in
                committed = nil
                // An undo, or an edit elsewhere, can take selected
                // keyframes away.
                if drag == nil { picked.keep(only: Set(stored.keyframes.map(\.time))) }
            }
            .onChange(of: link?.fits) { _, _ in fitValues() }
        } else {
            Text("This layer is no longer on the timeline.")
                .font(Design.Typeface.label)
                .foregroundStyle(Design.textTertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func context(_ value: AnimatedValue<ComponentValue>, timeline: Timeline, axis: ParameterTimeAxis) -> Context {
        let padded = axis.shownSpan(holding: value.keyframes, reach: reach, in: timeline)
        let offset = key.parameter.displayOffset(frameSize: timeline.frameSize)
        let cache = cache, resultCache = resultCache
        let result = key.isBase
            ? resultCache.source(of: ParameterKey(timelineID: key.timelineID, parameter: key.parameter), in: hud.project).stored : nil
        // A base's time fits what its result's does, so that going from one
        // to the other moves nothing.
        func fitTimes(_ cache: KeyframeGraphCache, _ value: AnimatedValue<ComponentValue>) -> ClosedRange<Double> {
            cache.fitTimes(value, span: axis.shownSpan, frame: timeline.frameDuration.seconds)
        }
        var fit = fitTimes(cache, value)
        if let result {
            let other = fitTimes(resultCache, result)
            fit = min(fit.lowerBound, other.lowerBound)...max(fit.upperBound, other.upperBound)
        }
        return Context(
            value: value, offset: offset, timeline: timeline, axis: axis,
            segments: cache.segments(of: value), padded: padded,
            fit: fit,
            sharedTimes: shared?.keyTimes(for: axis, in: hud.project),
            fitValues: { components in
                let fit = cache.fitValues(value, offset: offset, components: components)
                guard let result else { return fit }
                // Both in view, and on nearly the scale the result has alone.
                let other = resultCache.fitValues(result, offset: offset, components: components)
                return min(fit.lowerBound, other.lowerBound)...max(fit.upperBound, other.upperBound)
            },
            warp: axis.warp(timeBasis), result: result
        )
    }

    private func layout(_ c: Context, size: CGSize) -> KeyframeGraphLayout {
        KeyframeGraphLayout(
            c.value, offset: c.offset, size: size, viewport: viewport, span: c.axis.span, frame: c.timeline.frameDuration.seconds,
            times: c.sharedTimes ?? viewport.shownTimes(fit: c.fit, span: c.padded), fitValues: c.fitValues, warp: c.warp
        )
    }

    /// Time's zoom edge: the link's while linked, so all its graphs stretch
    /// together.
    private var timeBandBinding: Binding<RubberBandZoom> {
        guard let shared else { return $timeBand }
        return Binding(get: { shared.timeBand }, set: { shared.timeBand = $0 })
    }

    private var timeScrollBandBinding: Binding<RubberBandScroll> {
        guard let shared else { return $timeScrollBand }
        return Binding(get: { shared.timeScrollBand }, set: { shared.timeScrollBand = $0 })
    }

    private func endTimePinch() {
        if let shared { shared.timeBand.endPinch() } else { timeBand.endPinch() }
    }

    /// The curves under the marks, each drawn by a view of its own that
    /// redraws only when what it shows changes: a new selection redraws
    /// the marks alone, and the playhead (its own line) neither.
    private func graph(_ c: Context, layout: KeyframeGraphLayout) -> some View {
        let shown = visible(c.value.value.values.count)
        // Dragged keyframes are marked, with a lone one's handles, where
        // they are now.
        let markedSet = drag?.moved.map { Set($0.values) } ?? picked.items
        let marked = markedSet.count == 1 ? markedSet.first : nil
        let timecodes = [layout.times.lowerBound, layout.times.upperBound].map { seconds in
            let time = c.axis.timelineTime(atKey: CMTime(seconds: seconds, preferredTimescale: ParameterTimeAxis.timescale))
            return (c.axis.clip == nil ? CMTimeMaximum(time, .zero) : time).signedTimecode(frameRate: c.timeline.frameRate)
        }
        return Curves(
            value: c.value, offset: c.offset, layout: layout, shown: shown, separateScales: viewport.separateScales,
            parameter: key.parameter, span: c.axis.span, isOfClip: c.axis.clip != nil,
            ownSpan: c.axis.ownSpan, underTransitions: layout.underTransitions(c.axis),
            nextFrame: c.axis.nextFrame.map { layout.nextFrame($0, isReversed: c.axis.clip?.isReversed == true) }.map { [$0.x, $0.width] },
            timecodes: timecodes
        )
        .equatable()
        .background {
            if let result = c.result {
                Curves(
                    value: result, offset: c.offset, layout: layout, shown: shown, separateScales: viewport.separateScales,
                    parameter: key.parameter, span: c.axis.span, isOfClip: false, ownSpan: c.axis.span, underTransitions: [], nextFrame: nil, timecodes: [], isBehind: true
                )
                .equatable()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .overlay {
            Marks(
                value: c.value, offset: c.offset, layout: layout, shown: shown, selected: markedSet,
                handles: handles(c, layout: layout, selected: marked, shown: shown)
            )
            .equatable()
        }
        .overlay { HoverRing(pointer: pointer) { drag == nil ? hit(at: $0, c, layout: layout).point : nil } }
        .overlay(alignment: .topLeading) { lassoOverlay }
        .overlay { GraphMarkerLines(markers: c.axis.markers(in: c.timeline), axis: c.axis, layout: layout) }
        .contentShape(Rectangle())
        .gesture(dragGesture(c, layout: layout))
        .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { tap in
            // Only ever adds, so a stray double-click can't delete.
            guard let time = newKeyframeTime(atX: tap.location.x, c, layout: layout) else { return }
            if c.value.keyframe(at: time) == nil { addKeyframe(at: time) }
            picked.set([time], anchor: time)
        })
        .simultaneousGesture(MagnifyGesture()
            .onChanged { pinch in
                let axis = pinchAxis ?? (NSEvent.modifierFlags.contains(.option) ? .vertical : .horizontal)
                pinchAxis = axis
                let factor = pinch.magnification / (lastMagnification ?? 1)
                lastMagnification = pinch.magnification
                if axis == .vertical {
                    let fraction = Double((layout.plot.maxY - pinch.startLocation.y) / layout.plot.height)
                    zoomValues(by: factor, around: fraction.clamped(between: 0, and: 1), pinching: true)
                } else {
                    zoomTimes(by: factor, around: layout.seconds(atX: pinch.startLocation.x), c, layout: layout, pinching: true)
                }
            }
            .onEnded { _ in
                lastMagnification = nil
                pinchAxis = nil
                endTimePinch()
                valueBand.endPinch()
            })
        .onContinuousHover { phase in
            switch phase {
            case .active(let location):
                pointer.location = location
                // The viewer shows the frame under the pointer, over the plot.
                hud.skim(to: layout.plot.contains(location) && drag == nil ? skimTime(atX: location.x, c, layout: layout) : nil)
                let target = hit(at: location, c, layout: layout).target
                if pointer.keyframe != target.keyframeTime { pointer.keyframe = target.keyframeTime }
                if target != .scrub {
                    NSCursor.pointingHand.set()
                } else {
                    (layout.plot.contains(location) ? NSCursor.crosshair : NSCursor.arrow).set()
                }
            case .ended:
                leaveHover()
            }
        }
        // Closed by a key, the graph goes from under the pointer.
        .onDisappear { if pointer.location != nil { leaveHover() } }
        // The panel hides with the app, which may not end the hover.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in leaveHover() }
        .contextMenu {
            GraphMenu(
                pointer: pointer, targets: { menuTargets(under: $0, c) },
                onEase: { choice, times in
                    if times.count == 1, let time = times.first, !picked.contains(time) { picked.set([time], anchor: time) }
                    edit { $0.applyEase(choice, at: times) }
                },
                hasStretch: c.value.keyframes.count > 1,
                onDelete: deleteKeyframes(at:),
                onAdd: { addKeyframeAtPlayhead(c) },
                onCopy: { copyKeyframes(at: $0) },
                onPaste: pasteKeyframes
            )
        }
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .background(KeyPressMonitor(handler: { editKey($0, c) }, takesClaimedKeys: true))
        .onDeleteCommand { deleteKeyframes(at: presetTargets(c)) }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            let times = picked.items.filter { c.value.keyframe(at: $0) != nil }
            guard drag == nil, !times.isEmpty else { return .ignored }
            let steps = press.modifiers.contains(.shift) ? 10 : 1
            switch press.key {
            case .leftArrow: nudge(times, frames: -steps, points: 0, c, layout: layout)
            case .rightArrow: nudge(times, frames: steps, points: 0, c, layout: layout)
            case .upArrow: nudge(times, frames: 0, points: CGFloat(steps), c, layout: layout)
            default: nudge(times, frames: 0, points: -CGFloat(steps), c, layout: layout)
            }
            return .handled
        }
        .onKeyPress(.escape) {
            guard let current = drag else {
                guard !picked.isEmpty else { return .ignored }
                picked.clear()
                return .handled
            }
            draft = nil
            drag = nil
            lassoRect = nil
            endEdges()
            dragCancelled = true
            picked = current.selectedBefore
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(key.parameter.name) graph")
        .accessibilityValue("\(c.value.keyframes.count) keyframes")
        .accessibilityHint(shared == nil
                           ? "The sliders below zoom; Ease and Handles above shape the selected keyframe or the one at the playhead"
                           : "The sliders zoom; Ease and Handles at the top shape the selected keyframe or the one at the playhead")
        .accessibilityChildren {
            ForEach(Array(c.value.keyframes.enumerated()), id: \.offset) { _, keyframe in
                keyframeElement(keyframe, c, layout: layout, shown: shown)
            }
        }
        .accessibilityAction(named: "Add keyframe at playhead") { addKeyframeAtPlayhead(c) }
        .accessibilityAction(named: "Copy keyframes") { copyKeyframes(at: copyTargets(c)) }
        .accessibilityAction(named: "Paste keyframes at playhead", pasteKeyframes)
    }

    /// A keyframe for VoiceOver: its time and values; pressing it selects
    /// it, and its actions are the menu's and the arrow keys'.
    private func keyframeElement(_ keyframe: Keyframe<ComponentValue>, _ c: Context, layout: KeyframeGraphLayout, shown: [Int]) -> some View {
        let names = key.parameter.componentNames
        let values = keyframe.value.values.indices.map { index in
            let label = key.parameter.label(keyframe.value.values[index] + c.offset[index], component: index)
            return names.count > 1 ? "\(names[index]) \(label)" : label
        }
        let timecode = c.axis.timelineTime(atKey: keyframe.time).signedTimecode(frameRate: c.timeline.frameRate)
        let component = shown.first ?? 0
        let point = CGPoint(
            x: layout.x(keyframe.time.seconds),
            y: layout.y(keyframe.value.values[component] + c.offset[component], component: component)
        )
        return Rectangle()
            .frame(width: 10, height: 10)
            .position(point)
            .accessibilityLabel("Keyframe at \(timecode), \(values.joined(separator: ", "))")
            .accessibilityAddTraits(picked.contains(keyframe.time) ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { picked.click(keyframe.time, .only, in: c.value.keyframes.map(\.time)) }
            .accessibilityAdjustableAction { direction in
                nudge([keyframe.time], frames: direction == .increment ? 1 : -1, points: 0, c, layout: layout)
            }
            .accessibilityActions {
                Button(picked.contains(keyframe.time) ? "Remove from selection" : "Add to selection") {
                    picked.click(keyframe.time, .toggle, in: c.value.keyframes.map(\.time))
                }
                ForEach(KeyframeEase.Preset.allCases) { preset in
                    Button(preset.name) { edit { $0.applyEase(preset, at: keyframe.time) } }
                }
                Button("Move a frame earlier") { nudge([keyframe.time], frames: -1, points: 0, c, layout: layout) }
                Button("Move a frame later") { nudge([keyframe.time], frames: 1, points: 0, c, layout: layout) }
                Button("Raise value") { nudge([keyframe.time], frames: 0, points: 1, c, layout: layout) }
                Button("Lower value") { nudge([keyframe.time], frames: 0, points: -1, c, layout: layout) }
                Button("Copy") { copyKeyframes(at: [keyframe.time]) }
                Button("Delete") { deleteKeyframes(at: [keyframe.time]) }
            }
    }

    // MARK: - Zooming and scrolling

    /// The zoom sliders under an unlinked graph, values then time, with
    /// Fit, as the other timelines have them.
    private func zoomBar(_ c: Context) -> some View {
        HStack(spacing: Design.Space.step) {
            Spacer(minLength: 0)
            valueZoomSlider
            ZoomSlider(fraction: timeZoomFraction(c), label: "Time zoom", help: "Zoom time about the playhead (pinch)")
            fitButtons(c)
        }
        .padding(.horizontal, Design.Space.rail)
        .frame(height: Self.zoomBarHeight)
        .rail(.raised)
    }

    static let zoomBarHeight: CGFloat = 24

    private var valueZoomSlider: some View {
        ZoomSlider(
            fraction: Binding(
                get: { ZoomScale.fraction(of: viewport.valueZoom, in: KeyframeGraphViewport.valueZooms) },
                set: { fraction in
                    let factor = ZoomScale.factor(from: viewport.valueZoom, toFraction: fraction, in: KeyframeGraphViewport.valueZooms)
                    viewport.zoomValues(by: factor, around: 0.5)
                }
            ),
            label: "Value zoom", axis: .vertical, help: "Zoom the values about the middle (Option-pinch)"
        )
    }

    /// Time's zoom for its slider, from the whole clip to a few frames;
    /// moving it zooms about the playhead while it is in view, else the
    /// middle.
    private func timeZoomFraction(_ c: Context) -> Binding<Double> {
        let padded = c.padded, fit = c.fit
        let frame = c.timeline.frameDuration.seconds
        let zooms = KeyframeGraphViewport.timeZooms(span: padded, frame: frame)
        return Binding(
            get: { ZoomScale.fraction(of: viewport.timeZoom(fit: fit, span: padded), in: zooms) },
            set: { fraction in
                let shown = viewport.shownTimes(fit: fit, span: padded)
                let playhead = c.axis.playheadKeyTime(atTimeline: hud.playhead).seconds
                let anchor = shown.contains(playhead) ? playhead : (shown.lowerBound + shown.upperBound) / 2
                let factor = ZoomScale.factor(from: viewport.timeZoom(fit: fit, span: padded), toFraction: fraction, in: zooms)
                viewport.zoomTimes(by: factor, around: anchor, fit: fit, span: padded, frame: frame)
            }
        )
    }

    /// Fits the clip in view, or the keyframes wherever they are, and the
    /// values either way: named in the designer, which has the room.
    @ViewBuilder
    private func fitButtons(_ c: Context) -> some View {
        if c.axis.clip != nil {
            fitButton("Fit Clip", symbol: Design.Symbol.zoomToFit, help: "Show the clip from end to end") { fit(c.axis.shownSpan, c) }
        }
        fitButton("Fit Keyframes", symbol: Design.Symbol.zoomToFitBoth, help: "Show the first keyframe to the last, also outside the clip") {
            fit(KeyframeGraphLayout.fitTimes(c.value, span: c.padded, frame: c.timeline.frameDuration.seconds), c)
        }
        .disabled(c.value.keyframes.isEmpty)
    }

    @ViewBuilder
    private func fitButton(_ name: String, symbol: String, help: String, action: @escaping () -> Void) -> some View {
        if isInDesigner {
            Button(name, action: action)
                .font(Design.Typeface.label)
                .controlSize(.small)
                .help(help)
        } else {
            Button(action: action) { Image(systemName: symbol) }
                .buttonStyle(.icon)
                .help("\(name): \(help.prefix(1).lowercased() + help.dropFirst())")
                .accessibilityLabel(name)
        }
    }

    /// Shows `times`, and the values fitted. Times that are what shows at
    /// first go on following the keyframes, as they do then.
    private func fit(_ times: ClosedRange<Double>, _ c: Context) {
        viewport.times = times == c.fit ? nil : times
        fitValues()
    }

    /// Fits the values to the keyframes, for the panel's Fit when linked.
    private func fitValues() {
        viewport.valueZoom = 1
        viewport.valuePan = 0
    }

    /// Zooms time about `anchor`; past the clip or the closest zoom the
    /// plot stretches instead (`timeBand`).
    private func zoomTimes(by factor: Double, around anchor: Double, _ c: Context, layout: KeyframeGraphLayout, pinching: Bool) {
        let share = layout.plot.width > 0 ? (layout.x(anchor) - layout.plot.minX) / layout.plot.width : 0.5
        if let link = shared {
            let moment = c.axis.timelineTime(atKey: CMTime(seconds: anchor, preferredTimescale: ParameterTimeAxis.timescale)).seconds
            let project = hud.project
            var band = link.timeBand
            band.zoom(by: factor, about: share, pinching: pinching) { factor in
                link.zoomTimes(by: factor, around: moment, in: project)
            }
            link.timeBand = band
            return
        }
        let padded = c.padded, fit = c.fit
        let frame = c.timeline.frameDuration.seconds
        timeBand.zoom(by: factor, about: share, pinching: pinching) { factor in
            let before = viewport.shownTimes(fit: fit, span: padded)
            viewport.zoomTimes(by: factor, around: anchor, fit: fit, span: padded, frame: frame)
            let after = viewport.shownTimes(fit: fit, span: padded)
            let length = after.upperBound - after.lowerBound
            return length > 0 ? (before.upperBound - before.lowerBound) / length : 1
        }
    }

    /// Zooms values about the value `fraction` up the plot; past the
    /// limits the plot stretches instead (`valueBand`).
    private func zoomValues(by factor: Double, around fraction: Double, pinching: Bool) {
        valueBand.zoom(by: factor, about: CGFloat(1 - fraction), pinching: pinching) { factor in
            let before = viewport.valueZoom
            viewport.zoomValues(by: factor, around: fraction)
            return viewport.valueZoom / before
        }
    }

    /// Scrolling across moves time; up and down moves values. A swipe
    /// moves only the way it started.
    private func scrolled(_ scroll: GraphInput.Scroll, _ c: Context, layout: KeyframeGraphLayout) {
        let axis = scrollAxis(of: scroll)
        let dx = axis == .vertical ? 0 : scroll.dx
        let dy = axis == .horizontal ? 0 : scroll.dy
        // Also without movement across, so a lift lets go of the edge.
        // Toward later times is against the scroll's dx.
        if dx != 0 || scroll.phase == .lifted, let link = shared {
            var band = link.timeScrollBand
            band.scroll(by: -dx, phase: scroll.phase) { panTimes(byPoints: $0, c, layout: layout) }
            link.timeScrollBand = band
        } else if dx != 0 || scroll.phase == .lifted {
            timeScrollBand.scroll(by: -dx, phase: scroll.phase) { panTimes(byPoints: $0, c, layout: layout) }
        }
        if dy != 0 {
            viewport.valuePan += Double(dy / layout.plot.height) / viewport.valueZoom
        }
    }

    /// Scrolls time by `points` of the plot, with the graphs linked to this
    /// one, and returns how many it moved, which is fewer at either end.
    private func panTimes(byPoints points: CGFloat, _ c: Context, layout: KeyframeGraphLayout) -> CGFloat {
        if let link = shared { return link.panTimes(byPoints: points, across: layout.plot.width, in: hud.project) }
        let before = viewport.shownTimes(fit: c.fit, span: c.padded).lowerBound
        viewport.panTimes(by: Double(points) * layout.secondsPerPoint, fit: c.fit, span: c.padded)
        return CGFloat((viewport.shownTimes(fit: c.fit, span: c.padded).lowerBound - before) / layout.secondsPerPoint)
    }

    /// The one way a trackpad swipe scrolls: the way it first moves most,
    /// kept through its momentum until the next swipe. A wheel's turns go
    /// both ways (nil).
    private func scrollAxis(of scroll: GraphInput.Scroll) -> Axis? {
        var axis = scrollAxis
        switch scroll.phase {
        case .wheel: axis = nil
        case .touching where lastScrollPhase != .touching: axis = nil
        case .momentum where lastScrollPhase == nil || lastScrollPhase == .wheel: axis = nil
        default: break
        }
        if axis == nil, scroll.phase != .wheel, scroll.dx != 0 || scroll.dy != 0 {
            axis = abs(scroll.dx) > abs(scroll.dy) ? .horizontal : .vertical
        }
        scrollAxis = axis
        lastScrollPhase = scroll.phase
        return axis
    }

    // MARK: - Toolbar

    private func presetTargets(_ c: Context) -> [CMTime] {
        Self.presetTargets(selected: picked, value: c.value, axis: c.axis, timeline: c.timeline, playhead: hud.playhead)
    }

    /// What the right-click menu acts on: the keyframe under the pointer,
    /// with the others picked when it is one of them; else as the presets.
    private func menuTargets(under time: CMTime?, _ c: Context) -> [CMTime] {
        guard let time else { return presetTargets(c) }
        return picked.contains(time) ? presetTargets(c) : [time]
    }

    /// The selected keyframes that still exist, in time order, else the
    /// one at the playhead.
    static func presetTargets(
        selected: SelectionSet<CMTime>, value: AnimatedValue<ComponentValue>, axis: ParameterTimeAxis, timeline: Timeline, playhead: CMTime
    ) -> [CMTime] {
        if !selected.isEmpty {
            let existing = value.keyframes.map(\.time).filter(selected.contains)
            if !existing.isEmpty { return existing }
        }
        let now = axis.playheadKeyTime(atTimeline: timeline.snappedToFrame(playhead)).seconds
        let half = timeline.frameDuration.seconds / 2
        let near = KeyframeGraphLayout.indices(of: value.keyframes, from: now - half, through: now + half)
        return near.lazy.map { value.keyframes[$0] }.first { abs($0.time.seconds - now) < half }.map { [$0.time] } ?? []
    }

    /// The values at the playhead, Separate Scales, and the presets with
    /// Link With; linked, the graph's name and Unlink instead, the panel
    /// having one row of presets for all its graphs.
    private func toolbar(_ c: Context) -> some View {
        let now = c.axis.playheadKeyTime(atTimeline: c.timeline.snappedToFrame(hud.playhead))
        let shown = zip(c.value.value(at: now).values, c.offset).map { $0 + $1 }
        let names = key.parameter.componentNames
        return HStack(spacing: Design.Space.step) {
            if let shared { nameButton(shared) } else if !isInDesigner { ToolGlyph(tone: .graphEditor) }
            ForEach(shown.indices, id: \.self) { index in
                if names.count > 1 {
                    componentChip(index, name: names[index], shown: shown[index])
                } else {
                    Text(key.parameter.label(shown[index], component: index))
                        .font(Design.Typeface.numericSmall)
                        .foregroundStyle(Design.textPrimary)
                }
            }
            // Linked, the panel's top row has it, for every graph.
            if shared == nil && !isInDesigner {
                GraphSkimToggle(hud: hud)
                GraphLoopToggle()
                DesignerBeatsToggle()
            }
            if c.axis.offersTimeBasis {
                timeBasisPicker
            }
            if names.count > 1 {
                Toggle(isOn: $viewport.separateScales) { Image(systemName: Design.Symbol.separateScales) }
                    .toggleStyle(.icon)
                    .help(viewport.separateScales
                          ? "Draw every component on one value scale"
                          : "Draw each component on a scale of its own, so small moves show beside large ones")
                    .accessibilityLabel("Separate scales")
            }
            Spacer(minLength: Design.Space.step)
            Button { copyKeyframes(at: copyTargets(c)) } label: { Image(systemName: Design.Symbol.copyKeyframes) }
                .disabled(c.value.keyframes.isEmpty)
                .help("Copy the selected keyframes, or all of them with none selected (⌘C)")
                .accessibilityLabel("Copy keyframes")
            Button(action: pasteKeyframes) { Image(systemName: Design.Symbol.pasteKeyframes) }
                .help("Paste the copied keyframes at the playhead (⌘V)")
                .accessibilityLabel("Paste keyframes at playhead")
            Button { addKeyframeAtPlayhead(c) } label: {
                Image(systemName: "plus.diamond")
            }
            .help("Add a keyframe at the playhead")
            .accessibilityLabel("Add keyframe at playhead")
            if let shared {
                valueZoomSlider
                Button("Unlink") { hud.unlink(key, from: shared.id) }
                    .help("Take this graph out into a panel of its own")
                    .accessibilityLabel("Unlink \(hud.project.parameterTitle(of: key))")
            } else {
                if let link { KeyframeGraphLinkMenu(hud: hud, link: link) }
            }
        }
        .font(Design.Typeface.label)
        .controlSize(.small)
        .padding(.horizontal, Design.Space.rail)
        .padding(.vertical, Design.Space.close)
        .rail(.raised)
    }

    /// Timeline Time or Clip Time, for a retimed clip: how far apart its
    /// keyframes are drawn, as the timeline plays them or as the clip
    /// stores them.
    private var timeBasisPicker: some View {
        Picker("Time", selection: $timeBasis) {
            ForEach(GraphTimeBasis.allCases, id: \.self) { basis in
                Text(basis.name).tag(basis)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .help(timeBasis == .timeline
              ? "Keyframes are spaced as the timeline plays them; choose Clip Time to space them as the retimed clip stores them"
              : "Keyframes are spaced as the retimed clip stores them; choose Timeline Time to space them as the timeline plays them")
        .accessibilityLabel("Graph time")
        .accessibilityValue(timeBasis.name)
    }

    /// The graph's name in a linked panel; clicking it, or the graph, has
    /// the panel's presets act on it, which its name shows in full tone.
    private func nameButton(_ link: KeyframeGraphLink) -> some View {
        let isActive = link.activeKey == key
        let title = hud.project.parameterTitle(of: key)
        return Button { link.active = key } label: {
            Text(title)
                .font(Design.Typeface.groupTitle)
                .foregroundStyle(isActive ? Design.textPrimary : Design.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .buttonStyle(.plain)
        .help(isActive ? "The presets at the top act on this graph" : "Have the presets at the top act on this graph")
        .accessibilityLabel(title)
        .accessibilityValue(isActive ? "Presets act on this graph" : "")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    /// A component's color, name and value, which shows or hides its curve.
    /// The last one shown can't be hidden.
    private func componentChip(_ index: Int, name: String, shown: Double) -> some View {
        let isShown = !viewport.hidden.contains(index)
        let count = key.parameter.componentNames.count
        return Button {
            if isShown {
                guard viewport.hidden.count < count - 1 else { return }
                viewport.hidden.insert(index)
            } else {
                viewport.hidden.remove(index)
            }
        } label: {
            HStack(spacing: 3) {
                Circle()
                    .strokeBorder(Self.palette[index % Self.palette.count], lineWidth: 1.5)
                    .background(Circle().fill(isShown ? Self.palette[index % Self.palette.count] : .clear))
                    .frame(width: 8, height: 8)
                Text(name).foregroundStyle(Design.textTertiary)
                Text(key.parameter.label(shown, component: index))
                    .font(Design.Typeface.numericSmall)
                    .foregroundStyle(isShown ? Design.textPrimary : Design.textTertiary)
            }
            // The keyframe's time gives way first.
            .fixedSize()
        }
        .buttonStyle(.plain)
        .help(isShown ? "Hide \(name)" : "Show \(name)")
        .accessibilityLabel(name)
        .accessibilityValue("\(key.parameter.label(shown, component: index)), \(isShown ? "shown" : "hidden")")
    }

    // MARK: - Drawing

    fileprivate static func color(_ component: Int, of count: Int) -> Color {
        count == 1 ? Design.keyframe : palette[component % palette.count]
    }

    private func visible(_ count: Int) -> [Int] {
        (0..<count).filter { !viewport.hidden.contains($0) }
    }

    // MARK: - Handles

    fileprivate struct Handle: Equatable {
        var segment: Int
        var outgoing: Bool
        /// The component it is drawn against.
        var component: Int
        /// The keyframe's point, and the handle's.
        var anchor: CGPoint
        var point: CGPoint
    }

    /// Of the `shown` components, the one whose change over a segment is
    /// largest on screen, which its handles are drawn against.
    private func referenceComponent(of segment: KeyframeGraphLayout.Segment, shown: [Int], layout: KeyframeGraphLayout) -> Int {
        let delta = { (c: Int) in abs(layout.y(segment.to.value.values[c], component: c) - layout.y(segment.from.value.values[c], component: c)) }
        return shown.max { delta($0) < delta($1) } ?? 0
    }

    /// Where a side's handle and its keyframe are drawn, against the
    /// segment's reference component; a linear side's at its implied place.
    private func handle(
        segment index: Int, outgoing: Bool, of segments: [KeyframeGraphLayout.Segment], shown: [Int], _ c: Context, layout: KeyframeGraphLayout
    ) -> Handle? {
        guard segments.indices.contains(index) else { return nil }
        let segment = segments[index]
        let component = referenceComponent(of: segment, shown: shown, layout: layout)
        let a = segment.from.value.values[component] + c.offset[component]
        let b = segment.to.value.values[component] + c.offset[component]
        let unit = outgoing ? KeyframeEase.outgoingHandle(segment.from.easeOut) : KeyframeEase.incomingHandle(segment.to.easeIn)
        let t0 = segment.from.time.seconds, t1 = segment.to.time.seconds
        let point = CGPoint(x: layout.x(t0 + Double(unit.x) * (t1 - t0)), y: layout.y(a + Double(unit.y) * (b - a), component: component))
        let anchor = outgoing
            ? CGPoint(x: layout.x(t0), y: layout.y(a, component: component))
            : CGPoint(x: layout.x(t1), y: layout.y(b, component: component))
        return Handle(segment: index, outgoing: outgoing, component: component, anchor: anchor, point: point)
    }

    /// The handles of the `selected` keyframe's eased sides. A linear side
    /// has none to show, nor does either side of a held segment.
    private func handles(_ c: Context, layout: KeyframeGraphLayout, selected: CMTime?, shown: [Int]) -> [Handle] {
        guard let selected else { return [] }
        // Segment `i` runs from keyframe `i` to the next, so the selected
        // keyframe's are the one before it and its own.
        let keyframes = c.value.keyframes
        let index = keyframes.lowerBound(of: selected) { $0.time }
        guard index < keyframes.count, keyframes[index].time == selected else { return [] }
        var result: [Handle] = []
        if index > 0, !c.segments[index - 1].from.hold, keyframes[index].easeIn != nil,
           let handle = handle(segment: index - 1, outgoing: false, of: c.segments, shown: shown, c, layout: layout) {
            result.append(handle)
        }
        if index < c.segments.count, !keyframes[index].hold, keyframes[index].easeOut != nil,
           let handle = handle(segment: index, outgoing: true, of: c.segments, shown: shown, c, layout: layout) {
            result.append(handle)
        }
        return result
    }

    /// The ease a side's handle drawn at `point` makes, measured against
    /// its segment. Over a flat segment there is no slope to read, so the
    /// speed it had is kept.
    private func ease(
        handleAt point: CGPoint, segment index: Int, outgoing: Bool, of segments: [KeyframeGraphLayout.Segment], shown: [Int], _ c: Context,
        layout: KeyframeGraphLayout
    ) -> KeyframeEase? {
        guard segments.indices.contains(index) else { return nil }
        let (from, to) = segments[index]
        let component = referenceComponent(of: segments[index], shown: shown, layout: layout)
        let a = from.value.values[component] + c.offset[component]
        let b = to.value.values[component] + c.offset[component]
        let t0 = from.time.seconds, t1 = to.time.seconds
        let flat = abs(b - a) < 1e-9
        let unit = CGPoint(
            x: (layout.seconds(atX: point.x) - t0) / (t1 - t0),
            y: flat ? 0 : (layout.value(atY: point.y, component: component) - a) / (b - a)
        )
        var ease = outgoing ? KeyframeEase.outgoing(handleAt: unit) : KeyframeEase.incoming(handleAt: unit)
        if flat {
            let previous = outgoing ? from.easeOut : to.easeIn
            ease = KeyframeEase(influence: ease.influence, speed: previous?.speed ?? 1)
        }
        return ease
    }

    // MARK: - Dragging

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }

    private func target(at point: CGPoint, _ c: Context, layout: KeyframeGraphLayout) -> Target {
        hit(at: point, c, layout: layout).target
    }

    /// What a click at `point` would take, and where that is drawn.
    private func hit(at point: CGPoint, _ c: Context, layout: KeyframeGraphLayout) -> (target: Target, point: CGPoint?) {
        let shown = visible(c.value.value.values.count)
        var handle: (handle: Handle, distance: CGFloat)?
        for candidate in handles(c, layout: layout, selected: selected, shown: shown) {
            let d = Self.distance(candidate.point, point)
            if d < Self.reach, d < handle?.distance ?? .infinity { handle = (candidate, d) }
        }
        var nearest: (target: Target, point: CGPoint, distance: CGFloat)?
        // Only those within reach across can be within reach.
        for index in layout.keyframeIndices(c.value.keyframes, fromX: point.x - Self.reach, toX: point.x + Self.reach) {
            let keyframe = c.value.keyframes[index]
            let x = layout.x(keyframe.time.seconds)
            for component in shown {
                let at = CGPoint(x: x, y: layout.y(keyframe.value.values[component] + c.offset[component], component: component))
                let d = Self.distance(at, point)
                if d < Self.reach, d < nearest?.distance ?? .infinity {
                    nearest = (.keyframe(keyframe.time, component: component), at, d)
                }
            }
        }
        // A handle just clear of its keyframe takes the click only when
        // clearly nearer, so the keyframe under it stays easy to take.
        if let handle, handle.distance < (nearest?.distance ?? .infinity) - 2 {
            return (.handle(segment: handle.handle.segment, outgoing: handle.handle.outgoing), handle.handle.point)
        }
        guard let nearest else { return (.scrub, nil) }
        if case .keyframe(let time, _) = nearest.target, NSEvent.modifierFlags.contains(.option) {
            return (.pull(time), nearest.point)
        }
        return (nearest.target, nearest.point)
    }

    /// Whether a drag has gone far enough to be one rather than a click.
    private static func moved(_ translation: CGSize) -> Bool {
        abs(translation.width) >= 2 || abs(translation.height) >= 2
    }

    private func dragGesture(_ c: Context, layout: KeyframeGraphLayout) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { gesture in
                guard !dragCancelled else { return }
                if drag == nil {
                    link?.active = key
                    isFocused = true
                    pointer.location = nil
                    NSCursor.arrow.set()
                    // A drag shows what it does at the playhead, not a skim.
                    hud.skim(to: nil)
                    let target = target(at: gesture.startLocation, c, layout: layout)
                    let click = SelectClick.current
                    drag = Drag(
                        target: target, layout: layout, original: c.value, segments: c.segments, selectedBefore: picked, click: click,
                        start: gesture.startLocation
                    )
                    switch target {
                    // A plain press on a keyframe not picked picks it alone,
                    // so a drag moves it; one picked keeps the rest.
                    case .keyframe(let time, _) where click == .only && !picked.contains(time):
                        picked.set([time], anchor: time)
                    case .pull(let time):
                        picked.set([time], anchor: time)
                    default:
                        break
                    }
                }
                guard let current = drag else { return }
                switch current.target {
                case .scrub:
                    guard Self.moved(gesture.translation) else { return }
                    lasso(to: gesture.location, c)
                    followEdges(at: gesture.location, isLasso: true, c) { lasso(to: gesture.location, c) }
                case .keyframe(let time, let component):
                    guard Self.moved(gesture.translation) else { return }
                    // A keyframe Command- or Shift-dragged joins those picked.
                    if !picked.contains(time) { picked.press(time, current.click) }
                    let place = { moveKeyframes(dragging: time, component: component, by: gesture.translation, c) }
                    place()
                    followEdges(at: gesture.location, isLasso: false, c, place)
                case .handle(let segment, let outgoing):
                    guard Self.moved(gesture.translation) else { return }
                    let alone = NSEvent.modifierFlags.contains(.option)
                    draft = movedHandle(segment, outgoing: outgoing, to: gesture.location, alone: alone, drag: current, c)
                case .pull(let time):
                    // The side the drag heads to; nothing until it heads somewhere.
                    guard abs(gesture.translation.width) >= 2 else { return }
                    let outgoing = gesture.translation.width > 0
                    let keyframes = current.original.keyframes
                    guard let index = keyframes.firstIndex(where: { $0.time == time }) else { return }
                    let segment = outgoing ? index : index - 1
                    guard segment >= 0, segment < keyframes.count - 1 else { return }
                    draft = movedHandle(segment, outgoing: outgoing, to: gesture.location, alone: true, drag: current, c)
                }
            }
            .onEnded { gesture in
                endEdges()
                defer {
                    draft = nil
                    drag = nil
                    lassoRect = nil
                }
                if dragCancelled {
                    dragCancelled = false
                    return
                }
                guard let current = drag else { return }
                let clicked = !Self.moved(gesture.translation)
                switch current.target {
                case .scrub:
                    // A click in empty space moves the playhead there and,
                    // without Shift or Command, selects nothing.
                    guard clicked else { return }
                    hud.onSeek(CMTimeMaximum(.zero, c.axis.timelineTime(atKey: c.axis.snapped(current.layout.seconds(atX: gesture.location.x)))))
                    if current.click == .only { picked.clear() }
                case .keyframe(let time, _) where clicked:
                    picked.click(time, current.click, in: current.original.keyframes.map(\.time))
                case .pull(let time) where clicked:
                    // Option-click: linear becomes bezier, and bezier linear.
                    edit { $0.toggleBezier(at: time) }
                default:
                    guard let draft, draft != current.original else { return }
                    commit(draft)
                    if let moves = current.moved {
                        picked.set(Set(moves.values), anchor: picked.anchor.flatMap { moves[$0] })
                    }
                }
            }
    }

    /// The lasso reaches to `pointer`, no further than the plot shows.
    private func lasso(to pointer: CGPoint, _ c: Context) {
        guard let current = drag else { return }
        // Points at the plot's edges are drawn a little past them.
        let shown = current.layout.plot.insetBy(dx: -Self.reach, dy: -Self.reach)
        let end = CGPoint(x: pointer.x.clamped(between: shown.minX, and: shown.maxX), y: pointer.y.clamped(between: shown.minY, and: shown.maxY))
        let rect = CGRect(
            x: min(current.start.x, end.x), y: min(current.start.y, end.y), width: abs(end.x - current.start.x), height: abs(end.y - current.start.y)
        )
        lassoRect = rect.intersection(shown)
        let kept = SelectClick.lassoAdds(NSEvent.modifierFlags) || current.click != .only ? current.selectedBefore.items : []
        picked.lasso(lassoHits(rect, c, layout: current.layout), keeping: kept)
    }

    /// The keyframes picked, moved as the one at `time` is dragged by
    /// `translation`, and what has been scrolled under it.
    private func moveKeyframes(dragging time: CMTime, component: Int, by translation: CGSize, _ c: Context) {
        guard let current = drag else { return }
        let (dx, dy) = constrained(translation)
        let toward = dx == 0 ? time : GraphMarkerLines.snapped(
            time.seconds + Double(dx) * current.layout.secondsPerPoint + current.scrolledSeconds,
            axis: c.axis, timeline: c.timeline, layout: current.layout
        )
        let moved = movedKeyframes(
            picked.items, dragged: time, component: component, toward: toward, dy: dy, in: current.original, layout: current.layout, c
        )
        draft = moved.value
        drag?.moved = moved.moves
    }

    /// Scrolls the graph while the drag holds the pointer at an edge of the
    /// plot, placing what is dragged again after each step: across, and for
    /// a lasso up and down too, while there are keyframes past that edge.
    private func followEdges(at pointer: CGPoint, isLasso: Bool, _ c: Context, _ place: @escaping () -> Void) {
        guard let plot = drag?.layout.plot else { return }
        // Shift keeps keyframes to going up and down.
        if !isLasso, drag?.lockedAxis == .vertical { return acrossEdges.end() }
        acrossEdges.track(
            pointer.x, from: isLasso ? { drag?.start.x ?? pointer.x } : nil, in: { plot.minX...plot.maxX },
            by: { scrollTimes(byPoints: $0, c) }, onScroll: place
        )
        guard isLasso else { return }
        valueEdges.track(
            pointer.y, from: { drag?.start.y ?? pointer.y }, in: { plot.minY...plot.maxY },
            by: { scrollValues(byPoints: $0, c) }, onScroll: place
        )
    }

    private func endEdges() {
        acrossEdges.end()
        valueEdges.end()
    }

    /// Lays the graph out again where a drag scrolled it, taking the drag's
    /// start along.
    private func relayDrag(_ c: Context) {
        guard var current = drag else { return }
        var c = c
        c.sharedTimes = shared?.keyTimes(for: c.axis, in: hud.project)
        let before = current.layout, plot = before.plot, insets = KeyframeGraphLayout.insets
        let after = layout(c, size: CGSize(
            width: plot.width + insets.leading + insets.trailing, height: plot.height + insets.top + insets.bottom
        ))
        current.start.x = after.x(before.seconds(atX: current.start.x))
        current.start.y = after.y(before.value(atY: current.start.y, component: 0), component: 0)
        current.scrolledSeconds += after.times.lowerBound - before.times.lowerBound
        current.layout = after
        drag = current
    }

    /// Scrolls time under a drag, and returns how many points it went.
    private func scrollTimes(byPoints points: CGFloat, _ c: Context) -> CGFloat {
        guard let before = drag?.layout else { return 0 }
        let moved = panTimes(byPoints: points, c, layout: before)
        guard abs(moved) > 0.01 else { return 0 }
        relayDrag(c)
        return moved
    }

    /// Scrolls the values under a lasso, down when positive, as far as there
    /// are keyframes, and returns how many points it went.
    private func scrollValues(byPoints points: CGFloat, _ c: Context) -> CGFloat {
        guard let layout = drag?.layout else { return 0 }
        let components = visible(c.value.value.values.count)
        let ys = c.value.keyframes.flatMap { keyframe in
            components.map { layout.y(keyframe.value.values[$0] + c.offset[$0], component: $0) }
        }
        let past = points < 0 ? layout.plot.minY - (ys.min() ?? .infinity) : (ys.max() ?? -.infinity) - layout.plot.maxY
        guard past > 0.5 else { return 0 }
        // And a little room past the last of them.
        let moved = min(abs(points), past + Self.reach) * (points < 0 ? -1 : 1)
        viewport.valuePan -= Double(moved / layout.plot.height) / viewport.valueZoom
        relayDrag(c)
        return moved
    }

    /// The keyframes with a point inside `rect`, on any component shown.
    private func lassoHits(_ rect: CGRect, _ c: Context, layout: KeyframeGraphLayout) -> Set<CMTime> {
        let shown = visible(c.value.value.values.count)
        let keyframes = c.value.keyframes
        let across = layout.keyframeIndices(keyframes, fromX: rect.minX, toX: rect.maxX)
        return Set(keyframes[across].filter { keyframe in
            let x = layout.x(keyframe.time.seconds)
            return shown.contains { component in
                rect.contains(CGPoint(x: x, y: layout.y(keyframe.value.values[component] + c.offset[component], component: component)))
            }
        }.map(\.time))
    }

    @ViewBuilder
    private var lassoOverlay: some View {
        if let lassoRect {
            LassoRectangle(size: lassoRect.size)
                .offset(x: lassoRect.minX, y: lassoRect.minY)
        }
    }

    /// A keyframe drag's movement across and up, which Shift keeps to one
    /// way: the way it moves most once it has gone four points, kept for
    /// the rest of the drag while Shift is down.
    private func constrained(_ translation: CGSize) -> (dx: CGFloat, dy: CGFloat) {
        let dx = translation.width, dy = translation.height
        guard NSEvent.modifierFlags.contains(.shift) else {
            if drag?.lockedAxis != nil { drag?.lockedAxis = nil }
            return (dx, dy)
        }
        var axis = drag?.lockedAxis
        if axis == nil, max(abs(dx), abs(dy)) >= 4 {
            axis = abs(dx) > abs(dy) ? .horizontal : .vertical
            drag?.lockedAxis = axis
        }
        switch axis ?? (abs(dx) > abs(dy) ? .horizontal : .vertical) {
        case .horizontal: return (dx, 0)
        case .vertical: return (0, dy)
        }
    }

    /// `original` with the keyframes at `times` moved together as the one
    /// at `dragged` moves toward `newTime`: by as much in time, kept on
    /// frames, clear of the keyframes not among them and where keyframes may
    /// be set (those outside already go no further out), and their
    /// `component` values by as much as the dragged one's moves for `dy`
    /// points down the plot. With where each landed, by where it was.
    private func movedKeyframes(
        _ times: Set<CMTime>, dragged time: CMTime, component: Int, toward newTime: CMTime, dy: CGFloat,
        in original: AnimatedValue<ComponentValue>, layout: KeyframeGraphLayout, _ c: Context
    ) -> (value: AnimatedValue<ComponentValue>, moves: [CMTime: CMTime]) {
        var result = original
        let times = times.filter { original.keyframe(at: $0) != nil }
        guard let dragged = original.keyframe(at: time), times.contains(time) else { return (result, [:]) }
        let frame = c.axis.keyTime(atTimeline: c.axis.timelineTime(atKey: time) + c.timeline.frameDuration) - time
        let room = original.shiftRange(of: times, gap: frame)
        let settable = c.axis.settable(reach, in: c.timeline)
        let lower = CMTimeMaximum(room.lower, CMTimeMinimum(.zero, CMTimeSubtract(settable.lower, times.min() ?? time)))
        let upper = CMTimeMinimum(room.upper, CMTimeMaximum(.zero, CMTimeSubtract(settable.upper, times.max() ?? time)))
        let shift = CMTimeMinimum(CMTimeMaximum(CMTimeSubtract(newTime, time), lower), upper)
        if dy != 0 {
            let shown = dragged.value.values[component] + c.offset[component]
            let newShown = layout.value(atY: layout.y(shown, component: component) + dy, component: component)
            let delta = key.parameter.clamped(newShown - c.offset[component], index: component) - dragged.value.values[component]
            for t in times {
                guard var moved = result.keyframe(at: t)?.value else { continue }
                moved.values[component] = key.parameter.clamped(moved.values[component] + delta, index: component)
                result.set(moved, at: t)
            }
        }
        var moves: [CMTime: CMTime] = [:]
        for t in times {
            let shifted = CMTimeAdd(t, shift)
            moves[t] = t == time ? shifted : c.axis.snapped(shifted.seconds)
        }
        // Rounding onto frames must not bring two of them together.
        if Set(moves.values).count < moves.count { moves = Dictionary(uniqueKeysWithValues: times.map { ($0, CMTimeAdd($0, shift)) }) }
        result.moveKeyframes(moves)
        return (result, moves)
    }

    /// Moves the keyframes at `times` `frames` frames along and their first
    /// shown component's value `points` up the plot, as a drag would, in
    /// one edit, and selects them where they land: the arrow keys' and
    /// VoiceOver's way to drag them.
    private func nudge(_ times: Set<CMTime>, frames: Int, points: CGFloat, _ c: Context, layout: KeyframeGraphLayout) {
        guard drag == nil, let time = picked.anchor.flatMap({ times.contains($0) ? $0 : nil }) ?? times.min() else { return }
        var toward = time
        if frames != 0 {
            let moved = CMTimeAdd(c.axis.timelineTime(atKey: time), CMTimeMultiply(c.timeline.frameDuration, multiplier: Int32(frames)))
            toward = c.axis.snapped(c.axis.keyTime(atTimeline: moved).seconds)
        }
        let component = visible(c.value.value.values.count).first ?? 0
        let moved = movedKeyframes(times, dragged: time, component: component, toward: toward, dy: -points, in: c.value, layout: layout, c)
        picked.set(Set(moved.moves.values), anchor: moved.moves[time])
        if moved.value != c.value { commit(moved.value) }
    }

    /// The keyframes with one side's ease set from a handle dragged to
    /// `location`. Unless `alone`, the keyframe's other handle, if that
    /// side is eased, swings to stay on one line through the keyframe with
    /// the dragged one, keeping its own length on screen. Dragged onto the
    /// keyframe, the handle goes and its side turns linear.
    private func movedHandle(_ segment: Int, outgoing: Bool, to location: CGPoint, alone: Bool, drag: Drag, _ c: Context) -> AnimatedValue<ComponentValue> {
        var result = drag.original
        let layout = drag.layout
        let segments = drag.segments
        let shown = visible(result.value.values.count)
        guard segments.indices.contains(segment),
              let dragged = handle(segment: segment, outgoing: outgoing, of: segments, shown: shown, c, layout: layout)
        else { return result }
        let keyframe = outgoing ? segments[segment].from : segments[segment].to
        let collapsed = Self.distance(location, dragged.anchor) < Self.collapseDistance
        var easeIn = keyframe.easeIn, easeOut = keyframe.easeOut
        let newEase = collapsed
            ? nil : ease(handleAt: location, segment: segment, outgoing: outgoing, of: segments, shown: shown, c, layout: layout)
        if outgoing { easeOut = newEase } else { easeIn = newEase }

        // The other side's handle, on the segment across the keyframe.
        let otherSegment = outgoing ? segment - 1 : segment + 1
        let otherEase = outgoing ? keyframe.easeIn : keyframe.easeOut
        if !alone, !collapsed, otherEase != nil,
           let other = handle(segment: otherSegment, outgoing: !outgoing, of: segments, shown: shown, c, layout: layout) {
            let length = Self.distance(other.point, other.anchor)
            let dx = location.x - dragged.anchor.x, dy = location.y - dragged.anchor.y
            let reach = hypot(dx, dy)
            if reach > 0 {
                let point = CGPoint(x: other.anchor.x - dx / reach * length, y: other.anchor.y - dy / reach * length)
                let swung = ease(handleAt: point, segment: otherSegment, outgoing: !outgoing, of: segments, shown: shown, c, layout: layout)
                if outgoing { easeIn = swung } else { easeOut = swung }
            }
        }
        result.setEase(at: keyframe.time, in: easeIn, out: easeOut)
        return result
    }

    private func leaveHover() {
        pointer.location = nil
        pointer.keyframe = nil
        NSCursor.arrow.set()
        hud.skim(to: nil)
    }

    /// The timeline time a skim at `x` on the plot shows, on a frame.
    private func skimTime(atX x: CGFloat, _ c: Context, layout: KeyframeGraphLayout) -> CMTime {
        let time = c.axis.timelineTime(atKey: c.axis.snapped(layout.seconds(atX: x)))
        return c.timeline.snappedToFrame(CMTimeMaximum(.zero, time))
    }

    // MARK: - Editing

    /// Saves keyframes the graph made, drawing them until the project has
    /// them.
    private func commit(_ value: AnimatedValue<ComponentValue>) {
        committed = value
        edit { $0 = value }
        commitFallback?.cancel()
        commitFallback = Task { @MainActor in
            // In case the edit didn't land and nothing clears it.
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            if committed == value { committed = nil }
        }
    }

    /// The time a double-click at `x` puts a keyframe at: on a frame, and
    /// on the first or last it may be on for a click just past it. Nil
    /// further out, saying why.
    private func newKeyframeTime(atX x: CGFloat, _ c: Context, layout: KeyframeGraphLayout) -> CMTime? {
        let time = c.axis.snapped(layout.seconds(atX: x))
        let settable = c.axis.settable(reach, in: c.timeline)
        let nearest = CMTimeMinimum(CMTimeMaximum(time, settable.lower), settable.upper)
        // One that is there already is only picked.
        if nearest == time || c.value.keyframe(at: time) != nil { return time }
        if reach == .clip, abs(layout.x(nearest.seconds) - x) > Self.reach {
            RefusalNotice.shared.tell("Keyframes stay on the clip. Turn on Past Clip Ends to set them outside it.")
            return nil
        }
        return nearest
    }

    private func addKeyframe(at time: CMTime) {
        edit { value in
            if value.keyframe(at: time) == nil { value.toggleKeyframe(at: time) }
        }
    }

    private func addKeyframeAtPlayhead(_ c: Context) {
        let time = c.axis.playheadKeyTime(atTimeline: c.timeline.snappedToFrame(hud.playhead))
        addKeyframe(at: time)
        picked.set([time], anchor: time)
    }

    private func deleteKeyframes(at times: [CMTime]) {
        guard !times.isEmpty else { return }
        edit { value in for time in times { value.removeKeyframe(at: time) } }
        picked.clear()
    }

    /// What Copy takes with no keyframe pointed at: the selected ones, or
    /// with none selected all of them, as after a bake.
    private func copyTargets(_ c: Context) -> [CMTime] {
        let times = c.value.keyframes.map(\.time)
        let selected = times.filter(picked.contains)
        return selected.isEmpty ? times : selected
    }

    @discardableResult
    private func copyKeyframes(at times: [CMTime]) -> Bool {
        KeyframeClipboard.copy([key: times], in: hud.project)
    }

    /// Pastes the keyframes copied last at the playhead, whichever
    /// parameter they came from, and selects them where they land.
    private func pasteKeyframes() {
        let project = hud.project
        guard let timeline = project.timeline(id: key.timelineID) else { return }
        let time = timeline.snappedToFrame(hud.playhead)
        guard let times = KeyframeClipboard.paste(onto: [key], in: project, at: time, edit: hud.onEdit)[key] else { return }
        picked.set(Set(times), anchor: times.first)
    }

    /// Command-C, X, V and A, for this graph's keyframes: heard from the
    /// window, since the Edit menu would otherwise take them for what is
    /// selected in the editor behind. In a linked panel they are the graph
    /// last clicked's, as the presets are.
    private func editKey(_ event: NSEvent, _ c: Context) -> Bool {
        guard drag == nil, let command = KeyframeEditKey(event), shared.map({ $0.activeKey == key }) ?? true else { return false }
        switch command {
        case .copy:
            copyKeyframes(at: copyTargets(c))
        case .cut:
            let selected = c.value.keyframes.map(\.time).filter(picked.contains)
            if selected.isEmpty {
                RefusalNotice.shared.tell("Select the keyframes to cut first.")
            } else if copyKeyframes(at: selected) {
                deleteKeyframes(at: selected)
            }
        case .paste:
            pasteKeyframes()
        case .selectAll:
            picked.selectAll(c.value.keyframes.map(\.time))
        }
        return true
    }

    private func edit(_ change: @escaping (inout AnimatedValue<ComponentValue>) -> Void) {
        let key = key
        hud.onEdit { $0.editComponents(of: key, change) }
    }
}

// MARK: - Layers

extension KeyframeGraphView {
    /// The grid, its labels, the clip's ends and the curves: everything
    /// that stays put while the selection changes.
    fileprivate struct Curves: View, Equatable {
        let value: AnimatedValue<ComponentValue>
        let offset: [Double]
        let layout: KeyframeGraphLayout
        /// The components drawn, which the viewport doesn't hide.
        let shown: [Int]
        let separateScales: Bool
        let parameter: AnimatedParameter
        /// The clip's ends, in the parameter's time.
        let span: ClosedRange<Double>
        let isOfClip: Bool
        /// Its ends without what it plays only under transitions, and where
        /// that is across.
        let ownSpan: ClosedRange<Double>
        let underTransitions: [ClosedRange<CGFloat>]
        /// Where the frame after the clip starts across, and its width
        /// (`KeyframeGraphLayout.nextFrame`).
        let nextFrame: [CGFloat]?
        /// The timecodes at the plot's left and right.
        let timecodes: [String]
        /// The curves alone, faint, behind the ones being edited.
        var isBehind = false

        var body: some View {
            Canvas { context, _ in draw(in: &context) }
        }

        private func draw(in context: inout GraphicsContext) {
            let plot = layout.plot
            let count = value.value.values.count
            let colors = (0..<count).map { KeyframeGraphView.color($0, of: count) }
            if isBehind {
                context.clip(to: Path(plot))
                for (component, line) in zip(shown, curves()) {
                    context.stroke(line, with: .color(colors[component].opacity(0.4)), lineWidth: 1)
                }
                return
            }
            // The values the axis is labelled in: the one scale, or with
            // separate scales the first shown component's, in its color.
            let labelled = shown.first ?? 0
            let labelColor = separateScales && count > 1 ? colors[labelled] : Design.textTertiary
            let ticks = KeyframeGraphLayout.ticks(in: layout.values[labelled])
            let tickLabels = ticks.map { tick in
                context.resolve(Text(parameter.label(tick, component: labelled)).font(Design.Typeface.numericScale).foregroundStyle(labelColor))
            }
            let labelHeight = tickLabels.map { $0.measure(in: CGSize(width: CGFloat.infinity, height: .infinity)).height }.max() ?? 0
            let timeLabels = timecodes.map { context.resolve(Text($0).font(Design.Typeface.numericScale).foregroundStyle(Design.textTertiary)) }

            context.drawLayer { layer in
                layer.clip(to: Path(CGRect(x: 0, y: plot.minY - 6, width: plot.maxX + 14, height: plot.height + 30)))
                // A label too close to the last one drawn is left out, its
                // line kept: a squashed plot has room for fewer.
                var lastLabelY: CGFloat?
                for (tick, label) in zip(ticks, tickLabels) {
                    let y = layout.y(tick, component: labelled)
                    layer.fill(Path(CGRect(x: plot.minX, y: y, width: plot.width, height: 0.5)), with: .color(.white.opacity(0.08)))
                    if let lastLabelY, abs(y - lastLabelY) < labelHeight { continue }
                    layer.draw(label, at: CGPoint(x: plot.minX - 6, y: y), anchor: .trailing)
                    lastLabelY = y
                }
                for (label, (seconds, anchor)) in zip(timeLabels, [(layout.times.lowerBound, UnitPoint.topLeading), (layout.times.upperBound, .topTrailing)]) {
                    layer.draw(label, at: CGPoint(x: layout.x(seconds), y: plot.maxY + 4), anchor: anchor)
                }
                if isOfClip {
                    ClipSpanMarks.drawOutside(in: &layer, from: layout.x(span.lowerBound), to: layout.x(span.upperBound), area: plot)
                }
                if !underTransitions.isEmpty {
                    var plotted = layer
                    plotted.clip(to: Path(plot))
                    ClipSpanMarks.drawUnderTransitions(in: &plotted, underTransitions, minY: plot.minY, height: plot.height)
                }
                if let nextFrame {
                    var plotted = layer
                    plotted.clip(to: Path(plot))
                    ClipSpanMarks.drawNextFrame(in: &plotted, x: nextFrame[0], width: nextFrame[1], minY: plot.minY, height: plot.height)
                }
                // The clip's ends, where its keyframes stop playing.
                for edge in Set([span.lowerBound, span.upperBound, ownSpan.lowerBound, ownSpan.upperBound]) where layout.times.contains(edge) {
                    layer.fill(Path(CGRect(x: layout.x(edge) - 0.5, y: plot.minY, width: 1, height: plot.height)), with: .color(.white.opacity(0.18)))
                }
            }

            context.clip(to: Path(plot.insetBy(dx: -6, dy: -6)))
            for (component, line) in zip(shown, curves()) {
                context.stroke(line, with: .color(colors[component]), lineWidth: 1.5)
            }
        }

        /// A line per shown component, read once per point across for them
        /// all: sampled between keyframes, every two points or so; straight
        /// where the value holds or blends linearly, before the first and
        /// after the last. Only the segments in view are drawn, each read
        /// along its own two keyframes as `AnimatedValue.value(atSeconds:)`
        /// would read it.
        private func curves() -> [Path] {
            var lines = shown.map { _ in [CGPoint]() }
            func add(_ seconds: Double, _ read: (Int) -> Double) {
                let x = layout.x(seconds)
                for (line, component) in shown.enumerated() {
                    lines[line].append(CGPoint(x: x, y: layout.y(read(component) + offset[component], component: component)))
                }
            }
            func paths(dense: Bool = false) -> [Path] {
                lines.map { points in Path { $0.addLines(dense ? KeyframeGraphLayout.thinned(points) : points) } }
            }
            let start = layout.times.lowerBound, end = layout.times.upperBound
            let keyframes = value.keyframes
            guard let first = keyframes.first, let last = keyframes.last else {
                add(start) { value.value.values[$0] }
                add(end) { value.value.values[$0] }
                return paths()
            }
            // Fewer samples on a very wide plot.
            let step = Double(max(2, layout.plot.width / 400)) * layout.secondsPerPoint
            if start < first.time.seconds { add(start) { first.value.values[$0] } }
            // Segment `i` runs from keyframe `i` to the next: those in view
            // are from the one before the first keyframe in view to the
            // last keyframe in view, and a segment across the whole view
            // when none is.
            let inView = KeyframeGraphLayout.indices(of: keyframes, from: start, through: end)
            for index in max(inView.lowerBound - 1, 0)..<min(inView.upperBound, keyframes.count - 1) {
                let from = keyframes[index], to = keyframes[index + 1]
                let a = max(from.time.seconds, start), b = min(to.time.seconds, end)
                guard a <= b else { continue }
                if from.hold {
                    // Flat to the next keyframe, which then starts its own.
                    add(a) { from.value.values[$0] }
                    add(b) { from.value.values[$0] }
                    continue
                }
                let t0 = from.time.seconds, length = to.time.seconds - t0
                func blended(_ seconds: Double) -> (Int) -> Double {
                    let progress = length > 0
                        ? KeyframeEase.progress((seconds - t0) / length, leaving: from.easeOut, arriving: to.easeIn) : 1
                    return { from.value.values[$0] + (to.value.values[$0] - from.value.values[$0]) * progress }
                }
                // A linear blend is straight between its ends, unless
                // time is bent on its way across.
                if from.easeOut != nil || to.easeIn != nil || layout.bendsLines {
                    var seconds = a
                    while step > 0, seconds < b {
                        add(seconds, blended(seconds))
                        seconds += step
                    }
                } else {
                    add(a, blended(a))
                }
                add(b, blended(b))
            }
            if end > last.time.seconds {
                add(max(last.time.seconds, start)) { last.value.values[$0] }
                add(end) { last.value.values[$0] }
            }
            return paths(dense: KeyframeGraphLayout.isDense(inView.count, across: layout.plot.width))
        }
    }

    /// The selected keyframe's handles and every keyframe's mark.
    fileprivate struct Marks: View, Equatable {
        let value: AnimatedValue<ComponentValue>
        let offset: [Double]
        let layout: KeyframeGraphLayout
        let shown: [Int]
        let selected: Set<CMTime>
        let handles: [Handle]

        var body: some View {
            Canvas { context, _ in draw(in: &context) }
                .allowsHitTesting(false)
        }

        private func draw(in context: inout GraphicsContext) {
            context.clip(to: Path(layout.plot.insetBy(dx: -6, dy: -6)))
            for handle in handles {
                var stem = Path()
                stem.move(to: handle.anchor)
                stem.addLine(to: handle.point)
                context.stroke(stem, with: .color(.white.opacity(0.6)), lineWidth: 1)
                context.fill(Path(ellipseIn: CGRect(x: handle.point.x - 3.5, y: handle.point.y - 3.5, width: 7, height: 7)), with: .color(.white))
            }
            // A mark of each kind, made once and moved to each point; only
            // for the keyframes whose marks reach into the clip (its six
            // points past the plot, and a mark's five).
            var marks: [Int: Path] = [:]
            let margin: CGFloat = 12
            let inView = layout.keyframeIndices(value.keyframes, fromX: layout.plot.minX - margin, toX: layout.plot.maxX + margin)
            let thins = KeyframeGraphLayout.isDense(inView.count, across: layout.plot.width)
            // Packed close, marks of a kind and color a few points apart,
            // less than half a mark, are one solid band: one is enough.
            struct Place: Hashable {
                var across: CGFloat, down: CGFloat, kind: Int, component: Int, isSelected: Bool
            }
            var marked: Set<Place> = []
            for keyframe in value.keyframes[inView] {
                let isSelected = selected.contains(keyframe.time)
                let kind = (keyframe.easeIn != nil ? 1 : 0) | (keyframe.easeOut != nil ? 2 : 0) | (keyframe.hold ? 4 : 0)
                let x = layout.x(keyframe.time.seconds)
                let mark = marks[kind] ?? KeyframeMarkShape(easedIn: keyframe.easeIn != nil, easedOut: keyframe.easeOut != nil, holds: keyframe.hold)
                    .path(in: CGRect(x: -5, y: -5, width: 10, height: 10))
                marks[kind] = mark
                let fill = isSelected ? Design.keyframe : Design.textSecondary
                for component in shown {
                    let y = layout.y(keyframe.value.values[component] + offset[component], component: component)
                    if thins, !marked.insert(Place(
                        across: (x / 4).rounded(), down: (y / 4).rounded(),
                        kind: kind, component: component, isSelected: isSelected
                    )).inserted { continue }
                    let placed = mark.applying(CGAffineTransform(translationX: x, y: y))
                    context.fill(placed, with: .color(fill))
                    context.stroke(placed, with: .color(.black.opacity(0.5)), lineWidth: 0.5)
                }
            }
        }
    }

    /// A ring round what a click under the pointer would take. It follows
    /// the pointer alone, so the graph doesn't redraw as it moves.
    fileprivate struct HoverRing: View {
        let pointer: GraphPointer
        /// Where the point a click at a location takes is drawn.
        let ring: (CGPoint) -> CGPoint?

        var body: some View {
            let point = pointer.location.flatMap(ring)
            Canvas { context, _ in
                guard let point else { return }
                context.stroke(Path(ellipseIn: CGRect(x: point.x - 7, y: point.y - 7, width: 14, height: 14)), with: .color(.white), lineWidth: 1)
            }
            .allowsHitTesting(false)
        }
    }

    /// The right-click menu: eases and Delete for the keyframe under the
    /// pointer (and the others picked, when it is one of them), or else the
    /// selected ones or the one at the playhead; with none, a keyframe to
    /// add at the playhead.
    fileprivate struct GraphMenu: View {
        let pointer: GraphPointer
        /// What the menu acts on, given the keyframe under the pointer.
        let targets: (CMTime?) -> [CMTime]
        let onEase: (EaseChoice, [CMTime]) -> Void
        /// Whether there is a stretch to put an ease template on.
        let hasStretch: Bool
        let onDelete: ([CMTime]) -> Void
        let onAdd: () -> Void
        let onCopy: ([CMTime]) -> Void
        let onPaste: () -> Void

        var body: some View {
            let times = targets(pointer.keyframe)
            if !times.isEmpty {
                KeyframeEaseMenuItems(hasStretch: hasStretch) { onEase($0, times) }
                Divider()
                KeyframeClipboardMenuItems(
                    count: times.count, onCut: { onCopy(times); onDelete(times) }, onCopy: { onCopy(times) }, onPaste: onPaste
                )
                Divider()
                Button(times.count == 1 ? "Delete Keyframe" : "Delete \(times.count) Keyframes", role: .destructive) { onDelete(times) }
            } else {
                Button("Add Keyframe at Playhead", action: onAdd)
                KeyframeClipboardMenuItems(count: 0, onCopy: {}, onPaste: onPaste)
            }
        }
    }
}

/// Where the pointer is over a graph, and the keyframe a click there would
/// take, kept apart from the graph's state so that following the pointer
/// redraws only what shows it.
@MainActor @Observable
private final class GraphPointer {
    var location: CGPoint?
    var keyframe: CMTime?
}

/// Turns the graph editors' skimming on or off (`KeyframeGraphHUDs.skims`):
/// on, the viewer shows the frame under the pointer as it moves over a
/// graph, as on the timeline.
struct GraphSkimToggle: View {
    @Bindable var hud: KeyframeGraphHUDs

    var body: some View {
        Toggle(isOn: $hud.skims) { Image(systemName: Design.Symbol.skim) }
            .toggleStyle(.icon)
            .help(hud.skims ? "Skimming on: the viewer shows the frame under the pointer" : "Skimming off: the viewer shows the playhead")
            .accessibilityLabel("Skimming")
    }
}

/// Which keyframe the ease presets act on, and the presets: on a graph's
/// own row, or for a linked panel on its top row, where the keyframe is
/// named with its graph (`named`).
struct KeyframeEasePresets: View {
    let hud: KeyframeGraphHUDs
    let key: ParameterKey
    /// The keyframes the presets act on, in time order.
    let targets: [CMTime]
    let axis: ParameterTimeAxis
    let timeline: Timeline
    var named = false
    @State private var showsHandles = false

    private var description: String {
        switch targets.count {
        case 0: "No keyframe selected"
        case 1: "Keyframe \(axis.timelineTime(atKey: targets[0]).signedTimecode(frameRate: timeline.frameRate))"
        default: "\(targets.count) keyframes"
        }
    }

    var body: some View {
        let title = named ? "\(hud.project.parameterTitle(of: key)) · " : ""
        Text(title + description)
            .foregroundStyle(Design.textTertiary)
            .lineLimit(1)
            .truncationMode(named ? .middle : .tail)
            .help(title + description)
            .accessibilityLabel(title + description)
            .layoutPriority(1)
        Spacer(minLength: 0)
        Menu("Ease") {
            ForEach(KeyframeEase.Preset.allCases) { preset in
                Button(preset.name) {
                    let key = key, targets = targets
                    hud.onEdit { $0.editComponents(of: key) { value in for time in targets { value.applyEase(preset, at: time) } } }
                }
                .help(preset.detail)
            }
        }
        .fixedSize()
        .disabled(targets.isEmpty)
        .help(targets.isEmpty ? "Pick keyframes to ease them" : "Change how the picked keyframes speed up and slow down")
        EaseTemplateButton(asksSide: targets.count == 1) { template, side in
            let key = key, targets = targets
            hud.onEdit { $0.editComponents(of: key) { $0.applyEase(.template(template, side), at: targets) } }
        }
        .disabled(targets.isEmpty || (hud.project.components(of: key)?.keyframes.count ?? 0) < 2)
        Button("Handles…") { showsHandles = true }
            .fixedSize()
            .disabled(targets.count != 1)
            .help("Set one keyframe's ease reach and speed with the keyboard or VoiceOver")
            .popover(isPresented: $showsHandles) {
                if targets.count == 1, let time = targets.first {
                    KeyframeEaseControls(hud: hud, key: key, time: time)
                }
            }
    }
}
