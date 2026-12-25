import AppKit
import CoreMedia
import SwiftUI

/// Where tones sit on a tone graph: black to reference white across and up.
struct ToneGraphLayout {
    let plot: CGRect

    func x(_ tone: Double) -> CGFloat { plot.minX + CGFloat(tone.clamped(between: 0, and: 1)) * plot.width }
    func y(_ tone: Double) -> CGFloat { plot.maxY - CGFloat(tone.clamped(between: 0, and: 1)) * plot.height }
    func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: self.x(x), y: self.y(y)) }

    func tone(atX x: CGFloat) -> Double { Double((x - plot.minX) / max(plot.width, 1)) }
    func tone(atY y: CGFloat) -> Double { Double((plot.maxY - y) / max(plot.height, 1)) }
}

/// An effect's tone graph (see docs/effects-correction.md, "Tone graphs"),
/// the panel's whole width, above the effect's controls: tones from black
/// to white across, what they become up, over the histogram of the picture
/// that reaches the effect.
///
/// - **Curves** (an effect whose package lists curve controls, Curves):
///   the picked curve bold with its points, the others faint in their
///   colors. Drag a point to move it, or off the graph to delete it; click
///   or drag between the edges where there is none to add one there;
///   double-click a point to delete it. The edges, the first and last
///   points, are the curve's black and white: they move as any point does,
///   and across by the slider under the graph (`ToneCurveEdgeSlider`), but
///   can't be deleted. The picked point's tones are in fields below.
/// - **Handles** (Threshold, Highs & Lows, Solarize): what the kernel does
///   to each tone, measured by drawing it (`ToneResponse`), with the
///   package's handles on it; dragging one sets the controls it names.
///
/// Levels has sliders in place of a line (`LevelsGraph`).
///
/// With a point or handle picked (clicked, or reached with Tab), the arrow
/// keys move it a hundredth of the way (a tenth with Shift), Delete removes
/// a point other than an edge and + adds one in the widest gap; the buttons
/// under the graph add and delete points too. VoiceOver reaches each point
/// and handle as an element of its own with the same actions.
///
/// A drag is held to one side of the project (`ProjectState.hold`), with
/// the graph drawn from its own copy of the effect, and written to the
/// project once, when it ends, as one undo step. Escape during it puts the
/// effect back as it was, a point it added included; a graph that goes
/// away mid-drag ends it there.
struct ToneGraph: View {
    /// The effect the project has; `effect` is the drag's while one is held.
    let committed: Effect
    /// The clip's source time at the playhead, where edits land.
    let time: CMTime
    var isDimmed = false
    /// Of the picture that reaches the effect; nil until it has been read.
    var histogram: ToneHistogram?
    /// Changes one control of the effect.
    let onEdit: (ControlKind, @escaping (inout EffectControl) -> Void) -> Void

    @Environment(\.projectHistory) private var history
    @Environment(ProjectState.self) private var projectState: ProjectState?
    @State private var heldEffect: Effect?
    @State private var stepEdits: [(kind: ControlKind, change: (inout EffectControl) -> Void)] = []
    /// The curve being edited, among the graph's.
    @State private var channel: ControlKind?
    /// The picked point of the curve, or handle, by its index.
    @State private var picked: Int?
    @State private var drag: DragState?
    /// The effect before the drag's gesture began, which Escape puts
    /// back, and the controls the drag has changed.
    @State private var dragOrigin: Effect?
    @State private var touched: Set<ControlKind> = []
    /// Escape during a drag, which cancels it.
    @State private var escape: DragEscape?
    /// Whether Escape cancelled this press's drag (see `ValueDragPress`).
    @State private var press = ValueDragPress()
    /// The effect's measured response, kept while the next is measured.
    @State private var response: [SIMD3<Double>]?
    @FocusState private var isFocused: Bool

    /// How far past the graph a point is dragged to delete it.
    private static let offReach: CGFloat = 30

    /// A hundredth of the tones per arrow key press.
    private static let nudge = 0.01

    /// The keys it takes while it has the keyboard, which the panels'
    /// shortcuts leave to it (`claimsKeys`).
    private static let keys: Set<KeyEquivalent> = [.leftArrow, .rightArrow, .upArrow, .downArrow, .tab, .backTab, .delete, .deleteForward, "+", "="]

    private struct DragState {
        var index: Int
        /// The effect as the drag found it, which each step starts from.
        var start: Effect
        /// Where the dragged point or handle was, in tones.
        var from: (x: Double, y: Double)
        /// It is off the graph: the point is gone, until it comes back.
        var isOff = false
    }

    private struct ResponseRequest: Equatable {
        var effect: Effect
        var time: CMTime
    }

    init(effect: Effect, time: CMTime, isDimmed: Bool = false, histogram: ToneHistogram? = nil, onEdit: @escaping (ControlKind, @escaping (inout EffectControl) -> Void) -> Void) {
        committed = effect
        self.time = time
        self.isDimmed = isDimmed
        self.histogram = histogram
        self.onEdit = onEdit
    }

    private var effect: Effect { heldEffect ?? committed }
    private var package: EffectPackage? { effect.kind.definition.package }
    private var graph: EffectPackage.Graph? { package?.graph }

    /// The graph's curves the effect still has (a deleted one is gone).
    private var curves: [ControlKind] { (graph?.curves ?? []).filter { effect.control($0) != nil } }
    private var editedCurve: ControlKind? { channel.flatMap { curves.contains($0) ? $0 : nil } ?? curves.first }
    private var handles: [EffectPackage.Graph.Handle] { graph?.handles ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.close) {
            if curves.count > 1 { curvePicker }
            FullWidthLayout(ratio: 0.8, heights: 180...340) {
                GeometryReader { proxy in graph(ToneGraphLayout(plot: plot(in: proxy.size)), size: proxy.size) }
            }
            .background(Design.Surface.well.color)
            .focusable()
            .focusEffectDisabled()
            .focused($isFocused)
            .claimsKeys(Self.keys, while: $isFocused)
            .onKeyPress(keys: Self.keys.subtracting([.delete, .deleteForward])) { press in
                handle(press.key, modifiers: press.modifiers) ? .handled : .ignored
            }
            .onDeleteKey(while: isFocused) {
                guard let picked, editedCurve != nil else { return false }
                removePoint(picked)
                return true
            }
            footer
        }
        .task(id: ResponseRequest(effect: effect, time: time)) { await measure() }
        // Gone mid-drag (its effect deleted or the clip let go of by a key):
        // the drag ends here, or the project stays held.
        .onDisappear(perform: endDrag)
        .opacity(isDimmed ? 0.55 : 1)
    }

    /// Inset so a point at a corner is drawn whole, and above a curve's
    /// edge slider.
    private func plot(in size: CGSize) -> CGRect {
        let band = editedCurve == nil ? 0 : ToneCurveEdgeSlider.height + 4
        return CGRect(x: 8, y: 8, width: max(size.width - 16, 10), height: max(size.height - 16 - band, 10))
    }

    private func graph(_ layout: ToneGraphLayout, size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in draw(in: &context, layout: layout) }
                .contentShape(Rectangle())
                .gesture(dragGesture(layout))
                .onTapGesture(count: 2, coordinateSpace: .local) { location in
                    guard let index = self.index(near: location, layout: layout) else { return }
                    removePoint(index)
                }
                .onTapGesture(count: 1, coordinateSpace: .local) { location in tap(at: location, layout: layout) }
                .accessibilityHidden(true)
            ForEach(Array(nodePlaces(layout).enumerated()), id: \.offset) { index, place in
                accessibleNode(index, at: place)
            }
            if let kind = editedCurve {
                edgeSlider(kind, layout: layout)
                    .frame(width: size.width, height: ToneCurveEdgeSlider.height)
                    .offset(y: layout.plot.maxY + 4)
            }
        }
    }

    private var curvePicker: some View {
        PanelSegmentedPicker(
            name: "Curve",
            segments: curves.map { kind in
                // A dot on one that changes something, faint on the graph
                // while another is picked.
                let isSet = effect.control(kind).map { $0.enabled && ($0.isAnimated || !$0.curve(at: time).isIdentity) } ?? false
                return PanelSegment(value: kind, glyph: .text(kind.name + (isSet ? " \u{2022}" : "")), name: kind.name + (isSet ? ", changed" : ""))
            },
            selection: editedCurve ?? curves[0], fills: true
        ) { kind in
            channel = kind
            picked = nil
        }
    }

    /// The picked point's tones, to type, and the point buttons.
    private var footer: some View {
        HStack(spacing: Design.Space.step) {
            if let picked, places().indices.contains(picked), editedCurve != nil {
                let place = places()[picked]
                toneField("Input", place.x) { set(picked, in: effect, to: $0, place.y) }
                toneField("Output", place.y) { set(picked, in: effect, to: place.x, $0) }
            } else {
                Text(pickedDescription)
                    .font(Design.Typeface.micro)
                    .foregroundStyle(Design.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let kind = editedCurve {
                Button { addPoint(to: kind) } label: { Image(systemName: "plus") }
                    .help("Add a point to the \(kind.name) curve in its widest gap (+)")
                    .accessibilityLabel("Add Point")
                Button { if let picked { removePoint(picked) } } label: { Image(systemName: "minus") }
                    .disabled(!(picked.map(curve(kind).canRemove) ?? false))
                    .help("Delete the picked point (Delete), as dragging it off the graph does; the first and last stay")
                    .accessibilityLabel("Delete Point")
                Button {
                    picked = nil
                    onEdit(kind) { $0 = EffectControl(id: $0.id, kind: kind) }
                } label: { Image(systemName: "arrow.counterclockwise") }
                    .disabled(curve(kind).isIdentity && effect.control(kind)?.isAnimated != true)
                    .help("Make the \(kind.name) curve straight again")
                    .accessibilityLabel("Reset \(kind.name)")
            }
        }
        .buttonStyle(.icon)
        .frame(minHeight: 22)
    }

    private func toneField(_ name: String, _ tone: Double, _ change: @escaping (Double) -> Void) -> some View {
        HStack(spacing: Design.Space.tight) {
            Text(name)
                .font(Design.Typeface.micro)
                .foregroundStyle(Design.textTertiary)
                .decorative()
            NumericField(value: tone * 100, unit: "%", dragStep: 0.5, dragRange: 0...100, accessibilityName: "Point \(name)") { change($0 / 100) }
        }
    }

    // MARK: Reading

    private func curve(_ kind: ControlKind) -> ToneCurve {
        effect.control(kind).map { $0.curve(at: time) } ?? .identity
    }

    /// Where each point of the edited curve, or each handle, is in tones.
    private func places() -> [(x: Double, y: Double)] { placesIn(effect) }

    private func nodePlaces(_ layout: ToneGraphLayout) -> [CGPoint] {
        places().map { layout.point($0.x, $0.y) }
    }

    /// The point or handle nearest `location`, within reach of a click.
    private func index(near location: CGPoint, layout: ToneGraphLayout) -> Int? {
        let reach: CGFloat = 9
        return nodePlaces(layout).enumerated()
            .map { ($0.offset, hypot($0.element.x - location.x, $0.element.y - location.y)) }
            .filter { $0.1 <= reach }
            .min { $0.1 < $1.1 }?.0
    }

    private func percent(_ tone: Double) -> String { NumericExpression.format(tone * 100, maxFractionDigits: 1) + "%" }

    private var pickedDescription: String {
        let places = places()
        guard let picked, places.indices.contains(picked) else {
            if editedCurve != nil { return "Click the curve to add a point" }
            return handles.map(\.name).joined(separator: ", ")
        }
        let place = places[picked]
        guard handles.indices.contains(picked) else { return "" }
        return "\(handles[picked].name): \(percent(place.x)) → \(percent(place.y))"
    }

    private func measure() async {
        guard graph?.showsResponse == true else { return }
        let effect = effect, time = time
        let measured = await Task.detached(priority: .userInitiated) { ToneResponse.measure(effect, at: time) }.value
        guard !Task.isCancelled else { return }
        response = measured
    }

    // MARK: Editing

    /// An edit a drag makes: to the project, and while the drag is held to
    /// the copy of the effect the graph draws.
    private func dragEdit(_ kind: ControlKind, _ change: @escaping (inout EffectControl) -> Void) {
        if dragOrigin != nil { touched.insert(kind) }
        if heldEffect != nil {
            heldEffect = heldEffect?.changing(kind, change)
            stepEdits.append((kind, change))
        }
        onEdit(kind, change)
    }

    /// A click on a point picks it; anywhere else on a curve adds a point
    /// there.
    private func tap(at location: CGPoint, layout: ToneGraphLayout) {
        isFocused = true
        if let index = index(near: location, layout: layout) {
            picked = index
            return
        }
        guard let kind = editedCurve else {
            picked = nil
            return
        }
        let x = layout.tone(atX: location.x), y = layout.tone(atY: location.y)
        guard let index = curve(kind).insertionIndex(atX: x) else { return }
        let time = time
        onEdit(kind) { control in
            control.enabled = true
            control.insertCurvePoint(atX: x, at: time)
            control.setCurve(control.curve(at: time).moving(index, toX: x, y: y), at: time)
        }
        picked = index
    }

    private func dragGesture(_ layout: ToneGraphLayout) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .local)
            .onChanged { value in
                if drag == nil, !press.mayBegin || !beginDrag(at: value.startLocation, layout: layout) { return }
                let shift = NSEvent.modifierFlags.contains(.shift)
                var dx = Double(value.translation.width / max(layout.plot.width, 1))
                var dy = Double(-value.translation.height / max(layout.plot.height, 1))
                // ⇧ keeps a drag to one axis.
                if shift { if abs(dx) > abs(dy) { dy = 0 } else { dx = 0 } }
                let isOff = !layout.plot.insetBy(dx: -Self.offReach, dy: -Self.offReach).contains(value.location)
                dragStep(dx, dy, isOff: isOff)
            }
            .onEnded { _ in
                press.release()
                endDrag()
            }
    }

    /// The slider under the plot that moves the edited curve's edges.
    private func edgeSlider(_ kind: ControlKind, layout: ToneGraphLayout) -> some View {
        let points = curve(kind).points
        let last = points.count - 1
        func index(_ edge: ToneCurveEdgeSlider.Edge) -> Int { edge == .left ? 0 : last }
        return ToneCurveEdgeSlider(
            left: points[0].x, right: points[last].x, layout: layout,
            tint: kind.curveTint.color.opacity(effect.control(kind)?.enabled ?? false ? 1 : 0.5),
            picked: picked == 0 ? .left : picked == last ? .right : nil,
            isFocused: isFocused,
            onDrag: { edge, dx in
                if drag == nil {
                    guard press.mayBegin else { return }
                    beginGesture()
                    guard beginDrag(of: index(edge)) else { return endDrag() }
                }
                dragStep(dx, 0)
            },
            onDragEnded: {
                press.release()
                endDrag()
            },
            onNudge: { edge, dx in nudge(index(edge), dx: dx) },
            name: "\(kind.name) curve"
        )
    }

    /// The drag moved by (`dx`, `dy`) tones since it began, off the graph
    /// or not.
    private func dragStep(_ dx: Double, _ dy: Double, isOff: Bool = false) {
        guard var drag else { return }
        drag.isOff = isOff && editedCurve.map { (drag.start.control($0)?.curve(at: time) ?? .identity).canRemove(drag.index) } ?? false
        self.drag = drag
        picked = drag.isOff ? nil : drag.index
        if let projectState {
            stepEdits = []
            projectState.hold { move(drag, by: dx, dy) }
        } else {
            move(drag, by: dx, dy)
        }
    }

    /// Starts the drag's undo gesture, before anything it changes, and
    /// listens for Escape.
    private func beginGesture() {
        history?.beginGesture()
        dragOrigin = effect
        touched = []
        escape = DragEscape { cancelDrag() }
    }

    /// The drag let go: its last step goes to the project, as one undo.
    private func endDrag() {
        guard dragOrigin != nil else { return }
        let edits = stepEdits
        escape?.end()
        escape = nil
        projectState?.endHold()
        heldEffect = nil
        stepEdits = []
        drag = nil
        dragOrigin = nil
        touched = []
        // The drag's last step goes to the project once; a drag let go
        // (see `ProjectState.letGo`) has written it already.
        for edit in edits { onEdit(edit.kind, edit.change) }
        Task { @MainActor in history?.endGesture() }
    }

    /// Escape during the drag: every control it changed goes back as it
    /// was, a point it added included, and the rest of the press drags
    /// nothing.
    private func cancelDrag() {
        guard let origin = dragOrigin else { return }
        let kinds = touched
        escape?.end()
        escape = nil
        press.cancel()
        projectState?.endHold()
        heldEffect = nil
        stepEdits = []
        drag = nil
        dragOrigin = nil
        touched = []
        // A drag let go has written to the project, and a point added has
        // always.
        for kind in kinds {
            guard let control = origin.control(kind) else { continue }
            onEdit(kind) { $0 = control }
        }
        Task { @MainActor in history?.endGesture() }
    }

    /// Starts dragging the point or handle under `location`; on a curve
    /// with none there, a point added there first, as a change of its own.
    private func beginDrag(at location: CGPoint, layout: ToneGraphLayout) -> Bool {
        var index = self.index(near: location, layout: layout)
        if index == nil, let kind = editedCurve {
            let x = layout.tone(atX: location.x)
            guard let at = curve(kind).insertionIndex(atX: x) else { return false }
            beginGesture()
            touched.insert(kind)
            let time = time
            onEdit(kind) { control in
                control.enabled = true
                control.insertCurvePoint(atX: x, at: time)
            }
            heldEffect = committed.changing(kind) { control in
                control.enabled = true
                control.insertCurvePoint(atX: x, at: time)
            }
            index = at
        } else if index != nil {
            beginGesture()
        }
        guard let index else { return false }
        guard beginDrag(of: index) else {
            endDrag()
            return false
        }
        return true
    }

    /// Starts dragging point or handle `index`, from the effect with any
    /// point just added, which the project may not show yet.
    private func beginDrag(of index: Int) -> Bool {
        let start = heldEffect ?? effect
        heldEffect = projectState == nil ? nil : start
        let places = placesIn(start)
        guard places.indices.contains(index) else { return false }
        drag = DragState(index: index, start: start, from: places[index])
        picked = index
        isFocused = true
        projectState?.beginHold()
        return true
    }

    /// Where each point of the edited curve, or each handle, is in tones,
    /// in `effect`.
    private func placesIn(_ effect: Effect) -> [(x: Double, y: Double)] {
        if let kind = editedCurve {
            return (effect.control(kind).map { $0.curve(at: time) } ?? .identity).points.map { ($0.x, $0.y) }
        }
        guard let package else { return [] }
        return handles.map { $0.place(in: effect, of: package, at: time) }
    }

    /// Sets the dragged point or handle from where the drag has taken it.
    private func move(_ drag: DragState, by dx: Double, _ dy: Double) {
        if drag.isOff, let kind = editedCurve, let control = drag.start.control(kind) {
            dragEdit(kind) {
                $0 = control
                $0.enabled = true
                $0.removeCurvePoint(drag.index)
            }
            return
        }
        set(drag.index, in: drag.start, to: drag.from.x + dx, drag.from.y + dy)
    }

    /// Point or handle `index` of `start` moved to tones (`x`, `y`).
    private func set(_ index: Int, in start: Effect, to x: Double, _ y: Double) {
        let time = time
        let x = x.clamped(between: 0, and: 1), y = y.clamped(between: 0, and: 1)
        if let kind = editedCurve {
            guard let from = start.control(kind) else { return }
            let curve = from.curve(at: time)
            guard curve.points.indices.contains(index) else { return }
            let moved = curve.moving(index, toX: x, y: y)
            dragEdit(kind) { control in
                // From what it was, whose keyframes have the point too when
                // the drag has been off the graph and back.
                control = from
                control.enabled = true
                control.setCurve(moved, at: time)
            }
            return
        }
        guard let package, handles.indices.contains(index) else { return }
        for (kind, value) in handles[index].settings(draggedTo: x, y, in: start, of: package, at: time) {
            dragEdit(kind) { control in
                control.enabled = true
                control.setComponent(0, to: value, at: time)
            }
        }
    }

    /// Point or handle `index` moved by a nudge, as one edit.
    private func nudge(_ index: Int, dx: Double = 0, dy: Double = 0) {
        let places = places()
        guard places.indices.contains(index) else { return }
        set(index, in: effect, to: places[index].x + dx, places[index].y + dy)
    }

    private func addPoint(to kind: ControlKind) {
        let x = curve(kind).widestGapMiddle
        let index = curve(kind).insertionIndex(atX: x)
        let time = time
        onEdit(kind) { control in
            control.enabled = true
            control.insertCurvePoint(atX: x, at: time)
        }
        picked = index
    }

    private func removePoint(_ index: Int) {
        guard let kind = editedCurve, curve(kind).canRemove(index) else { return }
        onEdit(kind) { $0.removeCurvePoint(index) }
        picked = nil
    }

    private func handle(_ key: KeyEquivalent, modifiers: EventModifiers) -> Bool {
        let count = places().count
        let step = modifiers.contains(.shift) ? Self.nudge * 10 : Self.nudge
        switch key {
        case .tab, .backTab:
            guard let next = TabStep.next(after: picked, of: count, back: key == .backTab || modifiers.contains(.shift)) else {
                // Past the last (or before the first): on to the next view.
                picked = nil
                return false
            }
            picked = next
        case "+", "=":
            guard let kind = editedCurve else { return false }
            addPoint(to: kind)
        default:
            guard let picked, picked < count else { return false }
            switch key {
            case .leftArrow: nudge(picked, dx: -step)
            case .rightArrow: nudge(picked, dx: step)
            case .upArrow: nudge(picked, dy: step)
            case .downArrow: nudge(picked, dy: -step)
            default: return false
            }
        }
        return true
    }

    // MARK: Accessibility

    /// An element over a point or handle, for VoiceOver: adjusting it moves
    /// it up or down (a handle that only moves across, across), and actions
    /// move it the other ways and delete a point.
    @ViewBuilder
    private func accessibleNode(_ index: Int, at place: CGPoint) -> some View {
        let places = places()
        if places.indices.contains(index) {
            let isCurve = editedCurve != nil
            let handle = isCurve ? nil : handles[index]
            let edge = index == 0 ? "left edge" : index == places.count - 1 ? "right edge" : "point \(index + 1) of \(places.count)"
            let name = handle?.name ?? "\(editedCurve?.name ?? "") curve \(edge)"
            let upAndDown = handle?.movesUp ?? true
            let across = handle?.movesAcross ?? true
            Color.clear
                .frame(width: 14, height: 14)
                .position(place)
                .allowsHitTesting(false)
                .accessibilityElement()
                .accessibilityLabel(name)
                .accessibilityValue("in \(percent(places[index].x)), out \(percent(places[index].y))")
                .accessibilityAdjustableAction { direction in
                    let step = direction == .increment ? Self.nudge : -Self.nudge
                    if upAndDown { nudge(index, dy: step) } else { nudge(index, dx: step) }
                }
                .accessibilityActions {
                    if across && upAndDown {
                        Button("Move left") { nudge(index, dx: -Self.nudge) }
                        Button("Move right") { nudge(index, dx: Self.nudge) }
                    }
                    if let kind = editedCurve, curve(kind).canRemove(index) {
                        Button("Delete point") { removePoint(index) }
                    }
                }
        }
    }

    // MARK: Drawing

    /// The histogram of what reaches the edited curve: for a channel's,
    /// after the curve of them all.
    private var reaching: (histogram: ToneHistogram, tint: CurveTint)? {
        guard let histogram else { return nil }
        guard let kind = editedCurve, kind.curveTint != .white else { return (histogram, .white) }
        guard let all = curves.first(where: { $0.curveTint == .white }).map(curve), !all.isIdentity else { return (histogram, kind.curveTint) }
        return (histogram.mapped { all.value(at: $0) }, kind.curveTint)
    }

    private func draw(in context: inout GraphicsContext, layout: ToneGraphLayout) {
        let plot = layout.plot
        if let reaching {
            context.fill(reaching.histogram.shape(of: reaching.tint, in: plot), with: .color(reaching.tint.color.opacity(0.2)))
        }
        let grid = Color.white.opacity(0.08)
        for quarter in 1...3 {
            let at = CGFloat(quarter) / 4
            context.fill(Path(CGRect(x: plot.minX + at * plot.width, y: plot.minY, width: 0.5, height: plot.height)), with: .color(grid))
            context.fill(Path(CGRect(x: plot.minX, y: plot.minY + at * plot.height, width: plot.width, height: 0.5)), with: .color(grid))
        }
        context.stroke(Path(plot), with: .color(grid), lineWidth: 1)
        var diagonal = Path()
        diagonal.move(to: layout.point(0, 0))
        diagonal.addLine(to: layout.point(1, 1))
        context.stroke(diagonal, with: .color(Color.white.opacity(0.14)), lineWidth: 1)

        var plotted = context
        plotted.clip(to: Path(plot))
        func line(_ tones: [Double]) -> Path {
            Path { path in
                for (i, tone) in tones.enumerated() {
                    let point = layout.point(Double(i) / Double(max(tones.count - 1, 1)), tone)
                    if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
            }
        }

        if let response, graph?.showsResponse == true {
            let channels = [response.map(\.x), response.map(\.y), response.map(\.z)]
            let gray = zip(channels[0], channels[1]).allSatisfy { abs($0 - $1) < 0.002 }
                && zip(channels[1], channels[2]).allSatisfy { abs($0 - $1) < 0.002 }
            if gray {
                plotted.stroke(line(channels[1]), with: .color(Design.textPrimary), lineWidth: 2)
            } else {
                for (tones, tint) in zip(channels, [CurveTint.red, .green, .blue]) {
                    plotted.stroke(line(tones), with: .color(tint.color), lineWidth: 1.5)
                }
            }
        }

        let steps = max(Int(plot.width / 2), 64)
        let xs = (0...steps).map { Double($0) / Double(steps) }
        for kind in curves where kind != editedCurve {
            let isOn = effect.control(kind)?.enabled ?? false
            plotted.stroke(line(curve(kind).sample(xs)), with: .color(kind.curveTint.color.opacity(isOn ? 0.45 : 0.2)), lineWidth: 1)
        }
        if let kind = editedCurve {
            let isOn = effect.control(kind)?.enabled ?? false
            plotted.stroke(line(curve(kind).sample(xs)), with: .color(kind.curveTint.color.opacity(isOn ? 1 : 0.5)), lineWidth: 2)
        }

        let tint = editedCurve.map { $0.curveTint.color } ?? Design.accent
        for (index, center) in nodePlaces(layout).enumerated() {
            let dot = Path(ellipseIn: CGRect(x: center.x - 4.5, y: center.y - 4.5, width: 9, height: 9))
            context.fill(dot, with: .color(tint))
            context.stroke(dot, with: .color(Color.black.opacity(0.6)), lineWidth: 1)
            if index == picked {
                context.stroke(Path(ellipseIn: CGRect(x: center.x - 7.5, y: center.y - 7.5, width: 15, height: 15)),
                               with: .color(isFocused ? Design.accent : Design.textSecondary), lineWidth: 1.5)
            }
        }
    }
}
