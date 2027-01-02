import AppKit
import CoreMedia
import SwiftUI

/// The pen on the viewer's canvas (see docs/pen-tool.md), in place of the
/// handles while it is picked. It draws the path it works on whatever Show
/// Handles says, and only where handles could show: the viewer paused on
/// the timeline's picture. Playing or skimming, it takes no presses and
/// draws nothing; the pen stays picked.
///
/// Each press runs as every drag on the canvas does: nothing is a drag
/// until the pointer has moved 3 points; each step is worked out from the
/// project as it was when the press began (`PenTool.step`) and held to one
/// side of it (`ProjectState.hold`); Shift and Option are read as they
/// change; Escape puts the press back; letting go writes it as one undo
/// step, named for what it did. So undo goes back one point.
///
/// Command makes the pen the arrow for as long as it is held, on the
/// path's points and tangents. Space going down during a point's drag
/// moves that point; with the button up it is the canvas's, which plays,
/// or held over the picture is the hand (`ViewerCanvas`).
struct PenOverlay: View {
    let source: ViewerHandlesSource
    let mapping: ViewerMapping
    /// The parked playhead, in the timeline's time.
    let time: CMTime
    let playback: PlaybackModel
    let showsOtherPicture: Bool

    @AppStorage(Preferences.viewerGuides) private var showsGuides = true
    @AppStorage(Preferences.snapping) private var snapping = true
    @AppStorage(Preferences.penColor) private var penColor = Preferences.defaultPenColor
    @Environment(ProjectState.self) private var projectState: ProjectState?
    @Environment(\.projectHistory) private var history
    @Environment(ActivePanel.self) private var activePanel: ActivePanel?
    @State private var book = PenPressBook()
    /// Where the pointer rests, in view points, for the next stretch's
    /// preview and the pointer's badge.
    @State private var pointer: CGPoint?
    /// Command is held: the pen is the arrow.
    @State private var commandDown = false
    /// A refusal's words, shown a moment in the well.
    @State private var notice: String?
    /// The end of a match's line being dragged: whose, where it is in view
    /// points, and the point of the keyframe before it would be let go on.
    @State private var matchDrag: MatchDrag?
    /// Whether the pointer is over the pen's canvas, asked as a key is
    /// pressed: hovering is only told of as the pointer moves.
    @State private var place = PointerPlace()
    @FocusState private var isFocused: Bool

    private struct MatchDrag: Equatable {
        var index: Int
        var place: CGPoint
        var target: Int?
    }

    /// The keys the pen takes while it has the keyboard.
    private var keys: Set<KeyEquivalent> { source.state.showsMatches ? Self.keys.union(["[", "]"]) : Self.keys }
    private static let keys: Set<KeyEquivalent> = [.return, .escape, .delete, .tab, .leftArrow, .rightArrow, .upArrow, .downArrow]
    private static let coordinates = "pen"
    /// How far the pointer moves before a press becomes a drag, in points.
    private static let slop = 3.0

    var body: some View {
        let live = isLive
        let shown = live ? current() : nil
        ZStack(alignment: .topLeading) {
            if live {
                Canvas { context, _ in
                    draw(shown, in: &context)
                    SnapMarkDrawing.draw(source.state.snapMarks, through: mapping, in: &context)
                }
                    .decorative()
                chips(shown)
                if let shown { accessibilityElements(shown) }
            }
        }
        .frame(width: mapping.wellSize.width, height: mapping.wellSize.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .coordinateSpace(name: Self.coordinates)
        .allowsHitTesting(live)
        .viewerPress(in: .named(Self.coordinates), onChanged: { pressChanged($0) }, onEnded: { _ in pressEnded() }, onCancelled: { pressEnded() })
        .onContinuousHover { phase in hover(phase) }
        .focusable(live)
        .focusEffectDisabled()
        .focused($isFocused)
        .claimsKeys(keys, while: $isFocused)
        .onKeyPress(keys: keys) { press in key(press) }
        .background(KeyHoldMonitor(keyCode: 49, isActive: true, onDown: { spaceWentDown() }, onUp: { spaceCameUp() }))
        .background(FlagsMonitor { flags in flagsChanged(flags) })
        .background(KeyPressMonitor { selectAllKey($0) })
        .background(PointerPlaceView(place: place))
        .onAppear { source.effectsState.isPenOverPicture = { [place] in place.isPointerOver } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Pen")
        .accessibilityHint(isDrawing
            ? "Drawing a path. Return ends it, Escape cancels it."
            : "Add Point places a point at the middle of the frame, which the arrows then move; Return ends the path, Escape cancels it.")
        .accessibilityHidden(!live)
        .accessibilityActions {
            if isDrawing {
                Button("End Path") { endDraw() }
                Button("Cancel Path") { cancelDraw() }
                if let shown = live ? shown : nil, !edgeImages(shown.located).isEmpty {
                    Button("Add Matching Point on the Other Edge") { placeEdgeImage() }
                }
            }
            Button("Add Point") { addPointAfterPicked() }
            Button("Pick All Points") { pickAllPoints() }
            if source.state.pen.mode == .mask { Button("Snap Mask to Lines") { source.state.snapRequest = .shown } }
        }
        .onChange(of: mapping) { _, _ in pictureMoved() }
        .onChange(of: live) { _, isLive in
            if !isLive {
                finishPress()
                isFocused = false
            }
        }
        .task(id: picturesToMeasure) { await source.state.measure(picturesToMeasure, in: project) }
        .onDisappear {
            if matchDrag != nil { source.state.isPenPressed = false }
            finishPress()
            source.state.snapMarks = []
            source.effectsState.isPenOverPicture = { false }
            NSCursor.arrow.set()
        }
        // The chip saying a Path or Path Mask waits for its path is read
        // once as it appears.
        .onChange(of: live ? waitingText(shown) ?? unmatchedText(shown) : nil) { _, text in
            if let text { AccessibilityNotification.Announcement(text).post() }
        }
    }

    // MARK: What shows

    private var project: EditingProject { source.project.wrappedValue }

    /// The project as drawn: with the press so far while one is held.
    private var drawnProject: EditingProject { projectState?.held ?? project }

    /// Paused on the timeline's picture, where handles could show.
    private var isLive: Bool {
        !playback.isPlaying && playback.skimTime == nil && !playback.isTapeScrubbing && !showsOtherPicture
            && project.timeline(id: source.timelineID) != nil
    }

    private var setting: PenTool.Setting {
        PenTool.Setting(
            timelineID: source.timelineID, time: time, selection: source.selection,
            selectedEffectID: source.effectsState.selectedEffectID, shownUpTo: source.effectsState.showUpTo?.effectID,
            locked: projectState?.lockedClipIDs ?? [], designedMask: source.designedMask, followed: source.design?.gauge.followedCell(of: source.timelineID),
            leastSeconds: source.state.newObjects?.leastSeconds ?? 0,
            currentLayerID: source.state.newObjects?.currentLayerID
        )
    }

    /// The layers' pictures at the playhead, whose edges a point can catch
    /// on.
    private var picturesToMeasure: Set<ShownPicture> {
        guard snapping, isLive, let timeline = project.timeline(id: source.timelineID) else { return [] }
        return Set(ViewerSnapTargets.shownClips(in: timeline, at: time).compactMap { ShownPicture($0.clip) })
    }

    private var isDrawing: Bool { PenTool.isDrawing(penState, in: drawnProject, setting) }

    /// What the pen works on, from the press under way on: a path it starts
    /// shows as its first point's handles are pulled.
    private var penState: PenState { book.outcome?.state ?? source.state.pen }

    /// The path the pen works on, as drawn.
    private func current() -> (target: PenTarget, located: PathHandles.Located)? {
        PenTool.current(penState, in: drawnProject, setting)
    }

    private var picked: Int? {
        if let outcome = book.outcome { return outcome.picked }
        return PathHandles.Part(source.state.picked)?.vertex
    }

    /// In a pattern, the images on the cell's other edges of the points drawn
    /// on one, for the next point to be placed on.
    private func edgeImages(_ located: PathHandles.Located) -> [PatternPlane.EdgeImage] {
        guard snapping, isDrawing, let design = source.design, design.view != .pattern, let plane = source.plane(in: drawnProject, at: time) else { return [] }
        return plane.edgeImages(of: located.path, toFrame: located.toFrame)
            + plane.otherEdgeImages(besides: located.effect.id, located.path, toFrame: located.toFrame)
    }

    // MARK: Drawing

    private func draw(_ shown: (target: PenTarget, located: PathHandles.Located)?, in context: inout GraphicsContext) {
        guard let shown else { return }
        let located = shown.located, path = located.path
        let color = PathDrawing.color(penColor)
        func view(_ point: CGPoint) -> CGPoint { mapping.toView(located.frame(point)) }
        func outline(_ path: FreePath) -> Path {
            var line = Path()
            line.move(to: view(path.vertices[0].point))
            for index in 0..<path.segmentCount {
                let (_, c1, c2, p3) = path.segment(index)
                if path.isStraight(index) {
                    line.addLine(to: view(p3))
                } else {
                    line.addCurve(to: view(p3), control1: view(c1), control2: view(c2))
                }
            }
            if path.closed { line.closeSubpath() }
            return line
        }
        if let matches = matches(located), !matches.before.isEmpty {
            // The keyframe before, fainter, and a line to it from each point.
            PathDrawing.preview(outline(matches.before), color: color.opacity(0.6), in: &context)
            for (index, vertex) in matches.before.vertices.enumerated() {
                PathDrawing.vertex(at: view(vertex.point), picked: matchDrag?.target == index, color: color, alpha: 0.55, in: &context)
            }
            for (index, match) in matches.matches.enumerated() {
                let end = matchDrag?.index == index ? matchDrag?.place ?? view(match.place) : view(match.place)
                var line = Path()
                line.move(to: view(matches.path.vertices[index].point))
                line.addLine(to: end)
                PathDrawing.matchLine(line, color: color, in: &context)
                PathDrawing.tangentEnd(at: end, color: color, in: &context)
            }
        }
        if !path.isEmpty { PathDrawing.line(outline(path), color: color, in: &context) }
        // Fainter, as they aren't points of the path yet.
        for image in edgeImages(located) {
            let place = mapping.toView(image.place)
            for end in [image.inEnd, image.outEnd].compactMap({ $0 }).map(mapping.toView) {
                var stick = Path()
                stick.move(to: place)
                stick.addLine(to: end)
                PathDrawing.tangentLine(stick, color: color, alpha: 0.55, in: &context)
                PathDrawing.tangentEnd(at: end, color: color, alpha: 0.55, in: &context)
            }
            PathDrawing.vertex(at: place, picked: false, color: color, alpha: 0.55, in: &context)
        }
        // The next stretch, from the last point to the pointer, curved by
        // the last point's out tangent.
        if isDrawing, book.begun == nil, !source.state.isHandHeld, !commandDown, let pointer, let last = path.vertices.last,
           hoverAction(at: pointer) == .place {
            var next = Path()
            next.move(to: view(last.point))
            if last.outTangent == .zero {
                next.addLine(to: pointer)
            } else {
                next.addCurve(to: pointer, control1: view(last.outHandle), control2: pointer)
            }
            PathDrawing.preview(next, color: color, in: &context)
        }
        let picked = picked ?? (isDrawing ? path.vertices.count - 1 : nil)
        for index in PathHandles.pointsShowingTangents(of: located, picked: picked) {
            let vertex = path.vertices[index]
            for tangent in [vertex.inTangent, vertex.outTangent] where tangent != .zero {
                var stick = Path()
                stick.move(to: view(vertex.point))
                stick.addLine(to: view(vertex.point + tangent))
                PathDrawing.tangentLine(stick, color: color, in: &context)
                PathDrawing.tangentEnd(at: view(vertex.point + tangent), color: color, in: &context)
            }
        }
        let together = source.state.pickedPoints(of: shown.target.effectID, count: path.vertices.count)
        for index in path.vertices.indices {
            let isPicked = index == picked || together.contains(index)
            PathDrawing.vertex(at: view(path.vertices[index].point), picked: isPicked, color: color, in: &context)
        }
        if let pointer, book.begun == nil, !commandDown, hoverAction(at: pointer) == .close, let first = path.vertices.first {
            PathDrawing.closingRing(at: view(first.point), color: color, in: &context)
        }
    }

    /// The chip that says a Path or Path Mask waits for its path, and a
    /// refusal's words.
    @ViewBuilder
    private func chips(_ shown: (target: PenTarget, located: PathHandles.Located)?) -> some View {
        if let text = notice ?? waitingText(shown) ?? unmatchedText(shown) {
            Text(text)
                .font(Design.Typeface.label)
                .foregroundStyle(Design.textPrimary)
                .padding(.horizontal, Design.Space.step)
                .padding(.vertical, Design.Space.tight)
                .beveledChip(fill: Design.Surface.overlay.color, radius: Design.Radius.control, strong: true)
                .frame(width: mapping.wellSize.width, alignment: .center)
                .padding(.top, Design.Space.group)
                .accessibilityHidden(true)
        }
    }

    /// What the chip says while the path the pen works on has no points.
    private func waitingText(_ shown: (target: PenTarget, located: PathHandles.Located)?) -> String? {
        guard let shown, shown.located.path.isEmpty else { return nil }
        return shown.located.effect.kind == .pathMask ? "Click in the viewer to draw the mask" : "Click in the viewer to draw the path"
    }

    /// What the chip says while Show Matches has none to show.
    private func unmatchedText(_ shown: (target: PenTarget, located: PathHandles.Located)?) -> String? {
        guard source.state.showsMatches, let located = shown?.located, !located.path.isEmpty, !isDrawing, matches(located) == nil else { return nil }
        return "Matches show on a path keyframe that has one before it"
    }

    // MARK: Matches

    /// Where the path's points come from on the keyframe before, while they
    /// are shown.
    private func matches(_ located: PathHandles.Located) -> PathMatches? {
        guard source.state.showsMatches, !isDrawing else { return nil }
        return located.control.matches(at: located.sourceTime)
    }

    /// The match whose line's end is under `location`; not where one of the
    /// path's own points or tangents is, which the pen takes.
    private func matchEnd(at location: CGPoint) -> Int? {
        guard let shown = current(), let matches = matches(shown.located) else { return nil }
        if case .vertex = PenTool.hit(location, on: shown.located, picked: picked, tangents: false, toView: mapping.toView) { return nil }
        return matches.match(at: location, reach: Self.matchReach) { mapping.toView(shown.located.frame($0)) }
    }

    private static let matchReach = 7.0

    private func matchMoved(to location: CGPoint) {
        guard let drag = matchDrag, let shown = current(), let matches = matches(shown.located) else { return }
        func view(_ point: CGPoint) -> CGPoint { mapping.toView(shown.located.frame(point)) }
        let target = matches.pointBefore(at: location, reach: 3 * Self.matchReach, toView: view)
        let place = target.map { view(matches.before.vertices[$0].point) } ?? location
        matchDrag = MatchDrag(index: drag.index, place: place, target: target)
    }

    /// Pairs point `index` with point `other` of the keyframe before, as one
    /// undo step.
    private func pair(_ index: Int, with other: Int) {
        guard let shown = current() else { return }
        let effectID = shown.target.effectID, time = shown.located.sourceTime
        let held = source.state.matchPins
        let pins = held.map { $0.effectID == effectID && $0.time == time ? $0.points : [] } ?? []
        var paired: UUID?
        applyHandleEdit { _, context in
            var clip = context.clip
            guard let e = clip.effects.index(of: effectID) else { return nil }
            clip.effects[e].changeControl(.path) { paired = $0.pairPoint(index, with: other, at: time, keeping: pins) }
            return paired == nil ? nil : HandleEdit(change: { $0 = clip }, readout: "Match Points", actionName: "Match Points")
        }
        if let paired { source.state.matchPins = (effectID, time, pins.union([paired])) }
        source.state.picked = PathHandles.Part.vertex(index).handle
    }

    /// [ and ], and VoiceOver's: pairs point `index` with the one `step` on
    /// from its match.
    private func pair(_ index: Int, by step: Int) {
        guard let shown = current(), let matches = matches(shown.located), let other = matches.neighbor(of: index, by: step) else { return }
        pair(index, with: other)
        AccessibilityNotification.Announcement("Point \(index + 1) comes from point \(other + 1)").post()
    }

    /// Where point `index` comes from, in words.
    private func matchHint(_ index: Int?, _ matches: PathMatches?) -> String {
        guard let matches, let index, matches.matches.indices.contains(index) else { return "" }
        return matches.matches[index].point.map { "Comes from point \($0 + 1) of the keyframe before" } ?? "Comes from between two points of the keyframe before"
    }

    /// Says `text` a moment in the well, and to VoiceOver.
    private func show(notice text: String) {
        notice = text
        AccessibilityNotification.Announcement(text).post()
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.5))
            if notice == text { notice = nil }
        }
    }

    // MARK: Pointer

    /// What a press at `point` would do now.
    private func hoverAction(at point: CGPoint) -> PenTool.Action {
        let shown = current()
        let option = NSEvent.modifierFlags.contains(.option)
        let hit = PenTool.hit(point, on: shown?.located, picked: picked ?? lastIfDrawing(shown), tangents: option, toView: mapping.toView)
        return PenTool.action(for: hit, path: shown?.located.path, drawing: isDrawing, option: option)
    }

    private func lastIfDrawing(_ shown: (target: PenTarget, located: PathHandles.Located)?) -> Int? {
        isDrawing ? shown.map { $0.located.path.vertices.count - 1 } : nil
    }

    private func hover(_ phase: HoverPhase) {
        switch phase {
        case .active(let location):
            pointer = location
            guard book.begun == nil, book.arrow == nil else { return }
            setCursor(at: location)
        case .ended:
            pointer = nil
            NSCursor.arrow.set()
        }
    }

    private func setCursor(at location: CGPoint?) {
        // The canvas's hand sets its own.
        guard !source.state.isHandHeld, let location else { return }
        if commandDown {
            let over = arrowHandle(at: location) != nil
            (over ? HandleCursors.cursor(for: .move) : NSCursor.arrow).set()
            return
        }
        HandleCursors.cursor(for: matchEnd(at: location) != nil ? .move : hoverAction(at: location).cursor).set()
    }

    /// Command or Option went down or up: the pointer changes, and a press
    /// under way follows Shift and Option.
    private func flagsChanged(_ flags: NSEvent.ModifierFlags) {
        let command = flags.contains(.command)
        if command != commandDown { commandDown = command }
        book.snap?.setCommand(command)
        if var stroke = book.stroke, book.begun != nil {
            stroke.shift = flags.contains(.shift)
            stroke.setOption(flags.contains(.option))
            book.stroke = stroke
            step()
        } else if book.arrow != nil {
            book.arrowShift = flags.contains(.shift)
            book.arrowOption = flags.contains(.option)
            arrowStep()
        } else {
            setCursor(at: pointer)
        }
    }

    // MARK: Space

    /// Space during a point's drag moves the point. Otherwise it is left
    /// to the canvas, which plays, or over the picture is the hand.
    private func spaceWentDown() -> Bool {
        guard isLive, var stroke = book.stroke, book.begun != nil else { return false }
        stroke.setSpace(true)
        book.stroke = stroke
        return true
    }

    private func spaceCameUp() {
        guard var stroke = book.stroke, stroke.isSpaceDown else { return }
        stroke.setSpace(false)
        book.stroke = stroke
        step()
    }

    // MARK: Pressing

    private func pressChanged(_ value: DragGesture.Value) {
        if !book.isPressed {
            book.isPressed = true
            isFocused = true
            pressBegan(at: value.startLocation)
        }
        pressMoved(to: value.location)
    }

    /// The picture was scrolled or zoomed under the pointer, which didn't
    /// move and so isn't told of: what follows the pointer, the stretch to
    /// it or the drag of a press, goes on from what is under it now.
    private func pictureMoved() {
        guard let at = place.pointer else { return }
        if book.isPressed {
            // A press not yet dragged stays a click where it was.
            if matchDrag != nil || book.arrowBegan || book.stroke?.dragged == true { pressMoved(to: at) }
        } else if pointer != nil {
            pointer = at
            setCursor(at: at)
        }
    }

    private func pressMoved(to location: CGPoint) {
        guard !book.isDead else { return }
        if matchDrag != nil {
            matchMoved(to: location)
            return
        }
        if book.arrow != nil {
            arrowMoved(to: location)
            return
        }
        guard var stroke = book.stroke, let begun = book.begun else { return }
        if !stroke.dragged {
            let moved = hypot(location.x - book.startView.x, location.y - book.startView.y)
            guard Double(moved) >= Self.slop else { return }
            stroke.dragged = true
            if stroke.option { stroke.setOption(true) }
        }
        guard let spot = begun.located.toPath(mapping.toFrame(location)) else { return }
        stroke.move(to: spot)
        book.stroke = stroke
        pointer = location
        step()
    }

    private func pressBegan(at location: CGPoint) {
        book.startView = location
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            arrowBegan(at: location)
            return
        }
        if let index = matchEnd(at: location) {
            matchDrag = MatchDrag(index: index, place: location)
            source.state.isPenPressed = true
            book.escape = DragEscape(onEscape: {
                matchDrag = nil
                source.state.isPenPressed = false
                book.isDead = true
            })
            return
        }
        let shown = current()
        let option = flags.contains(.option)
        let hit = PenTool.hit(location, on: shown?.located, picked: picked ?? lastIfDrawing(shown), tangents: option, toView: mapping.toView)
        let action = PenTool.action(for: hit, path: shown?.located.path, drawing: isDrawing, option: option)
        switch PenTool.begin(action, on: shown?.target, state: source.state.pen, in: project, setting) {
        case .failure(let refusal):
            refuse(refusal)
            book.isDead = true
        case .success(let begun):
            guard let spot = begun.located.toPath(mapping.toFrame(location)) else {
                book.isDead = true
                return
            }
            book.before = project
            book.begun = begun
            book.stroke = PenTool.Stroke(action: action, at: spot, shift: flags.contains(.shift), option: option)
            source.state.isPenPressed = true
            book.snap = snapDrag(excluding: begun.target.clipID, at: location, commandHeld: false)
            history?.beginGesture()
            projectState?.beginHold()
            book.escape = DragEscape(onEscape: { cancelPress() })
            step()
        }
    }

    /// The press so far, worked out from the project before it, held to
    /// one side.
    private func step() {
        guard let begun = book.begun, var stroke = book.stroke else { return }
        source.state.snapMarks = []
        if stroke.action == .place, !stroke.shiftAtPress, !stroke.option, let snap = book.snap {
            // From the whole pixel the point is on.
            let place = PenTool.wholePixels(stroke.start)
            let on = begun.located.frame(CGPoint(x: place.x + stroke.moved.dx.rounded(), y: place.y + stroke.moved.dy.rounded()))
            if let caught = snap.snap(on) {
                stroke.caught = begun.located.toPath(caught.correction)
                source.state.snapMarks = caught.marks
            }
        }
        var outcome = PenTool.step(begun, stroke, setting)
        if stroke.action == .place, !source.state.snapMarks.isEmpty {
            outcome?.joinPlaced(begun.target, setting, plane: source.plane(in: project, at: time), dragged: stroke.dragged)
        }
        outcome?.carryPaths(begun.target, from: begun.project, setting)
        book.outcome = outcome
        let edited = outcome?.project ?? begun.project
        let binding = source.project
        if let projectState {
            projectState.hold { binding.wrappedValue = edited }
        } else {
            binding.wrappedValue = edited
        }
    }

    /// Whether what the pen works on, or would start, is a mask. Its points
    /// follow the picture, so they catch on nothing: lining up with the
    /// frame and the layers is for shapes.
    private var drawsMask: Bool {
        if let outcome = book.begun { return outcome.located.effect.kind == .pathMask }
        return (current()?.located.effect.kind ?? (source.state.pen.mode == .mask ? .pathMask : .path)) == .pathMask
    }

    /// What a press can catch on, with snapping on; nothing for a mask.
    /// `arrow` is the handle Command took, with what it was taken in.
    private func snapDrag(
        excluding clipID: UUID, at location: CGPoint, commandHeld: Bool, arrow: (handle: HandleID, context: HandleContext)? = nil
    ) -> SnapDrag? {
        guard snapping, !drawsMask else { return nil }
        let extra = if let arrow {
            source.patternTargets(for: arrow.handle, arrow.context, at: time)
        } else {
            source.patternTargets(placingOn: clipID, current()?.target.effectID, at: time)
        }
        // The rest of the path, and the clip's other shapes.
        var own: [SnapFeature] = []
        if let arrow {
            if let effectID = arrow.context.selectedEffectID {
                own = PathHandles(effectID: effectID).snapTargets(arrow.handle, arrow.context)
            }
        } else if let shown = current(), shown.target.clipID == clipID, let context = handleContext(shown.target) {
            own = ShapeSnapTargets.points(of: shown.located) + ShapeSnapTargets.shapes(context, excluding: shown.target.effectID)
        }
        return SnapDrag(
            targets: ViewerSnapTargets.gather(
                in: project, timelineID: source.timelineID, at: time, excluding: clipID, guides: showsGuides,
                visible: mapping.visibleRect, near: mapping.toFrame(location), pattern: extra.0 + own,
                pictureSize: { source.state.pictureSizes[$0] }
            ),
            images: extra.1,
            reach: mapping.pixelsPerPoint * SpatialSnapping.reach, commandHeld: commandHeld
        )
    }

    /// The button came up, or the system took the press away: what it made
    /// is kept as it was.
    private func pressEnded() {
        if let drag = matchDrag {
            matchDrag = nil
            source.state.isPenPressed = false
            if let target = drag.target { pair(drag.index, with: target) }
        } else if book.arrow != nil {
            arrowEnded()
        } else {
            finishPress()
        }
        book.reset()
        source.state.snapMarks = []
        setCursor(at: pointer)
    }

    /// The press let go: what it made goes to the project, as one undo step
    /// named for what it did, and the pen keeps what it now works on.
    private func finishPress() {
        guard let begun = book.begun else { return }
        let outcome = book.outcome
        book.escape?.end()
        book.escape = nil
        projectState?.endHold()
        source.state.isPenPressed = false
        if let outcome {
            if let made = outcome.made, book.before?.timeline(id: source.timelineID)?.layer(id: made.layerID) == nil {
                source.state.newObjects?.show(layer: made.layerID)
            }
            if project != outcome.project { source.project.wrappedValue = outcome.project }
            if let before = book.before?.clipAndLayer(begun.target.clipID, in: source.timelineID)?.clip {
                SnapMarkDrawing.tellReleased(before.joinCount - joinCount(of: begun.target))
            }
            source.state.pen = outcome.state
            // The pen's press picks the point it worked on alone.
            source.state.pointSelection = nil
            if let picked = outcome.picked { source.state.picked = PathHandles.Part.vertex(picked).handle }
            if let made = outcome.made {
                source.state.select?(TimelineSelection(timelineID: source.timelineID, layerID: made.layerID, timelineClipID: made.clipID))
                source.effectsState.select(effect: made.effectID)
            } else if begun.starts {
                source.effectsState.select(effect: begun.target.effectID)
            }
            history?.nameNextStep(outcome.name)
        } else if project != book.before, let before = book.before {
            // Let go part way (`ProjectState.letGo`): back as it was.
            source.project.wrappedValue = before
        }
        book.begun = nil
        let history = self.history
        Task { @MainActor in history?.endGesture() }
    }

    /// Escape during a press: that point goes, and the rest of the press
    /// does nothing.
    private func cancelPress() {
        guard book.begun != nil else { return }
        projectState?.endHold()
        if let before = book.before, project != before { source.project.wrappedValue = before }
        book.begun = nil
        book.outcome = nil
        book.isDead = true
        source.state.isPenPressed = false
        let history = self.history
        Task { @MainActor in history?.endGesture() }
    }

    private func refuse(_ refusal: PenTool.Refusal) {
        switch refusal {
        case .nothingToMask:
            show(notice: refusal.message ?? "")
        case .locked, .driven(.locked):
            if let projectState { projectState.onRefused(.lockedClip) } else { ClipLockRefusal.signal() }
        case .driven(.driven(let keyframingID, let effectID, let controlID)):
            guard let projectState, let clip = project.clipAndLayer(current()?.target.clipID ?? UUID(), in: source.timelineID)?.clip else {
                RefusalNotice.shared.tell(RefusalReason.drivenControl)
                return
            }
            projectState.onRefused(.drivenKeyframes(DrivenKeyframesEdit(
                timelineID: source.timelineID, clipID: clip.id, effectID: keyframingID,
                controlName: project.name(of: .control(effectID: effectID, controlID: controlID), in: clip),
                methodName: clip.effect(id: keyframingID)?.kind.name ?? "Keyframing"
            )))
        }
    }

    // MARK: Command: the arrow

    /// The path's handles under `location`, for the arrow Command makes of
    /// the pen.
    private func arrowHandle(at location: CGPoint) -> (handle: ViewerHandle, set: PathHandles, context: HandleContext)? {
        guard let shown = current(), let context = handleContext(shown.target) else { return nil }
        let set = PathHandles(effectID: shown.target.effectID)
        guard let handle = HandleHitTest.handle(at: location, in: set.handles(context), toView: mapping.toView) else { return nil }
        return (handle, set, context)
    }

    private func handleContext(_ target: PenTarget) -> HandleContext? {
        guard let timeline = project.timeline(id: source.timelineID),
              let clip = project.clipAndLayer(target.clipID, in: source.timelineID)?.clip
        else { return nil }
        let sourceTime = clip.shownSourceTime(atTimelineTime: time, frame: timeline.frameDuration)
        return HandleContext(
            clip: clip, sourceTime: sourceTime, frameSize: timeline.frameSize, pictureRect: .zero,
            selectedEffectID: target.effectID, shownUpTo: source.effectsState.showUpTo?.effectID,
            pixelsPerPoint: mapping.pixelsPerPoint,
            isLocked: projectState?.lockedClipIDs.contains(target.clipID) ?? false,
            picked: source.state.picked,
            pickedPoints: ViewerHandlesOverlay.pickedPoints(of: clip, target.effectID, at: sourceTime, state: source.state),
            plane: source.plane(in: project, at: time)
        )
    }

    private func arrowBegan(at location: CGPoint) {
        let hit = arrowHandle(at: location)
        guard let found = hit, found.handle.isEnabled else {
            if let refusal = hit?.handle.refusal {
                refuse(.driven(refusal))
            } else if hit == nil, let shown = current() {
                // ⌘ on nothing lets the picked points go.
                source.state.pickPoints([], of: shown.target.effectID, count: 0)
                if PathHandles.Part(source.state.picked) != nil { source.state.picked = .move }
            }
            book.isDead = true
            return
        }
        book.arrow = HandleDrag(handle: found.handle.id, start: mapping.toFrame(location))
        book.arrowSet = found.set
        book.arrowContext = found.context
        book.before = project
        defer {
            // Once the points it moves are known.
            if let context = book.arrowContext {
                book.snap = snapDrag(excluding: context.clip.id, at: location, commandHeld: true, arrow: (found.handle.id, context))
            }
        }
        if case .vertex(let index)? = PathHandles.Part(found.handle.id), let shown = current() {
            // Command is the arrow, with the arrow's ⌘: the point joins the
            // picked points, which a drag moves together; a click on one
            // already picked takes it out (`PathPointPicking`).
            let count = shown.located.path.vertices.count
            let press = PathPointPicking.press(
                on: index, picked: PathHandles.selected(found.context, in: shown.located.path), command: true
            )
            source.state.picked = found.handle.id
            source.state.pickPoints(press.points, of: shown.target.effectID, count: count)
            book.arrowOnClick = (shown.target.effectID, count, press.onClick)
            book.arrowContext?.picked = found.handle.id
            book.arrowContext?.pickedPoints = press.points
        } else if let part = PathHandles.Part(found.handle.id) {
            source.state.picked = PathHandles.Part.vertex(part.vertex).handle
        }
        source.state.isPenPressed = true
        history?.beginGesture()
        projectState?.beginHold()
        book.escape = DragEscape(onEscape: { cancelArrow() })
    }

    private func arrowMoved(to location: CGPoint) {
        guard var drag = book.arrow else { return }
        if !book.arrowBegan {
            guard hypot(location.x - book.startView.x, location.y - book.startView.y) >= Self.slop else { return }
            book.arrowBegan = true
        }
        drag.move(to: mapping.toFrame(location), about: nil, holdingWithin: 0)
        book.arrow = drag
        arrowStep()
    }

    private func arrowStep() {
        guard var drag = book.arrow, book.arrowBegan, let set = book.arrowSet, let context = book.arrowContext else { return }
        drag.shift = book.arrowShift
        drag.option = book.arrowOption
        drag.releases = book.snap == nil
        let (edit, marks) = book.snap?.edit(drag, context, by: set) ?? (set.edit(drag, context), [])
        source.state.snapMarks = marks
        let edited = edit?.applied(to: context.clip) ?? context.clip
        book.arrowEdited = edited
        book.arrowName = edit?.actionName ?? book.arrowName
        let binding = source.project, timelineID = source.timelineID
        let write = { binding.wrappedValue.editHandledClip(context, to: edited, in: timelineID) { $0 = edited } }
        if let projectState { projectState.hold(write) } else { write() }
    }

    private func arrowEnded() {
        guard book.arrow != nil else { return }
        // A ⌘-click, never dragged, picks as a click does.
        if let click = book.arrowOnClick, !book.arrowBegan {
            source.state.pickPoints(click.points, of: click.effectID, count: click.count)
            if !click.points.contains(PathHandles.Part(source.state.picked)?.vertex ?? -1) {
                source.state.picked = click.points.min().map { PathHandles.Part.vertex($0).handle } ?? .move
            }
        }
        book.escape?.end()
        book.escape = nil
        projectState?.endHold()
        source.state.isPenPressed = false
        if let edited = book.arrowEdited, project.clipAndLayer(edited.id, in: source.timelineID)?.clip != edited {
            if let before = book.arrowContext?.clip { SnapMarkDrawing.announce(source.state.snapMarks, from: before, to: edited) }
            if let context = book.arrowContext {
                source.project.wrappedValue.editHandledClip(context, to: edited, in: source.timelineID) { $0 = edited }
            }
            history?.nameNextStep(book.arrowName)
        }
        let history = self.history
        Task { @MainActor in history?.endGesture() }
    }

    private func cancelArrow() {
        projectState?.endHold()
        if let before = book.before, project != before { source.project.wrappedValue = before }
        book.arrow = nil
        book.arrowEdited = nil
        book.isDead = true
        source.state.isPenPressed = false
        let history = self.history
        Task { @MainActor in history?.endGesture() }
    }

    // MARK: Keys

    private func key(_ press: KeyPress) -> KeyPress.Result {
        guard isLive else { return .ignored }
        switch press.key {
        case .return:
            if press.modifiers.contains(.command) {
                addPointAfterPicked()
            } else if press.modifiers.contains(.option) {
                convertPicked()
            } else if press.modifiers.contains(.shift) {
                placeEdgeImage()
            } else {
                endDraw()
            }
            return .handled
        case .escape:
            if isDrawing { cancelDraw() } else { source.state.pick(.arrow) }
            return .handled
        case .delete:
            removePicked(everywhere: press.modifiers.contains(.option))
            return .handled
        case .tab:
            guard let shown = current(), !shown.located.path.isEmpty else { return .ignored }
            let count = shown.located.path.vertices.count
            guard let next = TabStep.next(after: picked, of: count, back: press.modifiers.contains(.shift)) else { return .ignored }
            source.state.picked = PathHandles.Part.vertex(next).handle
            return .handled
        case "[", "]":
            guard let index = keyPoint() else { return .ignored }
            pair(index, by: press.key == "]" ? 1 : -1)
            return .handled
        default:
            let direction: NudgeDirection
            switch press.key {
            case .leftArrow: direction = .left
            case .rightArrow: direction = .right
            case .upArrow: direction = .up
            default: direction = .down
            }
            let step: NudgeStep = press.modifiers.contains(.shift) ? .large : press.modifiers.contains(.option) ? .fine : .normal
            nudgePicked(direction, step)
            return .handled
        }
    }

    /// An edit of the project from a key or VoiceOver, as one undo step.
    private func apply(_ outcome: PenTool.Outcome?) {
        guard var outcome else { return }
        if let target = outcome.state.target ?? source.state.pen.target { outcome.carryPaths(target, from: project, setting) }
        source.state.pen = outcome.state
        source.state.pointSelection = nil
        source.state.picked = outcome.picked.map { PathHandles.Part.vertex($0).handle } ?? source.state.picked
        guard outcome.project != project else { return }
        history?.nameNextStep(outcome.name)
        source.project.wrappedValue = outcome.project
        if let made = outcome.made {
            source.state.select?(TimelineSelection(timelineID: source.timelineID, layerID: made.layerID, timelineClipID: made.clipID))
            source.effectsState.select(effect: made.effectID)
        }
    }

    /// Return: ends the draw.
    private func endDraw() {
        apply(PenTool.end(source.state.pen, in: project, setting))
    }

    /// ⇧Return: a point on the cell's other edge, the image of the picked
    /// one or of the first that has one.
    private func placeEdgeImage() {
        guard snapping, let outcome = PenTool.placeImage(of: keyPoint(), source.state.pen, in: project, setting) else {
            if source.design != nil { show(notice: "No point on the cell\u{2019}s edge is without its match.") }
            return
        }
        apply(outcome)
    }

    /// Escape while drawing: the draw goes, as one step of its own.
    private func cancelDraw() {
        apply(PenTool.cancel(source.state.pen, in: project, setting))
    }

    /// A clip edit of the path the pen works on, from `PathHandles`.
    private func applyHandleEdit(_ make: (PathHandles, HandleContext) -> HandleEdit?) {
        guard let shown = current(), let context = handleContext(shown.target) else { return }
        if let refusal = PathHandles.driver(of: shown.located, in: context.clip) {
            refuse(.driven(refusal))
            return
        }
        guard !context.isLocked else {
            refuse(.locked)
            return
        }
        guard let edit = make(PathHandles(effectID: shown.target.effectID), context) else { return }
        let edited = context.carryingHandles(edit.applied(to: context.clip), shown.target.effectID)
        guard edited != context.clip else { return }
        history?.nameNextStep(edit.actionName)
        source.project.wrappedValue.editClip(edited.id, in: source.timelineID) { $0 = edited }
    }

    /// The point the keys act on: the picked one, or while drawing the
    /// last.
    private func keyPoint() -> Int? {
        let shown = current()
        return picked.flatMap { index in shown.map { index < $0.located.path.vertices.count ? index : $0.located.path.vertices.count - 1 } }
            ?? lastIfDrawing(shown)
    }

    /// ⌘Return: a point halfway along the stretch after the picked one, or
    /// past the end of an open path; with no path yet, the first point, at
    /// the middle of the frame.
    private func addPointAfterPicked() {
        guard let shown = current(), !shown.located.path.isEmpty else {
            // The first point, at the middle of the frame.
            guard let timeline = project.timeline(id: source.timelineID) else { return }
            let middle = CGPoint(x: timeline.frameSize.width / 2, y: timeline.frameSize.height / 2)
            switch PenTool.begin(.place, on: current()?.target, state: source.state.pen, in: project, setting) {
            case .failure(let refusal):
                refuse(refusal)
            case .success(let begun):
                guard let spot = begun.located.toPath(middle) else { return }
                apply(PenTool.step(begun, PenTool.Stroke(action: .place, at: spot), setting))
            }
            return
        }
        let index = keyPoint() ?? shown.located.path.vertices.count - 1
        let target = shown.target
        applyHandleEdit { set, context in
            var clip = context.clip
            guard let e = clip.effects.index(of: target.effectID) else { return nil }
            clip.effects[e].changeControl(.path) { PathHandles.addingPoint(after: index, to: &$0, at: context.sourceTime) }
            return HandleEdit(change: { $0 = clip }, readout: "Add Point", actionName: "Add Point")
        }
        source.state.picked = PathHandles.Part.vertex(index + 1).handle
    }

    /// ⌥Return: the picked point between linear and ease.
    private func convertPicked() {
        guard let shown = current(), let index = keyPoint() else { return }
        let target = shown.target
        applyHandleEdit { _, context in
            var clip = context.clip
            guard let e = clip.effects.index(of: target.effectID) else { return nil }
            clip.effects[e].changeControl(.path) { PathHandles.converting(index, of: &$0, at: context.sourceTime) }
            return HandleEdit(change: { $0 = clip }, readout: "Convert Point", actionName: "Convert Point")
        }
    }

    /// ⌫: the picked points go, from the playhead's keyframe alone when the
    /// path is animated, or with `everywhere` (⌥⌫) from every one; while
    /// drawing, the last. A draw left with no points is cancelled.
    private func removePicked(everywhere: Bool = false) {
        guard let shown = current(), let index = keyPoint() else { return }
        let count = shown.located.path.vertices.count
        var going = source.state.pickedPoints(of: shown.target.effectID, count: count)
        going.insert(index)
        if isDrawing, count - going.count < 1 {
            cancelDraw()
            return
        }
        let target = shown.target
        if !everywhere, !isDrawing, shown.located.control.canDifferByKeyframe, count - going.count < 2 {
            show(notice: "A keyframe keeps at least two points. Option-Delete removes them from every keyframe.")
            return
        }
        let joined = joinCount(of: target), drawing = isDrawing
        defer { SnapMarkDrawing.tellReleased(joined - joinCount(of: target)) }
        applyHandleEdit { _, context in
            var clip = context.clip
            guard let e = clip.effects.index(of: target.effectID) else { return nil }
            clip.effects[e].changeControl(.path) { $0.removePoints(going, at: context.sourceTime, everywhere: everywhere || drawing) }
            let name = going.count > 1 ? "Remove Points" : "Remove Point"
            return HandleEdit(change: { $0 = clip }, readout: name, actionName: name)
        }
        let left = count - going.count
        source.state.pointSelection = nil
        source.state.picked = left > 0 ? PathHandles.Part.vertex(min(index, left - 1)).handle : .move
    }

    private func joinCount(of target: PenTarget) -> Int { project.clipAndLayer(target.clipID, in: source.timelineID)?.clip.joinCount ?? 0 }

    /// ⌘A picks every point of the path the pen works on, while the pen has
    /// the keys, the viewer is the active panel, or the pointer is over it,
    /// whichever panel was clicked in last (`EffectsPanelState.isPenOverPicture`).
    private func selectAllKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard isLive, isFocused || pointer != nil || place.isPointerOver || activePanel?.current == .viewer, flags == .command,
              event.charactersIgnoringModifiers?.lowercased() == "a"
        else { return false }
        return pickAllPoints()
    }

    @discardableResult
    private func pickAllPoints() -> Bool {
        guard let shown = current(), !shown.located.path.isEmpty else { return false }
        let count = shown.located.path.vertices.count
        if PathHandles.Part(source.state.picked) == nil { source.state.picked = PathHandles.Part.vertex(0).handle }
        source.state.pickPoints(Set(0..<count), of: shown.target.effectID, count: count)
        return true
    }

    private func nudgePicked(_ direction: NudgeDirection, _ step: NudgeStep) {
        guard let index = keyPoint() else { return }
        applyHandleEdit { set, context in set.nudge(PathHandles.Part.vertex(index).handle, direction, step: step, context) }
    }

    // MARK: VoiceOver

    /// Each point as an adjustable element, across and down, with the
    /// pen's actions, from `PathHandles.keyTargets`.
    @ViewBuilder
    private func accessibilityElements(_ shown: (target: PenTarget, located: PathHandles.Located)) -> some View {
        if let context = handleContext(shown.target) {
            let set = PathHandles(effectID: shown.target.effectID)
            let targets = set.keyTargets(context), matches = matches(shown.located)
            ZStack {
                ForEach(Array(targets.enumerated()), id: \.offset) { index, target in
                    ForEach(Array(target.axes.enumerated()), id: \.offset) { _, axis in
                        Color.clear
                            .accessibilityElement()
                            .accessibilityLabel("\(target.name), \(axis.name)")
                            .accessibilityValue(axis.value)
                            .accessibilityHint(matchHint(PathHandles.Part(target.handle)?.vertex, matches))
                            .accessibilityAdjustableAction { direction in
                                source.state.picked = target.handle
                                switch direction {
                                case .increment: nudgePicked(axis.increment, .normal)
                                case .decrement: nudgePicked(axis.decrement, .normal)
                                @unknown default: break
                                }
                            }
                            .accessibilityActions {
                                ForEach(Array(target.actions.enumerated()), id: \.offset) { _, action in
                                    Button(action.name) {
                                        source.state.picked = target.handle
                                        applyHandleEdit { _, context in action.edit(context) }
                                    }
                                }
                                if matches != nil, let vertex = PathHandles.Part(target.handle)?.vertex {
                                    Button("Match with Next Point") { pair(vertex, by: 1) }
                                    Button("Match with Previous Point") { pair(vertex, by: -1) }
                                }
                            }
                    }
                }
            }
            .frame(width: mapping.wellSize.width, height: mapping.wellSize.height)
        }
    }
}

/// What a press of the pen has led to so far: kept by reference, since the
/// gesture's steps, the key monitors and Escape all reach it.
@MainActor
private final class PenPressBook {
    var isPressed = false
    var startView = CGPoint.zero
    /// The project before the press, which Escape puts back.
    var before: EditingProject?
    var begun: PenTool.Begun?
    var stroke: PenTool.Stroke?
    var outcome: PenTool.Outcome?
    /// What the press can catch on, with snapping on.
    var snap: SnapDrag?
    /// The press drags nothing: it was refused, or Escape cancelled it.
    var isDead = false
    var escape: DragEscape?
    /// Command's arrow: the drag on a point or tangent, its set and the
    /// context it started from.
    var arrow: HandleDrag?
    var arrowSet: PathHandles?
    var arrowContext: HandleContext?
    var arrowBegan = false
    var arrowShift = false
    var arrowOption = false
    var arrowEdited: TimelineClip?
    /// The points of the path a ⌘-click, if it isn't dragged, leaves picked.
    var arrowOnClick: (effectID: UUID, count: Int, points: Set<Int>)?
    /// The undo step's name for Command's drag: Move Point or Move Points.
    var arrowName = "Move Point"

    /// The button came up: ready for the next press.
    func reset() {
        escape?.end()
        escape = nil
        isPressed = false
        before = nil
        begun = nil
        stroke = nil
        outcome = nil
        snap = nil
        isDead = false
        arrow = nil
        arrowSet = nil
        arrowContext = nil
        arrowBegan = false
        arrowShift = false
        arrowOption = false
        arrowEdited = nil
        arrowOnClick = nil
        arrowName = "Move Point"
    }

    isolated deinit {
        escape?.end()
    }
}
