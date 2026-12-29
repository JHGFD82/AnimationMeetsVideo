import AppKit
import CoreMedia
import SwiftUI

/// A transition's curve, large, along its own stretch of the timeline
/// (`DesignerTimeRail`): across is time, with some of the timeline shown on
/// either side of the transition, and up is how much of the clip shows, so
/// that of a way out falls, as its wedge does on the
/// timeline (`TransitionWedge`). Its points and handles are dragged, its two
/// ends taking the transition's start and end with them; an Option-drag
/// pulls a handle out of a point. A press on the line adds a point, and a press beside it moves the playhead
/// there. Below it, the ready-made curves and what is done to the point
/// picked.
struct TransitionCurveChart: View {
    let hud: KeyframeGraphHUDs
    let key: KeyframeDesignerKey
    let edge: TransitionEdge
    var sceneTracks: () -> [UUID: ChangeScoreTrack] = { [:] }

    @State private var drag = DesignerDrag()
    @State private var press: Press?
    @State private var picked: TransitionCurveGrip?
    /// What the chart showed when a drag of an end began: refitted as it
    /// goes, the end would keep away from the pointer.
    @State private var heldWindow: ClosedRange<Double>?
    @FocusState private var isFocused: Bool

    /// What a press on the chart is doing.
    private enum Press {
        /// Moving part of the curve, from where it was on the chart.
        case moving(TransitionCurve, TransitionCurveGrip, from: CGPoint)
        /// Moving the transition's own start or end, from as it was.
        case resizing(TransitionEdge, of: ClipTransition)
        /// With Option on a point, from where it was on the chart: a drag
        /// pulls a handle out of it, and a click makes it a corner or not.
        case pulling(TransitionCurve, TransitionCurveGrip, from: CGPoint)
        /// Option-clicking the line's stretch after a point.
        case straighten(Int)
        case scrubbing
    }

    private static let keys: Set<KeyEquivalent> = [
        .leftArrow, .rightArrow, .upArrow, .downArrow, .tab, .backTab, .return, .delete, .deleteForward,
    ]
    /// Over and under the curve, under the ruler and the loop bar.
    private nonisolated static let insets = (top: CGFloat(22), bottom: CGFloat(26))
    /// The height of the row under the chart.
    static let toolsHeight: CGFloat = 34
    /// How far an Option-press may go and still be a click, in points.
    private static let clickReach: CGFloat = 4
    /// The least shown on either side of the transition, in seconds: what
    /// Loop Transition plays there.
    static let beside = 0.5

    /// What the chart shows of the timeline, in seconds. A second either
    /// side at most, which is as far past its end as the timeline shows
    /// (`TimelineViewport.contentSeconds`).
    static func window(of span: TransitionSpan) -> ClosedRange<Double> {
        let start = span.start.seconds, end = max(span.end.seconds, start), room = ((end - start) * 0.2).clamped(between: beside, and: 1)
        return (start - room)...(end + room)
    }

    /// What shows of the timeline: where a loop region may be drawn, and,
    /// with the clip, the playhead may go.
    static func shownRange(of span: TransitionSpan, in timeline: Timeline) -> CMTimeRange {
        let window = window(of: span)
        return CMTimeRangeGetIntersection(
            CMTimeRange(start: .zero, end: timeline.duration),
            otherRange: CMTimeRange(
                start: CMTime(seconds: window.lowerBound, preferredTimescale: 600), end: CMTime(seconds: window.upperBound, preferredTimescale: 600)
            )
        )
    }

    var body: some View {
        let project = drag.project ?? hud.project
        VStack(spacing: 0) {
            if let transition = project.clipAndLayer(key.clipID, in: key.timelineID)?.clip.transition(at: edge),
               let span = project.transitionSpan(at: edge, of: key.clipID, in: key.timelineID), let timeline = project.timeline(id: key.timelineID) {
                DesignerTimeRail(
                    hud: hud, timeline: timeline, window: heldWindow ?? Self.window(of: span), limits: Self.shownRange(of: span, in: timeline), markedClips: [key.clipID]
                ) { viewport in
                    chart(transition.curve, span, timeline, viewport)
                }
                Groove(axis: .horizontal)
                tools(transition.curve)
            }
        }
        .onDisappear { drag.drop(hud) }
        .onChange(of: edge) { _, _ in picked = nil }
    }

    private func chart(_ curve: TransitionCurve, _ span: TransitionSpan, _ timeline: Timeline, _ viewport: TimelineViewport) -> some View {
        GeometryReader { geometry in
            let plot = Plot(of: span, in: viewport, height: geometry.size.height, edge: edge)
            ZStack(alignment: .topLeading) {
                Canvas { context, size in draw(curve, span, timeline, in: plot, width: size.width, &context) }
                    .accessibilityHidden(true)
                PlayDot(hud: hud, span: span, curve: curve, plot: plot)
                ForEach(curve.grips, id: \.self) { grip in element(grip, of: curve, plot) }
            }
            .contentShape(Rectangle())
            .gesture(dragging(curve, timeline, viewport, plot))
        }
        .background { DesignerBackdrop(art: .transitionDesigner) }
        .sunken(.sunken)
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .claimsKeys(Self.keys, while: $isFocused)
        .onKeyPress(keys: Self.keys.subtracting([.delete, .deleteForward])) { handle($0, curve) }
        .onDeleteKey(while: isFocused) { remove(from: curve) }
        .help("How much of the clip shows, from the transition\u{2019}s start to its end. Drag the start or end to change when the transition starts or ends. Drag the points and handles between, and Option-drag any point to pull a handle out of it. Click the line to add a point, and Option-click a point for a corner.")
    }

    /// The curve's place in the chart: over the transition's own time.
    struct Plot: Equatable {
        var rect: CGRect
        var edge: TransitionEdge

        init(of span: TransitionSpan, in viewport: TimelineViewport, height: CGFloat, edge: TransitionEdge) {
            let from = viewport.x(atSeconds: span.start.seconds), to = viewport.x(atSeconds: span.end.seconds)
            let insets = TransitionCurveChart.insets
            rect = CGRect(
                x: from, y: insets.top, width: max(to - from, 10), height: max(height - insets.top - insets.bottom, 10)
            )
            self.edge = edge
        }

        private var frame: TransitionCurveFrame { TransitionCurveFrame(size: rect.size, edge: edge, inset: 0) }

        func screen(_ place: CGPoint) -> CGPoint {
            let at = frame.screen(place)
            return CGPoint(x: at.x + rect.minX, y: at.y + rect.minY)
        }

        func curve(_ point: CGPoint) -> CGPoint { frame.curve(CGPoint(x: point.x - rect.minX, y: point.y - rect.minY)) }

        func path(of curve: TransitionCurve) -> Path { frame.path(of: curve).offsetBy(dx: rect.minX, dy: rect.minY) }
    }

    // MARK: Drawing

    private func draw(_ curve: TransitionCurve, _ span: TransitionSpan, _ timeline: Timeline, in plot: Plot, width: CGFloat, _ context: inout GraphicsContext) {
        let rect = plot.rect, tint = Design.ToolTone.transitionDesigner.color
        for step in 0...4 {
            let x = rect.minX + rect.width * CGFloat(step) / 4, y = rect.minY + rect.height * CGFloat(step) / 4
            context.stroke(Path { $0.move(to: CGPoint(x: x, y: rect.minY)); $0.addLine(to: CGPoint(x: x, y: rect.maxY)) }, with: .color(.white.opacity(0.07)), lineWidth: 1)
            context.stroke(Path { $0.move(to: CGPoint(x: rect.minX, y: y)); $0.addLine(to: CGPoint(x: rect.maxX, y: y)) }, with: .color(.white.opacity(0.07)), lineWidth: 1)
        }
        func label(_ text: String, at point: CGPoint, _ anchor: UnitPoint, _ color: Color = Design.textTertiary) {
            context.draw(Text(text).font(Design.Typeface.micro).foregroundStyle(color), at: point, anchor: anchor)
        }
        label("Shown", at: CGPoint(x: rect.minX - 6, y: rect.minY - 3), .bottomTrailing)
        label("Hidden", at: CGPoint(x: rect.minX - 6, y: rect.maxY - 3), .bottomTrailing)
        let frames = Int((span.duration.seconds / timeline.frameDuration.seconds).rounded())
        label("\(frames) \(frames == 1 ? "frame" : "frames")", at: CGPoint(x: rect.midX, y: rect.maxY + 6), .top)
        // On either side the clip is hidden or shown throughout.
        let before = plot.screen(CGPoint(x: 0, y: 0)).y, after = plot.screen(CGPoint(x: 1, y: 1)).y
        context.stroke(
            Path {
                $0.move(to: CGPoint(x: 0, y: before))
                $0.addLine(to: CGPoint(x: rect.minX, y: before))
                $0.move(to: CGPoint(x: rect.maxX, y: after))
                $0.addLine(to: CGPoint(x: width, y: after))
            },
            with: .color(tint.opacity(0.45)), lineWidth: 1.5
        )
        if let cut = span.cut, let at = span.fraction(at: cut) {
            let x = rect.minX + rect.width * at
            context.stroke(
                Path { $0.move(to: CGPoint(x: x, y: rect.minY)); $0.addLine(to: CGPoint(x: x, y: rect.maxY)) },
                with: .color(Design.textSecondary), style: StrokeStyle(lineWidth: 1, dash: [3, 3])
            )
            label("Cut", at: CGPoint(x: x, y: rect.minY - 5), .bottom, Design.textSecondary)
        }
        let line = plot.path(of: curve)
        var under = line
        // Down to where none of the clip shows.
        under.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        under.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        under.closeSubpath()
        context.fill(under, with: .color(tint.opacity(0.14)))
        context.stroke(line, with: .color(tint), lineWidth: 2)
        for grip in curve.grips {
            guard case .handle(let index, _) = grip, let place = curve.place(of: grip) else { continue }
            let from = plot.screen(curve.points[index].location), to = plot.screen(place)
            context.stroke(Path { $0.move(to: from); $0.addLine(to: to) }, with: .color(Design.textSecondary), lineWidth: 1)
        }
        for grip in curve.grips {
            guard let place = curve.place(of: grip) else { continue }
            let at = plot.screen(place), isPicked = isFocused && picked == grip
            let ink = isPicked ? Design.accent : Design.textPrimary
            var isPoint = false
            if case .point = grip { isPoint = true }
            let reach: CGFloat = isPoint ? 5 : 3.5
            let box = CGRect(x: at.x - reach, y: at.y - reach, width: reach * 2, height: reach * 2)
            // A point is a diamond, as a keyframe is, and a handle a dot.
            let mark = isPoint
                ? Path { path in
                    path.addLines([CGPoint(x: at.x, y: box.minY), CGPoint(x: box.maxX, y: at.y), CGPoint(x: at.x, y: box.maxY), CGPoint(x: box.minX, y: at.y)])
                    path.closeSubpath()
                }
                : Path(ellipseIn: box)
            context.stroke(mark, with: .color(.black.opacity(0.6)), lineWidth: 3)
            context.fill(mark, with: .color(ink))
        }
    }

    /// Where the playhead has the curve; the rail draws the playhead
    /// itself. A view of its own, since it alone follows playing.
    private struct PlayDot: View {
        let hud: KeyframeGraphHUDs
        let span: TransitionSpan
        let curve: TransitionCurve
        let plot: Plot

        var body: some View {
            let playing = hud.playback.flatMap { $0.isPlaying ? $0 : nil }, parked = hud.playhead
            SwiftUI.TimelineView(.animation(paused: playing == nil)) { _ in
                let time = playing.map { $0.player.currentTime() }.flatMap { $0.isNumeric ? $0 : nil } ?? parked
                if let at = span.fraction(at: time) {
                    let place = plot.screen(CGPoint(x: at, y: curve.value(at: at)))
                    Circle()
                        .fill(Design.textPrimary)
                        .frame(width: 6, height: 6)
                        .offset(x: place.x - 3, y: place.y - 3)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    // MARK: Editing

    private func dragging(_ curve: TransitionCurve, _ timeline: Timeline, _ viewport: TimelineViewport, _ plot: Plot) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                if press == nil { press = begin(at: value.startLocation, curve, plot) }
                // A click leaves it where it is.
                let moved = drag.isActive || hypot(value.translation.width, value.translation.height) >= 2
                switch press {
                case .moving(let found, let grip, let from):
                    if moved { move(grip, of: found, from: from, by: value.translation, plot) }
                case .pulling(let found, let grip, let from):
                    guard drag.isActive || hypot(value.translation.width, value.translation.height) >= Self.clickReach else { return }
                    let to = plot.curve(CGPoint(x: from.x + value.translation.width, y: from.y))
                    move(found.pulled(by: grip, toward: to), of: found, from: from, by: value.translation, plot)
                case .resizing(let end, let found):
                    guard moved else { return }
                    if heldWindow == nil { heldWindow = viewport.visibleSeconds }
                    drag.step(hud, key, resize(end, of: found, by: CMTime(seconds: Double(value.translation.width / viewport.pixelsPerSecond), preferredTimescale: 600)))
                case .scrubbing:
                    hud.onSeek(DesignerRuler.time(atX: value.location.x, in: viewport, of: timeline))
                case .straighten, nil:
                    break
                }
            }
            .onEnded { value in
                let clicked = !drag.isActive && hypot(value.translation.width, value.translation.height) < Self.clickReach
                switch press {
                case .pulling(_, let grip, _) where clicked: edit(curve) { $0.toggleCorner(grip.index) }
                case .straighten(let index) where clicked: edit(curve) { $0.straightenSegment(index) }
                default: break
                }
                press = nil
                heldWindow = nil
                drag.end(hud)
            }
    }

    /// Follows a drag of a point or handle from where it was on the chart.
    private func move(_ grip: TransitionCurveGrip, of found: TransitionCurve, from: CGPoint, by translation: CGSize, _ plot: Plot) {
        var to = plot.curve(CGPoint(x: from.x + translation.width, y: from.y + translation.height))
        if case .handle(let index, _) = grip, !NSEvent.modifierFlags.contains(.command) {
            // Level with its point, where the curve is still.
            let level = found.points[index].location.y
            if abs(plot.screen(CGPoint(x: 0, y: to.y)).y - plot.screen(CGPoint(x: 0, y: level)).y) < 5 { to.y = level }
        }
        var edited = found
        edited.move(grip, to: to)
        picked = edited.place(of: grip) == nil ? .point(grip.index) : grip
        drag.step(hud, key, change(edited))
    }

    /// Which end of the transition a point of the curve is; nil for one
    /// between them, or a handle.
    private func end(at grip: TransitionCurveGrip, of curve: TransitionCurve) -> TransitionEdge? {
        guard case .point(let index) = grip else { return nil }
        return index == 0 ? .leading : index == curve.points.count - 1 ? .trailing : nil
    }

    /// Moves `end` by `delta` from where `found`, the transition as the
    /// drag took hold of it, has it; without it, from where it is, as a key
    /// does. The project a drag's step is given may have the steps
    /// before this one in it, and moving on from those, the end ran away
    /// from the pointer.
    private func resize(_ end: TransitionEdge, of found: ClipTransition? = nil, by delta: CMTime) -> (inout EditingProject) -> Void {
        let key = key, edge = edge, tracks = sceneTracks()
        return { project in
            if let found { project.editClip(key.clipID, in: key.timelineID) { $0.setTransition(found, at: edge) } }
            project.moveTransitionEnd(end, by: delta, ofTransitionAt: edge, of: key.clipID, in: key.timelineID, sceneTracks: tracks)
        }
    }

    /// What a press at `point` takes hold of: the nearest part of the
    /// curve, a new point where it is on the line, or else the playhead.
    private func begin(at point: CGPoint, _ curve: TransitionCurve, _ plot: Plot) -> Press {
        isFocused = true
        let option = NSEvent.modifierFlags.contains(.option)
        var near: (grip: TransitionCurveGrip, at: CGPoint, far: CGFloat)?
        for grip in curve.grips {
            guard let at = curve.place(of: grip).map({ plot.screen($0) }) else { continue }
            let far = hypot(at.x - point.x, at.y - point.y)
            if far <= 11, far < near?.far ?? .infinity { near = (grip, at, far) }
        }
        if let near {
            picked = near.grip
            if option { return .pulling(curve, near.grip, from: near.at) }
            if let end = end(at: near.grip, of: curve),
               let found = hud.project.clipAndLayer(key.clipID, in: key.timelineID)?.clip.transition(at: edge) {
                return .resizing(end, of: found)
            }
            return .moving(curve, near.grip, from: near.at)
        }
        let time = Double(plot.curve(point).x)
        guard (0...1).contains(time), plot.path(of: curve).strokedPath(StrokeStyle(lineWidth: 14)).contains(point) else { return .scrubbing }
        if option { return .straighten(curve.segment(containingTime: time)) }
        var edited = curve
        guard let index = edited.insertPoint(atTime: time) else { return .scrubbing }
        picked = .point(index)
        // Part of the drag it starts, so that the two are one step.
        drag.step(hud, key, change(edited))
        return .moving(edited, .point(index), from: plot.screen(edited.points[index].location))
    }

    private func change(_ curve: TransitionCurve) -> (inout EditingProject) -> Void {
        let key = key, edge = edge
        return { project in
            project.editClip(key.clipID, in: key.timelineID) { clip in
                guard var transition = clip.transition(at: edge) else { return }
                transition.curve = curve
                clip.setTransition(transition, at: edge)
            }
        }
    }

    private func edit(_ curve: TransitionCurve, _ make: (inout TransitionCurve) -> Void) {
        var edited = curve
        make(&edited)
        if edited != curve { hud.onEdit(change(edited)) }
    }

    /// Tab goes along the curve and then on; the arrows move what is
    /// picked by a hundredth, a tenth with Shift, and Return adds a point
    /// after it. On the start or the end they move that end of the
    /// transition by a frame, ten with Shift. With Option they pull a
    /// handle out of the point picked.
    private func handle(_ press: KeyPress, _ curve: TransitionCurve) -> KeyPress.Result {
        let far = press.modifiers.contains(.shift), grips = curve.grips
        if [.tab, .backTab].contains(press.key) {
            guard let next = TabStep.next(after: picked.flatMap { grips.firstIndex(of: $0) }, of: grips.count, back: far || press.key == .backTab) else { return .ignored }
            picked = grips[next]
            return .handled
        }
        if press.key == .return {
            addPoint(to: curve)
            return .handled
        }
        let step: CGFloat = far ? 0.1 : 0.01, pulls = press.modifiers.contains(.option)
        switch press.key {
        case .leftArrow: nudge(CGVector(dx: -step, dy: 0), curve, pulls: pulls)
        case .rightArrow: nudge(CGVector(dx: step, dy: 0), curve, pulls: pulls)
        case .upArrow: nudge(CGVector(dx: 0, dy: step), curve, pulls: pulls)
        case .downArrow: nudge(CGVector(dx: 0, dy: -step), curve, pulls: pulls)
        default: return .ignored
        }
        return .handled
    }

    /// Moves what is picked by a step on the chart, where up shows more of
    /// the clip whichever end it is at. An end of the curve takes that end
    /// of the transition a frame along, or ten for a long step; `pulls`
    /// takes a handle out of a point instead.
    private func nudge(_ step: CGVector, _ curve: TransitionCurve, _ grip: TransitionCurveGrip? = nil, pulls: Bool = false) {
        guard let grip = grip ?? picked else {
            picked = curve.grips.first
            return
        }
        if !pulls, let end = end(at: grip, of: curve) {
            guard step.dx != 0, let frame = hud.project.timeline(id: key.timelineID)?.frameDuration else { return }
            let frames: Int32 = abs(step.dx) >= 0.1 ? 10 : 1
            hud.onEdit(resize(end, by: CMTimeMultiply(frame, multiplier: step.dx < 0 ? -frames : frames)))
            return
        }
        guard curve.points.indices.contains(grip.index) else { return }
        let point = curve.points[grip.index].location
        let pulled = pulls ? curve.pulled(by: grip, toward: CGPoint(x: point.x + step.dx, y: point.y)) : grip
        let from = curve.place(of: pulled) ?? point
        var edited = curve
        edited.move(pulled, to: CGPoint(x: from.x + step.dx, y: from.y + (edge == .leading ? step.dy : -step.dy)))
        guard edited != curve else { return }
        picked = edited.place(of: pulled) == nil ? .point(pulled.index) : pulled
        hud.onEdit(change(edited))
    }

    private func addPoint(to curve: TransitionCurve) {
        var edited = curve
        guard let index = edited.addPoint(after: picked) else {
            NSSound.beep()
            return
        }
        picked = .point(index)
        hud.onEdit(change(edited))
    }

    private func remove(from curve: TransitionCurve) -> Bool {
        guard let picked else { return true }
        var edited = curve
        guard edited.remove(picked) else {
            NSSound.beep()
            return true
        }
        self.picked = .point(min(picked.index, edited.points.count - 1))
        hud.onEdit(change(edited))
        return true
    }

    // MARK: Below the chart

    private func tools(_ curve: TransitionCurve) -> some View {
        let index = picked.map { min($0.index, curve.points.count - 1) }
        let isCorner = index.map { curve.points[$0].inHandle == nil && curve.points[$0].outHandle == nil } ?? false
        return HStack(spacing: Design.Space.step) {
            PanelSegmentedPicker(
                name: "Curve",
                segments: TransitionCurve.Preset.allCases.map { preset in
                    PanelSegment(value: Optional(preset), glyph: Self.glyph(preset, edge), name: "\(preset.name): \(preset.detail)")
                },
                selection: curve.preset
            ) { preset in
                guard let preset else { return }
                picked = nil
                edit(curve) { $0 = TransitionCurve(preset: preset) }
            }
            Text(curve.preset?.name ?? "Custom")
                .foregroundStyle(Design.textSecondary)
                .lineLimit(1)
            EaseTemplateButton(subject: .transition, asksSide: false, isCompact: true) { template, _ in
                picked = nil
                edit(curve) { $0 = TransitionCurve(template) }
            }
            Spacer(minLength: 0)
            PanelTrack {
                PanelSegmentButton(glyph: .symbol("plus"), name: "Add Point", isOn: false, help: "Add a point after the one picked (Return)") { addPoint(to: curve) }
                PanelSegmentButton(
                    glyph: .symbol(isCorner ? "point.topleft.down.to.point.bottomright.curvepath" : "chevron.up"), name: isCorner ? "Make Smooth" : "Make Corner", isOn: false,
                    help: isCorner ? "Ease the curve through the point picked (Option-click it)" : "Make the point picked a sharp corner (Option-click it)"
                ) {
                    if let index { edit(curve) { $0.toggleCorner(index) } }
                }
                .disabled(index == nil)
                PanelSegmentButton(glyph: .symbol(Design.Symbol.remove), name: "Remove Point", isOn: false, help: "Take the point picked off the curve (Delete)") {
                    if let index {
                        picked = .point(index)
                        _ = remove(from: curve)
                    }
                }
                .disabled(index.map { curve.isEnd($0) } ?? true)
            }
        }
        .font(Design.Typeface.label)
        .padding(.horizontal, Design.Space.group)
        .frame(height: Self.toolsHeight)
    }

    /// The curve itself, small.
    private static func glyph(_ preset: TransitionCurve.Preset, _ edge: TransitionEdge) -> PanelGlyph {
        .drawn { context, size, ink in
            context.stroke(TransitionCurveFrame(size: size, edge: edge, inset: 2).path(of: TransitionCurve(preset: preset)), with: .color(ink), lineWidth: 1.5)
        }
    }

    private func element(_ grip: TransitionCurveGrip, of curve: TransitionCurve, _ plot: Plot) -> some View {
        let place = curve.place(of: grip) ?? .zero, at = plot.screen(place)
        let shown = Int(((edge == .leading ? place.y : 1 - place.y) * 100).rounded())
        let isTransitionEnd = end(at: grip, of: curve) != nil
        return Color.clear
            .frame(width: 16, height: 16)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel(Self.name(of: grip, curve))
            .accessibilityValue("\(Int((place.x * 100).rounded()))% through, \(shown)% shown")
            .accessibilityAdjustableAction { direction in
                let step = direction == .increment ? 0.05 : -0.05
                nudge(isTransitionEnd ? CGVector(dx: step, dy: 0) : CGVector(dx: 0, dy: step), curve, grip)
            }
            .accessibilityActions {
                Button("Earlier") { nudge(CGVector(dx: -0.05, dy: 0), curve, grip) }
                Button("Later") { nudge(CGVector(dx: 0.05, dy: 0), curve, grip) }
                if case .point = grip {
                    if grip.index > 0 {
                        Button("Pull a handle toward the start") { nudge(CGVector(dx: -0.3, dy: 0), curve, grip, pulls: true) }
                    }
                    if grip.index < curve.points.count - 1 {
                        Button("Pull a handle toward the end") { nudge(CGVector(dx: 0.3, dy: 0), curve, grip, pulls: true) }
                    }
                }
                Button("Add a point after it") {
                    picked = grip
                    addPoint(to: curve)
                }
                if !curve.isEnd(grip.index) {
                    Button("Remove point") {
                        picked = .point(grip.index)
                        _ = remove(from: curve)
                    }
                }
            }
            .offset(x: at.x - 8, y: at.y - 8)
    }

    private static func name(of grip: TransitionCurveGrip, _ curve: TransitionCurve) -> String {
        let point = grip.index == 0 ? "Start" : grip.index == curve.points.count - 1 ? "End" : "Point \(grip.index)"
        return switch grip {
        case .point: point
        case .handle(_, .incoming): "\(point), handle before"
        case .handle(_, .outgoing): "\(point), handle after"
        }
    }
}
