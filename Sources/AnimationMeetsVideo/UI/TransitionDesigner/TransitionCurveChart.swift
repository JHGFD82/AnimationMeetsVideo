import AppKit
import CoreMedia
import SwiftUI

/// A transition's curve, large, along its own stretch of the timeline
/// (`DesignerTimeRail`): across is time, with some of the timeline shown on
/// either side of the transition, and up is how much of the clip shows, so
/// that of a way out falls, as its wedge does on the
/// timeline (`TransitionWedge`). Its points and handles are dragged, a press
/// on the line adds a point, and a press beside it moves the playhead
/// there. Below it, the ready-made curves and what is done to the point
/// picked.
struct TransitionCurveChart: View {
    let hud: KeyframeGraphHUDs
    let key: KeyframeDesignerKey
    let edge: TransitionEdge

    @State private var drag = DesignerDrag()
    @State private var press: Press?
    @State private var picked: TransitionCurveGrip?
    @FocusState private var isFocused: Bool

    /// What a press on the chart is doing.
    private enum Press {
        /// Moving part of the curve, from where it was on the chart.
        case moving(TransitionCurve, TransitionCurveGrip, from: CGPoint)
        /// Option-clicking a point, or the line's stretch after one.
        case corner(Int), straighten(Int)
        case scrubbing
    }

    private static let keys: Set<KeyEquivalent> = [
        .leftArrow, .rightArrow, .upArrow, .downArrow, .tab, .backTab, .return, .delete, .deleteForward,
    ]
    /// Over and under the curve, under the ruler and the loop bar.
    private nonisolated static let insets = (top: CGFloat(22), bottom: CGFloat(26))
    /// The height of the row under the chart.
    static let toolsHeight: CGFloat = 34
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

    /// Where a loop region may be drawn: over what shows of the timeline.
    private static func loopLimits(of span: TransitionSpan, in timeline: Timeline) -> CMTimeRange {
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
                    hud: hud, timeline: timeline, window: Self.window(of: span), limits: Self.loopLimits(of: span, in: timeline), markedClips: [key.clipID]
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
        .help("How much of the clip shows, from the transition\u{2019}s start to its end. Drag the points and handles, click the line to add a point, and Option-click a point for a corner.")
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
                switch press {
                case .moving(let found, let grip, let from):
                    // A click leaves it where it is.
                    guard drag.isActive || hypot(value.translation.width, value.translation.height) >= 2 else { return }
                    var to = plot.curve(CGPoint(x: from.x + value.translation.width, y: from.y + value.translation.height))
                    let pulled = found.pulled(by: grip)
                    if case .handle(let index, _) = pulled, !NSEvent.modifierFlags.contains(.command) {
                        // Level with its point, where the curve is still.
                        let level = found.points[index].location.y
                        if abs(plot.screen(CGPoint(x: 0, y: to.y)).y - plot.screen(CGPoint(x: 0, y: level)).y) < 5 { to.y = level }
                    }
                    var edited = found
                    edited.move(pulled, to: to)
                    picked = edited.place(of: pulled) == nil ? .point(pulled.index) : pulled
                    drag.step(hud, key, change(edited))
                case .scrubbing:
                    hud.onSeek(DesignerRuler.time(atX: value.location.x, in: viewport, of: timeline))
                case .corner, .straighten, nil:
                    break
                }
            }
            .onEnded { value in
                let clicked = hypot(value.translation.width, value.translation.height) < 4
                switch press {
                case .corner(let index) where clicked: edit(curve) { $0.toggleCorner(index) }
                case .straighten(let index) where clicked: edit(curve) { $0.straightenSegment(index) }
                default: break
                }
                press = nil
                drag.end(hud)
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
            return option ? .corner(near.grip.index) : .moving(curve, near.grip, from: near.at)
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
    /// after it.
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
        let step: CGFloat = far ? 0.1 : 0.01
        switch press.key {
        case .leftArrow: nudge(CGVector(dx: -step, dy: 0), curve)
        case .rightArrow: nudge(CGVector(dx: step, dy: 0), curve)
        case .upArrow: nudge(CGVector(dx: 0, dy: step), curve)
        case .downArrow: nudge(CGVector(dx: 0, dy: -step), curve)
        default: return .ignored
        }
        return .handled
    }

    /// Moves what is picked by a step on the chart, where up shows more of
    /// the clip whichever end it is at.
    private func nudge(_ step: CGVector, _ curve: TransitionCurve, _ grip: TransitionCurveGrip? = nil) {
        guard let grip = grip ?? picked else {
            picked = curve.grips.first
            return
        }
        let pulled = curve.pulled(by: grip), from = curve.place(of: pulled) ?? curve.points[pulled.index].location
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
        return Color.clear
            .frame(width: 16, height: 16)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel(Self.name(of: grip, curve))
            .accessibilityValue("\(Int((place.x * 100).rounded()))% through, \(shown)% shown")
            .accessibilityAdjustableAction { nudge(CGVector(dx: 0, dy: $0 == .increment ? 0.05 : -0.05), curve, grip) }
            .accessibilityActions {
                Button("Earlier") { nudge(CGVector(dx: -0.05, dy: 0), curve, grip) }
                Button("Later") { nudge(CGVector(dx: 0.05, dy: 0), curve, grip) }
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
