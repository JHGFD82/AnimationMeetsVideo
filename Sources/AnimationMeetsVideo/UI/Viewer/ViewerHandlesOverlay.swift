import AppKit
import CoreMedia
import SwiftUI

/// The handles over the clip selected in the timeline, drawn on the viewer's
/// canvas (see docs/viewer-handles.md). With Show Handles on, or for a
/// gradient highlighted in a panel whatever it says, they show while the
/// viewer shows the timeline at the playhead, paused, and the
/// clip is in the picture there; playing, skimming or a trim preview hides
/// them.
///
/// Every drag runs the same way, whatever handle set it is on: nothing
/// happens until the pointer has moved 3 points; each step is worked out
/// from the clip as it was when the drag began and held to one side of the
/// project (`ProjectState.hold`), the handles drawn from the drag's own
/// copy of the clip; Shift and Option are read as they change; Escape puts
/// everything back; letting go writes it as one undo step.
///
/// A press held still on a handle opens the loupe (`FineDrag`): a
/// magnified view of where the handle is, by the pointer, in which the
/// drag goes at a quarter of the pointer's pace, a sixteenth with Option.
/// It opens only as a handle is first grabbed, never when a drag under
/// way pauses, and never for a turn.
///
/// A turn or a scale hides the pointer and follows the mouse's own
/// movement instead (`FreePointer`), so it can go on past the screen's
/// edge; the farther from the anchor, the finer a turn goes. The pointer
/// comes back by the box as the drag ends.
///
/// A click gives the canvas the keys: Tab picks what the arrows change,
/// and the arrows nudge it. VoiceOver reaches each value as an adjustable
/// element with the same steps. Both come from the handle sets
/// (`keyTargets`), so every set gets them.
struct ViewerHandlesOverlay: View {
    let source: ViewerHandlesSource
    let mapping: ViewerMapping
    /// The parked playhead, in the timeline's time.
    let time: CMTime
    let playback: PlaybackModel
    let framing: ViewerFraming
    /// The viewer shows something other than the timeline at the playhead:
    /// a clip skimmed in the browser, or a trim preview.
    let showsOtherPicture: Bool

    @AppStorage(Preferences.viewerHandles) private var showsHandles = false
    @AppStorage(Preferences.viewerGuides) private var showsGuides = true
    @AppStorage(Preferences.snapping) private var snapping = true
    @AppStorage(Preferences.penColor) private var penColor = Preferences.defaultPenColor
    @Environment(ProjectState.self) private var projectState: ProjectState?
    @Environment(\.projectHistory) private var history
    @Environment(ActivePanel.self) private var activePanel: ActivePanel?
    @State private var book = HandleDragBook()
    @State private var hovered: HandleID?
    /// Where the pointer rests on a handle with hover text (the anchor, a
    /// point), for showing it.
    @State private var hoverPoint: CGPoint?
    /// The rectangle being dragged round a path's points, in the frame.
    @State private var marquee: CGRect?
    @FocusState private var isFocused: Bool

    /// The keys the canvas takes while it has the keyboard and handles
    /// show, which the panels' shortcuts leave to it (`claimsKeys`).
    private static let keys: Set<KeyEquivalent> = [.tab, .leftArrow, .rightArrow, .upArrow, .downArrow, .escape]
    private static let coordinates = "viewerHandles"
    /// How far the pointer moves before a press becomes a drag, in points.
    private static let slop = 3.0

    /// What the handles are drawn for at this moment.
    private struct Shown {
        /// The clip as drawn: the drag's while one is held.
        var clip: TimelineClip
        /// The clip as the project has it.
        var original: TimelineClip
        var context: HandleContext
        var sets: [any ViewerHandleSet]
        var name: String

        /// The context with the project's clip, which edits start from.
        var editing: HandleContext {
            var editing = self.context
            editing.clip = original
            return editing
        }

        /// The same for an edit of one step, which starts from where held
        /// art is.
        var stepping: HandleContext {
            var stepping = self.context
            stepping.clip = stepping.held(original)
            return stepping
        }
    }

    var body: some View {
        let shown = resolve()
        let list = shown.map { handles($0) } ?? []
        ZStack(alignment: .topLeading) {
            if let shown {
                Canvas { context, _ in
                    drawPickedShapes(shown, in: &context)
                    draw(shown, list, through: mapping, in: &context)
                    if let drag = source.state.drag, drag.clipID == shown.original.id {
                        SnapMarkDrawing.draw(drag.marks, through: mapping, in: &context)
                    }
                    if let marquee { drawMarquee(marquee, in: &context) }
                }
                    .decorative()
                readouts(shown, list)
                if let drag = source.state.drag, drag.clipID == shown.original.id, let loupe = drag.loupe, book.began {
                    loupeView(shown, list, drag, loupe)
                }
                chips(shown)
                accessibilityElements(shown)
            }
        }
        .frame(width: mapping.wellSize.width, height: mapping.wellSize.height, alignment: .topLeading)
        .contentShape(pressArea(list))
        .coordinateSpace(name: Self.coordinates)
        .allowsHitTesting(shown != nil)
        .gesture(dragGesture(shown, forcing: nil))
        .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { tap in doubleClick(at: tap.location, shown) })
        .onContinuousHover { phase in hover(phase, shown, list) }
        .focusable(shown != nil)
        .focusEffectDisabled()
        .focused($isFocused)
        .claimsKeys(Self.keys, while: $isFocused)
        .onKeyPress(keys: Self.keys) { press in handleKey(press, shown) }
        .background(KeyPressMonitor { toggleKey($0) || selectAllKey($0) })
        .accessibilityElement(children: .contain)
        .accessibilityLabel(shown.map { "Handles of \($0.name)" } ?? "")
        .accessibilityHidden(shown == nil)
        .accessibilityScrollAction { edge in framing.scrollHalfAWell(edge) }
        .task(id: mediaToMeasure) { await measure() }
        .task(id: contentsToGauge) {
            guard let target = contentsToGauge else { return source.state.contentsGauge.clear() }
            await source.state.contentsGauge.follow(target.timeline.id, at: target.time, in: project, copies: source.state.copies())
        }
        .task(id: othersToMeasure) { await source.state.measure(othersToMeasure, in: project) }
        .onChange(of: shown == nil) { _, hidden in
            // Playing, another selection, or Show Handles off: a drag ends
            // as letting go would, and the keys go back.
            if hidden {
                finishDrag()
                leaveHover()
                isFocused = false
            }
        }
        .onChange(of: playback.isPlaying) { _, playing in if playing { finishDrag() } }
        .onDisappear {
            finishDrag()
            leaveHover()
            marquee = nil
        }
    }

    // MARK: What shows

    private var project: EditingProject { source.project.wrappedValue }

    /// Whether every kind of handle shows.
    private var showsAll: Bool { showsHandles || source.needsHandles }

    /// Whether any may: with Show Handles off, a gradient's, while the
    /// control painting it is highlighted.
    private var mayShow: Bool { showsAll || source.effectsState.selectedControlID != nil }

    /// The clip handles show for, or nil when none do.
    private func resolve() -> Shown? {
        guard mayShow, !playback.isPlaying, playback.skimTime == nil, !playback.isTapeScrubbing, !showsOtherPicture else { return nil }
        if let design = source.design, design.view == .pattern || source.selection == nil { return showsAll ? resolvePattern(design) : nil }
        guard let selection = source.selection, selection.timelineID == source.timelineID, selection.transitionEdge == nil,
              let timeline = project.timeline(id: source.timelineID),
              let found = project.clipAndLayer(selection.timelineClipID, in: source.timelineID),
              found.layer.plays(found.clip), time >= found.clip.startOffset, time < found.clip.endOffset
        else { return nil }
        let original = found.clip, layer = found.layer
        var sets = ViewerHandleSets.active(
            for: original, on: layer, in: project, selectedEffectID: source.effectsState.selectedEffectID,
            selectedControlID: source.effectsState.selectedControlID, at: time,
            followedCell: project.pattern(of: original).flatMap { source.state.contentsGauge.followedCell(of: $0.id) }
        )
        let along = source.picksShapes ? Set(source.state.shapePicks.items.filter { $0 != source.effectsState.selectedEffectID }) : []
        // A path alone is moved by its points; with others, as they are.
        if !along.isEmpty, let id = source.effectsState.selectedEffectID, sets.contains(where: { $0 is PathHandles }), original.effect(id: id)?.kind == .path {
            sets.append(ShapeHandles(effectID: id))
        }
        if source.picksShapes {
            // With no shape picked none has handles, nor the clip they are
            // all in, but a click still picks one.
            if source.effectsState.selectedEffectID == nil { sets = [] }
        } else if sets.isEmpty { return nil }
        guard showsAll || sets.first is GradientHandles else { return nil }
        // The box follows a drag as it goes: the canvas's own, or one held
        // elsewhere (a value dragged in the effects panel), which the
        // viewer's picture follows too.
        let held = projectState?.held
        let drawn = Self.drawnClip(original, drag: source.state.drag, held: held, timelineID: source.timelineID)
        let sourceTime = original.shownSourceTime(atTimelineTime: time, frame: timeline.frameDuration)
        var pictureSize: CGSize?
        if case .media(let id) = original.source {
            // Until the picture's size is read the box would be the
            // frame's, and jump to the picture's a moment later: nothing
            // shows until it is known.
            let picture = ShownPicture(mediaID: id, page: original.page)
            guard Self.isMeasured(picture, sizes: source.state.pictureSizes, unmeasurable: source.state.unmeasurable) else { return nil }
            pictureSize = source.state.pictureSizes[picture]
        }
        let showing = source.effectsState.showUpTo
        var context = HandleContext(
            clip: drawn, sourceTime: sourceTime, frameSize: timeline.frameSize,
            pictureRect: TransformHandles.pictureRect(
                of: drawn, in: held ?? project, frameSize: timeline.frameSize, pictureSize: pictureSize, at: sourceTime
            ),
            selectedEffectID: source.effectsState.selectedEffectID,
            shownUpTo: showing?.clipID == original.id ? showing?.effectID : nil,
            pixelsPerPoint: mapping.pixelsPerPoint,
            isLocked: projectState?.lockedClipIDs.contains(original.id) ?? false,
            picked: source.state.picked,
            pickedPoints: Self.pickedPoints(of: drawn, source.effectsState.selectedEffectID, at: sourceTime, state: source.state),
            movesAlong: along,
            plane: source.plane(in: held ?? project, at: time)
        )
        // Held art is drawn where its Join has it.
        context.clip = context.held(drawn)
        return Shown(clip: drawn, original: original, context: context, sets: sets, name: project.clipName(original.id, in: source.timelineID))
    }

    /// The pattern being designed, whose cell is edited as a clip is: its
    /// handles, or over the finished pattern the Offset's or the open
    /// ripple's.
    private func resolvePattern(_ design: PatternDesignController) -> Shown? {
        guard let timeline = project.timeline(id: source.timelineID), let pattern = timeline.pattern, let original = timeline.cellClip else { return nil }
        let held = projectState?.held
        let drawn = Self.drawnClip(original, drag: source.state.drag, held: held, timelineID: source.timelineID)
        let frame = CGRect(origin: .zero, size: timeline.frameSize), followed = design.gauge.followedCell(of: timeline.id)
        let context = HandleContext(
            clip: drawn, sourceTime: time, frameSize: timeline.frameSize, pictureRect: frame, pixelsPerPoint: mapping.pixelsPerPoint,
            picked: source.state.picked
        )
        let set: any ViewerHandleSet
        if let ripple = design.handledRipple(of: pattern) {
            return Shown(clip: drawn, original: original, context: context, sets: [RippleHandles(rippleID: ripple.id)], name: ripple.displayName)
        }
        if design.view == .pattern {
            var resolved = pattern.resolved(at: time)
            if resolved.followsArt, let followed { resolved.cell = followed }
            set = PatternMoveHandles.offset(resolved)
        } else {
            set = CellHandles(layout: pattern.layout, followed: followed)
        }
        return Shown(clip: drawn, original: original, context: context, sets: [set], name: design.view == .pattern ? "Offset" : "the Cell")
    }

    /// The points of the selected path picked together, while it has as
    /// many points as when they were picked.
    static func pickedPoints(of clip: TimelineClip, _ effectID: UUID?, at time: CMTime, state: ViewerCanvasState) -> Set<Int> {
        guard let effectID, let control = clip.effect(id: effectID)?.control(.path) else { return [] }
        return state.pickedPoints(of: effectID, count: control.freePath(at: time).vertices.count)
    }

    /// The clip as the handles draw it: as the canvas's drag has it, or
    /// as a drag held elsewhere has it, or as the project has it.
    static func drawnClip(
        _ original: TimelineClip, drag: ViewerCanvasState.Drag?, held: EditingProject?, timelineID: UUID
    ) -> TimelineClip {
        if let drag, drag.clipID == original.id { return drag.clip }
        return held?.handledClip(original.id, in: timelineID) ?? original
    }

    /// Whether a media's size has been looked for, so its box can be drawn
    /// where the picture is.
    static func isMeasured<Picture: Hashable>(_ id: Picture, sizes: [Picture: CGSize], unmeasurable: Set<Picture>) -> Bool {
        sizes[id] != nil || unmeasurable.contains(id)
    }

    /// Where a press is the handles': everywhere but on the guides, which
    /// are under this, except where a handle is over one.
    private func pressArea(_ list: [ViewerHandle]) -> Path {
        let well = Path(CGRect(origin: .zero, size: mapping.wellSize))
        guard showsGuides, let timeline = project.timeline(id: source.timelineID) else { return well }
        var guides = Path()
        for rect in GuidesOverlay.pressAreas(of: timeline.guides, through: mapping) { guides.addRect(rect) }
        guard !guides.isEmpty else { return well }
        var handles = Path()
        for handle in list where handle.zone == nil {
            let place = mapping.toView(handle.place), reach = handle.reach
            handles.addEllipse(in: CGRect(x: place.x - reach, y: place.y - reach, width: 2 * reach, height: 2 * reach))
        }
        return well.subtracting(guides).union(handles)
    }

    /// Every set's handles, in the order a press is given to them: the last
    /// set drawn is asked first.
    private func handles(_ shown: Shown) -> [ViewerHandle] {
        shown.sets.reversed().flatMap { $0.handles(shown.context) }
    }

    /// The set a handle or area belongs to, which edits it.
    private func owner(of id: HandleID, _ shown: Shown, at point: CGPoint? = nil) -> (any ViewerHandleSet)? {
        if id == .opacity { return shown.sets.first { $0 is TransformHandles } }
        for set in shown.sets.reversed() {
            if set.handles(shown.context).contains(where: { $0.id == id }) { return set }
            if let point, set.area(at: mapping.toFrame(point), shown.context) == id { return set }
        }
        return nil
    }

    /// What Tab can pick, from every set, with the set that changes it.
    private func keyTargets(_ shown: Shown) -> [(set: any ViewerHandleSet, target: HandleKeyTarget)] {
        shown.sets.flatMap { set in set.keyTargets(shown.context).map { (set: set, target: $0) } }
    }

    /// The target the arrows change now: the one picked, or the first.
    private func picked(_ shown: Shown) -> (set: any ViewerHandleSet, target: HandleKeyTarget)? {
        let targets = keyTargets(shown)
        return targets.first { $0.target.handle == source.state.picked } ?? targets.first
    }

    /// The pattern whose cell the Contents' handles need measured.
    private var contentsToGauge: PatternGauge.Target? {
        guard showsHandles, !playback.isPlaying, let selection = source.selection, let timeline = project.timeline(id: source.timelineID),
              let clip = project.clipAndLayer(selection.timelineClipID, in: source.timelineID)?.clip,
              let placement = clip.patternPlacement, placement.id == source.effectsState.selectedEffectID,
              let pattern = project.pattern(of: clip), pattern.pattern?.cell.choice(.cellFollowsArt) == OnOff.on
        else { return nil }
        let inside = clip.shownSourceTime(atTimelineTime: time, frame: timeline.frameDuration)
        return PatternGauge.Target(timeline: pattern, time: project.patternTime(of: clip, at: inside))
    }

    private var mediaToMeasure: ShownPicture? {
        guard mayShow, let selection = source.selection,
              let clip = project.clipAndLayer(selection.timelineClipID, in: source.timelineID)?.clip,
              case .media(let id) = clip.source
        else { return nil }
        return ShownPicture(mediaID: id, page: clip.page)
    }

    /// The other layers' pictures at the playhead, whose edges a drag can
    /// catch on.
    private var othersToMeasure: Set<ShownPicture> {
        guard mayShow, snapping, !playback.isPlaying, source.selection != nil || source.design != nil, let timeline = project.timeline(id: source.timelineID) else { return [] }
        return Set(ViewerSnapTargets.shownClips(in: timeline, at: time).compactMap { ShownPicture($0.clip) })
    }

    private func measure() async {
        guard let picture = mediaToMeasure else { return }
        await source.state.measure([picture], in: project)
    }

    // MARK: Drawing

    private func drawMarquee(_ rect: CGRect, in context: inout GraphicsContext) {
        let from = mapping.toView(rect.origin), to = mapping.toView(CGPoint(x: rect.maxX, y: rect.maxY))
        let path = Path(CGRect(x: from.x, y: from.y, width: to.x - from.x, height: to.y - from.y))
        context.fill(path, with: .color(Design.accent.opacity(0.12)))
        context.stroke(path, with: .color(.black.opacity(0.35)), lineWidth: 3)
        context.stroke(path, with: .color(Design.accent), lineWidth: 1)
    }

    /// The outlines and handles through `map` (the canvas's, or the
    /// loupe's), the handles hidden during a drag but in the loupe.
    private func draw(
        _ shown: Shown, _ list: [ViewerHandle], through map: ViewerMapping, inLoupe: Bool = false, in context: inout GraphicsContext
    ) {
        let drag = source.state.drag.flatMap { $0.clipID == shown.original.id ? $0 : nil }
        let pathColor = PathDrawing.color(penColor)
        for set in shown.sets {
            for outline in set.outlines(shown.context) {
                var path = Path()
                path.addLines(outline.points.map(map.toView))
                if outline.isClosed { path.closeSubpath() }
                switch outline.style {
                case .box:
                    context.stroke(path, with: .color(.black.opacity(0.35)), lineWidth: 3)
                    context.stroke(path, with: .color(Design.accent), lineWidth: 1)
                case .guide:
                    // What an effect covers: dashed, so it isn't taken for
                    // the clip's box.
                    context.stroke(path, with: .color(.black.opacity(0.35)), lineWidth: 2.5)
                    context.stroke(path, with: .color(.white.opacity(0.85)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                case .path:
                    PathDrawing.line(path, color: pathColor, in: &context)
                case .tangent:
                    PathDrawing.tangentLine(path, color: pathColor, in: &context)
                }
            }
        }
        guard !shown.context.isLocked else { return }
        let levered = drag.map { Self.worksAboutAnchor($0.handle) } ?? false
        // The lever: what a scale or a turn works about, in plain sight,
        // running off the edge toward an anchor out of view.
        // Its pointer is in the points of the display the drag is on; the
        // other display draws the clip moving, without it.
        if let drag, levered, book.began, !inLoupe, let anchor = list.first(where: { $0.id == .anchor }) {
            var lever = Path()
            lever.move(to: map.toView(anchor.place))
            lever.addLine(to: drag.pointer)
            context.stroke(lever, with: .color(.black.opacity(0.35)), lineWidth: 3)
            context.stroke(lever, with: .color(.white.opacity(0.85)), lineWidth: 1)
            // A turn hides the pointer: the lever's end stands in for it.
            if book.free != nil {
                let tip = Path(ellipseIn: CGRect(x: drag.pointer.x - 3, y: drag.pointer.y - 3, width: 6, height: 6))
                context.fill(tip, with: .color(.white))
                context.stroke(tip, with: .color(.black.opacity(0.5)), lineWidth: 1)
            }
        }
        let litPivot = levered || (drag == nil && hovered.map { id in list.contains { $0.id == id && $0.isPivot } } == true)
        // Last drawn is on top: the list is in the order a press asks
        // (`HandleHitTest`), so it is drawn from its end, and the handle
        // on top of two that meet is the one a press takes.
        for handle in list.reversed() {
            // While dragging, only the crosshair stays, for a scale or a
            // turn; the loupe shows them all, for what is near.
            // A point being dragged stays, as it is all there is to see.
            let isPoint = [HandleGlyph.round, .diamond, .vertex, .pickedVertex, .tangent].contains(handle.glyph)
            let isDraggedPoint = isPoint && handle.id == drag?.handle
            if drag != nil, !inLoupe, !(levered && handle.id == .anchor), !isDraggedPoint { continue }
            let place = map.toView(handle.place)
            let alpha = handle.isEnabled ? 1.0 : 0.4
            switch handle.glyph {
            case .square:
                let side = TransformHandles.handleSize
                let square = Path(CGRect(x: -side / 2, y: -side / 2, width: side, height: side))
                    .applying(CGAffineTransform(rotationAngle: handle.angle).concatenating(CGAffineTransform(translationX: place.x, y: place.y)))
                context.fill(square, with: .color(.white.opacity(alpha)))
                context.stroke(square, with: .color(Design.accent.opacity(alpha)), lineWidth: 1)
            case .round:
                let dot = Path(ellipseIn: CGRect(x: place.x - 4, y: place.y - 4, width: 8, height: 8))
                context.fill(dot, with: .color(.white.opacity(alpha)))
                context.stroke(dot, with: .color(Design.accent.opacity(alpha)), lineWidth: 1)
            case .diamond:
                var diamond = Path()
                diamond.move(to: CGPoint(x: place.x, y: place.y - 5))
                diamond.addLine(to: CGPoint(x: place.x + 5, y: place.y))
                diamond.addLine(to: CGPoint(x: place.x, y: place.y + 5))
                diamond.addLine(to: CGPoint(x: place.x - 5, y: place.y))
                diamond.closeSubpath()
                context.fill(diamond, with: .color(.white.opacity(alpha)))
                context.stroke(diamond, with: .color(Design.accent.opacity(alpha)), lineWidth: 1)
            case .vertex, .pickedVertex:
                PathDrawing.vertex(at: place, picked: handle.glyph == .pickedVertex, color: pathColor, alpha: alpha, in: &context)
            case .tangent:
                PathDrawing.tangentEnd(at: place, color: pathColor, alpha: alpha, in: &context)
            case .crosshair:
                var cross = Path()
                cross.move(to: CGPoint(x: place.x - 5, y: place.y))
                cross.addLine(to: CGPoint(x: place.x + 5, y: place.y))
                cross.move(to: CGPoint(x: place.x, y: place.y - 5))
                cross.addLine(to: CGPoint(x: place.x, y: place.y + 5))
                let ring = Path(ellipseIn: CGRect(x: place.x - 3, y: place.y - 3, width: 6, height: 6))
                context.stroke(cross, with: .color(.black.opacity(0.5 * alpha)), lineWidth: 3)
                context.stroke(ring, with: .color(.black.opacity(0.5 * alpha)), lineWidth: 3)
                context.stroke(cross, with: .color(.white.opacity(alpha)), lineWidth: 1)
                context.stroke(ring, with: .color(.white.opacity(alpha)), lineWidth: 1)
                if litPivot {
                    let lit = Path(ellipseIn: CGRect(x: place.x - 8, y: place.y - 8, width: 16, height: 16))
                    context.stroke(lit, with: .color(Design.accent), lineWidth: 2)
                }
            case .none:
                break
            }
        }
    }

    private static func worksAboutAnchor(_ handle: HandleID) -> Bool {
        switch handle {
        case .scale, .rotate: true
        default: false
        }
    }

    /// The drag's readout by the pointer, and the anchor's position while
    /// the pointer rests on it.
    @ViewBuilder
    private func readouts(_ shown: Shown, _ list: [ViewerHandle]) -> some View {
        if let drag = source.state.drag, drag.clipID == shown.original.id, drag.handle != .opacity, book.began {
            readoutChip(drag.readout)
                .position(chipPlace(near: drag.pointer))
        } else if let hovered, let hoverPoint, let text = list.first(where: { $0.id == hovered })?.hoverText {
            readoutChip(text)
                .position(chipPlace(near: hoverPoint))
        }
    }

    private func readoutChip(_ text: String) -> some View {
        Text(text)
            .font(Design.Typeface.numericSmall)
            .foregroundStyle(Design.textPrimary)
            .padding(.horizontal, Design.Space.close)
            .padding(.vertical, 3)
            .fixedSize()
            .beveledChip(fill: Design.Surface.overlay.color, radius: Design.Radius.control, strong: true)
            .shadow(color: .black.opacity(0.45), radius: 6, y: 2)
            .decorative()
    }

    // MARK: The loupe

    /// Its side, in points, and the hint's strip under the picture.
    private static let loupeSide = 168.0
    private static let hintHeight = 20.0

    /// The magnified view of where the drag is, by the pointer: the
    /// picture, the box and the handles enlarged, a reticle at the spot
    /// the drag has reached, and the hint about Option. Shown only on the
    /// display the drag is on.
    private func loupeView(_ shown: Shown, _ list: [ViewerHandle], _ drag: ViewerCanvasState.Drag, _ loupe: ViewerCanvasState.Loupe) -> some View {
        let side = Self.loupeSide
        // Enlarged as much as the drag is slowed, so in it the handle keeps
        // up with the pointer; kept to a picture the layer can draw.
        let widest = 12_000 / max(Double(mapping.frameSize.width) * mapping.pointsPerPixel, 1)
        let enlarged = min(FineDrag.magnification, max(widest, 1))
        let lens = ViewerMapping(
            frameSize: mapping.frameSize, wellSize: CGSize(width: side, height: side), backingScale: mapping.backingScale,
            fitMargin: 0, zoom: mapping.effectiveZoom * enlarged, center: loupe.center
        )
        let picture = lens.pictureRect
        return VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                Color.black
                ViewerLayerView(display: playback.display)
                    .frame(width: max(picture.width, 1), height: max(picture.height, 1))
                    .position(x: picture.midX, y: picture.midY)
                Canvas { context, size in
                    draw(shown, list, through: lens, inLoupe: true, in: &context)
                    // Where the drag has got to.
                    let middle = CGPoint(x: size.width / 2, y: size.height / 2)
                    var reticle = Path()
                    reticle.move(to: CGPoint(x: middle.x - 9, y: middle.y))
                    reticle.addLine(to: CGPoint(x: middle.x - 3, y: middle.y))
                    reticle.move(to: CGPoint(x: middle.x + 3, y: middle.y))
                    reticle.addLine(to: CGPoint(x: middle.x + 9, y: middle.y))
                    reticle.move(to: CGPoint(x: middle.x, y: middle.y - 9))
                    reticle.addLine(to: CGPoint(x: middle.x, y: middle.y - 3))
                    reticle.move(to: CGPoint(x: middle.x, y: middle.y + 3))
                    reticle.addLine(to: CGPoint(x: middle.x, y: middle.y + 9))
                    context.stroke(reticle, with: .color(.black.opacity(0.6)), lineWidth: 3)
                    context.stroke(reticle, with: .color(Design.accent), lineWidth: 1)
                }
            }
            .frame(width: side, height: side)
            .clipped()
            Text(loupe.optionCenters ? "Hold \u{2325} to scale from the center" : loupe.isFiner ? "Finer, with \u{2325}" : "Hold \u{2325} for finer control")
                .font(Design.Typeface.micro)
                .foregroundStyle(Design.textSecondary)
                .frame(width: side, height: Self.hintHeight)
                .background(Design.Surface.overlay.color)
        }
        .clipShape(RoundedRectangle(cornerRadius: Design.Radius.panel, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Design.Radius.panel, style: .continuous)
                .strokeBorder(Design.accent.opacity(0.8), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.5), radius: 10, y: 3)
        .position(loupePlace(near: drag.pointer))
        .decorative()
    }

    /// Above and to the right of the pointer, or wherever there is room,
    /// kept in the well and clear of the readout below the pointer.
    private func loupePlace(near point: CGPoint) -> CGPoint {
        let half = Self.loupeSide / 2, height = Self.loupeSide + Self.hintHeight
        let gap = 28.0
        let well = mapping.wellSize
        var x = Double(point.x) + gap + half
        if x + half > Double(well.width) { x = Double(point.x) - gap - half }
        var y = Double(point.y) - gap - height / 2
        if y - height / 2 < 0 { y = Double(point.y) + gap + height / 2 + 24 }
        return CGPoint(
            x: x.clamped(between: half, and: max(half, Double(well.width) - half)),
            y: y.clamped(between: height / 2, and: max(height / 2, Double(well.height) - height / 2))
        )
    }

    /// Below and to the right of the pointer, kept in the well.
    private func chipPlace(near point: CGPoint) -> CGPoint {
        CGPoint(
            x: (point.x + 60).clamped(between: 60, and: max(60, mapping.wellSize.width - 60)),
            y: (point.y + 26).clamped(between: 14, and: max(14, mapping.wellSize.height - 14))
        )
    }

    /// The opacity chip in the well's top left, and beside it, while the
    /// canvas has the keys, what the arrows change.
    private func chips(_ shown: Shown) -> some View {
        let reading = TransformHandles.reading(shown.context)
        // A fade dragged on either display shows here as it goes.
        let dragged = source.state.drag.flatMap { $0.clipID == shown.original.id && $0.handle == .opacity ? $0.readout : nil }
        let fades = shown.sets.contains { $0 is TransformHandles }
        return HStack(spacing: Design.Space.close) {
            if fades { opacityChip(shown, text: dragged ?? TransformHandles.text(of: .opacity, reading)) }
            if isFocused, let picked = picked(shown) {
                Text("\(picked.target.name) \(picked.target.value)")
                    .font(Design.Typeface.numericSmall)
                    .foregroundStyle(Design.textSecondary)
                    .padding(.horizontal, Design.Space.close)
                    .padding(.vertical, 3)
                    .beveledChip(fill: Design.Surface.overlay.color, radius: Design.Radius.control)
                    .decorative()
            }
        }
        .padding(Design.Space.group)
    }

    private func opacityChip(_ shown: Shown, text: String) -> some View {
            HStack(spacing: Design.Space.tight) {
                Image(systemName: "circle.lefthalf.filled")
                    .font(Design.Typeface.label)
                Text(text)
                    .font(Design.Typeface.numericSmall)
            }
            .foregroundStyle(Design.textPrimary)
            .padding(.horizontal, Design.Space.close)
            .padding(.vertical, 3)
            .beveledChip(fill: Design.Surface.overlay.color, radius: Design.Radius.control, strong: true)
            .opacity(refusal(for: .opacity, shown) == nil ? 1 : 0.5)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { HandleCursors.cursor(for: refusal(for: .opacity, shown) == nil ? .slide : .notAllowed).set() }
            }
            .highPriorityGesture(dragGesture(shown, forcing: .opacity))
            .help("Drag left or right to fade the clip; Shift for ten at a time, Option for a tenth")
            .accessibilityHidden(true)
    }

    // MARK: Pointer

    /// The handle or area a press at `point` (view points) lands on.
    private func hit(_ point: CGPoint, _ shown: Shown, _ list: [ViewerHandle]) -> HandleID? {
        if let handle = HandleHitTest.handle(at: point, in: list, toView: mapping.toView) { return handle.id }
        let spot = mapping.toFrame(point)
        for set in shown.sets.reversed() {
            if let area = set.area(at: spot, shown.context) { return area }
        }
        return nil
    }

    private func hover(_ phase: HoverPhase, _ shown: Shown?, _ list: [ViewerHandle]) {
        switch phase {
        case .active(let location):
            guard let shown, source.state.drag == nil else { return }
            let id = hit(location, shown, list)
            if hovered != id { hovered = id }
            if let id, list.contains(where: { $0.id == id && $0.hoverText != nil }) {
                hoverPoint = location
            } else if hoverPoint != nil {
                hoverPoint = nil
            }
            cursor(for: id, shown, list).set()
        case .ended:
            hovered = nil
            hoverPoint = nil
            NSCursor.arrow.set()
        }
    }

    /// The handles went away, perhaps from under the pointer, whose hover
    /// then never ends: the anchor's crosshair stayed over the window.
    private func leaveHover() {
        guard hovered != nil else { return }
        hovered = nil
        hoverPoint = nil
        NSCursor.arrow.set()
    }

    private func cursor(for id: HandleID?, _ shown: Shown, _ list: [ViewerHandle]) -> NSCursor {
        guard let id else { return .arrow }
        if refusal(for: id, shown) != nil { return HandleCursors.cursor(for: .notAllowed) }
        if let handle = list.first(where: { $0.id == id }) {
            return HandleCursors.cursor(for: handle.isEnabled ? handle.cursor : .notAllowed)
        }
        return HandleCursors.cursor(for: .move)
    }

    // MARK: Refusals

    /// Why a press on `handle` can't drag it, if it can't: the clip is
    /// locked, or a Keyframing effect drives the control it writes.
    private func refusal(for handle: HandleID, _ shown: Shown) -> HandleRefusal? {
        if shown.context.isLocked { return .locked }
        let context = shown.editing
        for set in shown.sets {
            if let refusal = set.refusal(for: handle, context) { return refusal }
        }
        return nil
    }

    /// Gives the notice a refused press gets; returns whether it was
    /// refused.
    private func refuse(_ handle: HandleID, _ shown: Shown) -> Bool {
        guard let refusal = refusal(for: handle, shown) else { return false }
        guard let projectState else {
            switch refusal {
            case .locked: ClipLockRefusal.signal()
            case .driven: RefusalNotice.shared.tell(RefusalReason.drivenControl)
            }
            return true
        }
        switch refusal {
        case .locked:
            projectState.onRefused(.lockedClip)
        case .driven(let keyframingID, let effectID, let controlID):
            let clip = shown.original
            projectState.onRefused(.drivenKeyframes(DrivenKeyframesEdit(
                timelineID: source.timelineID, clipID: clip.id, effectID: keyframingID,
                controlName: project.name(of: .control(effectID: effectID, controlID: controlID), in: clip),
                methodName: clip.effect(id: keyframingID)?.kind.name ?? "Keyframing",
                offersBase: clip.effect(id: keyframingID)?.showsBase(
                    width: clip.number(of: .control(effectID: effectID, controlID: controlID))?.value.values.count ?? 1
                ) ?? false
            )))
        }
        return true
    }

    // MARK: Dragging

    private func dragGesture(_ shown: Shown?, forcing forced: HandleID?) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.coordinates))
            .onChanged { value in dragChanged(value, shown, forcing: forced) }
            .onEnded { _ in dragEnded() }
    }

    private func dragChanged(_ value: DragGesture.Value, _ shown: Shown?, forcing forced: HandleID?) {
        if !book.isPressed {
            guard let shown else { return }
            isFocused = true
            book.press(at: value.startLocation)
            book.pressedWithCommand = NSEvent.modifierFlags.contains(.command)
            let list = handles(shown)
            let id = forced ?? hit(value.startLocation, shown, list)
            book.handle = id
            book.shown = shown.editing
            book.set = id.flatMap { owner(of: $0, shown, at: value.startLocation) }
            if let id, book.set != nil {
                if refuse(id, shown) || list.first(where: { $0.id == id })?.isEnabled == false { book.isDead = true }
                if !book.isDead, book.set is PathHandles { pickPoint(id, shown) }
            } else {
                // The arrow tool: a press on nothing does nothing, but for
                // ⌘ on a path's, which lets its picked points go, and a
                // drag from there, which goes round points to pick them.
                book.isDead = true
                if shown.sets.contains(where: { $0 is PathHandles }), !shown.context.isLocked,
                   let effectID = source.effectsState.selectedEffectID, let located = PathHandles.locate(effectID, shown.context) {
                    book.marquee = PointMarquee(
                        effectID: effectID, places: located.path.vertices.map { located.frame($0.point) }, start: mapping.toFrame(value.startLocation),
                        before: PathHandles.selected(shown.context, in: located.path), adds: NSEvent.modifierFlags.contains(.command),
                        picked: source.state.picked
                    )
                }
                if NSEvent.modifierFlags.contains(.command), shown.sets.contains(where: { $0 is PathHandles }),
                   let effectID = source.effectsState.selectedEffectID {
                    source.state.pickPoints([], of: effectID, count: 0)
                    if PathHandles.Part(source.state.picked) != nil { source.state.picked = .move }
                }
            }
            // Held still on a handle that is a place on the picture, the
            // press opens the loupe; the opacity chip has nothing to show,
            // and a turn gets fine by going far from the anchor instead.
            if !book.isDead, id != .opacity, !Self.isTurn(id) {
                book.hold = Task { @MainActor in
                    try? await Task.sleep(for: FineDrag.holdDelay)
                    guard !Task.isCancelled else { return }
                    openLoupe()
                }
            }
        }
        if book.marquee != nil { return marqueeDragged(to: value.location) }
        guard !book.isDead, let id = book.handle else { return }
        if !book.began {
            let moved = hypot(value.location.x - book.startView.x, value.location.y - book.startView.y)
            guard Double(moved) >= Self.slop else { return }
            // Moved first: an ordinary drag, which never opens the loupe.
            book.cancelHold()
            begin(id)
            if Self.takesPointer(id) { takePointer(at: value.location) }
        } else if book.free != nil {
            // The pointer is held still; the mouse's movement comes from
            // the book's monitor.
            return
        }
        move(to: value.location)
    }

    private static func isTurn(_ id: HandleID?) -> Bool {
        if case .rotate = id { true } else { PathPointBoxHandles.Part(id) == .turn }
    }

    /// A drag from nothing beside a selected path goes round its points:
    /// those inside are picked as it goes, with ⌘ beside those that were.
    private func marqueeDragged(to location: CGPoint) {
        guard let drag = book.marquee else { return }
        if !book.didDrag {
            guard Double(hypot(location.x - book.startView.x, location.y - book.startView.y)) >= Self.slop else { return }
            book.didDrag = true
            book.escape = DragEscape(onEscape: { cancelMarquee() })
        }
        guard book.escape != nil else { return }
        let rect = drag.rect(to: mapping.toFrame(location))
        marquee = rect
        pick(drag.points(in: rect), of: drag)
    }

    private func pick(_ points: Set<Int>, of drag: PointMarquee) {
        source.state.pickPoints(points, of: drag.effectID, count: drag.places.count)
        source.state.picked = points.min().map { PathHandles.Part.vertex($0).handle } ?? .move
    }

    /// Escape: the points picked before are again.
    private func cancelMarquee() {
        guard let drag = book.marquee else { return }
        marquee = nil
        source.state.pickPoints(drag.before, of: drag.effectID, count: drag.places.count)
        source.state.picked = drag.picked
        book.escape?.end()
        book.escape = nil
    }

    /// A turn or a scale: what works about the anchor, which a pointer
    /// held to the screen would cut short.
    private static func takesPointer(_ id: HandleID?) -> Bool {
        switch id {
        case .rotate, .scale: true
        default: false
        }
    }

    /// A turn or a scale: the pointer hides and stays put, and the drag
    /// follows the mouse's movement from here, as far as it goes.
    private func takePointer(at location: CGPoint) {
        book.takePointer(at: location) { point in move(to: point) }
    }

    /// Where the pointer shows again as a turn or a scale ends, in view
    /// points: by the zone a turn grabbed, as it has turned; on the handle
    /// a scale dragged, as far as the well goes.
    private func pointerComingBack() -> CGPoint? {
        guard let free = book.free, let drag = book.drag else { return nil }
        let well = CGRect(origin: .zero, size: mapping.wellSize)
        if Self.isTurn(drag.handle), let context = book.shown, let set = book.set,
           let pivot = set.pivot(of: drag.handle, context) {
            return FreePointer.kept(free.letGo(about: mapping.toView(pivot)), within: well)
        }
        return FreePointer.kept(mapping.toView(drag.now), within: well)
    }

    /// The press has held still on its handle: the drag begins, in the
    /// loupe.
    private func openLoupe() {
        guard book.isPressed, !book.isDead, !book.began, let id = book.handle else { return }
        book.fine = FineDrag(at: book.startView, finer: slows(NSEvent.modifierFlags, id))
        begin(id)
        // A scale in the loupe goes on past the screen's edge too.
        if Self.takesPointer(id) { takePointer(at: book.startView) }
        move(to: book.startView)
    }

    private func begin(_ id: HandleID) {
        guard var context = book.shown else { return }
        context.newTransform = TransformHandles.newTransform(for: context.clip)
        book.shown = context
        book.began = true
        book.didDrag = true
        let flags = NSEvent.modifierFlags
        var drag = HandleDrag(handle: id, start: mapping.toFrame(book.startView), shift: flags.contains(.shift))
        drag.fine = book.fine != nil
        drag.hold(option: flags.contains(.option), for: optionUse(of: id))
        book.drag = drag
        let extra = snapping ? source.patternTargets(for: id, context, at: time) : ([], [])
        book.snap = snapping ? SnapDrag(
            targets: ViewerSnapTargets.gather(
                in: project, timelineID: source.timelineID, at: time, excluding: context.clip.id, guides: showsGuides,
                visible: mapping.visibleRect, near: mapping.toFrame(book.startView), pattern: extra.0 + (book.set?.snapTargets(id, context) ?? []),
                pictureSize: { source.state.pictureSizes[$0] }
            ),
            images: extra.1,
            reach: mapping.pixelsPerPoint * SpatialSnapping.reach, commandHeld: book.pressedWithCommand
        ) : nil
        history?.beginGesture()
        projectState?.beginHold()
        book.escape = DragEscape(onEscape: { cancelDrag() })
        book.watchModifiers { flags in modifiersChanged(flags) }
    }

    /// What Option does to the handle dragged.
    private func optionUse(of id: HandleID) -> HandleOption {
        guard let set = book.set, let context = book.shown else { return .finer }
        return set.optionUse(of: id, context)
    }

    /// Whether Option slows the loupe further; for a scale from the middle
    /// it is held for that.
    private func slows(_ flags: NSEvent.ModifierFlags, _ id: HandleID) -> Bool {
        flags.contains(.option) && optionUse(of: id) != .fromCenter
    }

    private func move(to location: CGPoint) {
        guard var drag = book.drag, let context = book.shown, let set = book.set else { return }
        let flags = NSEvent.modifierFlags
        // In the loupe, Option slows the pointer further, from here on;
        // the handle set sees the drag as fine instead.
        book.fine?.setFiner(slows(flags, drag.handle), pointer: location)
        let effective = book.fine?.effective(location) ?? location
        let pivot = set.pivot(of: drag.handle, context)
        drag.move(to: mapping.toFrame(effective), about: pivot, holdingWithin: context.pixels(TransformHandles.leverMinimum))
        drag.shift = flags.contains(.shift)
        drag.fine = book.fine != nil
        drag.hold(option: flags.contains(.option), for: optionUse(of: drag.handle))
        book.snap?.setCommand(flags.contains(.command))
        book.drag = drag
        book.pointer = location
        step()
    }

    private func modifiersChanged(_ flags: NSEvent.ModifierFlags) {
        guard book.began, var drag = book.drag else { return }
        let was = drag, wasFiner = book.fine?.isFiner
        let lifts = book.snap?.setCommand(flags.contains(.command)) ?? false
        book.fine?.setFiner(slows(flags, drag.handle), pointer: book.pointer)
        drag.shift = flags.contains(.shift)
        drag.hold(option: flags.contains(.option), for: optionUse(of: drag.handle))
        guard drag != was || book.fine?.isFiner != wasFiner || lifts else { return }
        book.drag = drag
        step()
    }

    /// The drag so far, worked out from the clip before it, held to one
    /// side of the project.
    private func step() {
        guard var drag = book.drag, let context = book.shown, let set = book.set else { return }
        // With snapping off, nothing holds a joined point.
        drag.releases = book.snap == nil
        let start = context.clip
        let (edit, marks) = book.snap?.edit(drag, context, by: set) ?? (context.edit(drag, by: set), [])
        let edited = edit?.applied(to: start) ?? start
        let readout = edit?.readout
            ?? set.keyTargets(context).first(where: { $0.handle == drag.handle }).map { "\($0.name) \($0.value)" }
            ?? TransformHandles.Part(drag.handle).map { TransformHandles.text(of: $0, TransformHandles.reading(context)) }
            ?? ""
        let loupe = book.fine.map { ViewerCanvasState.Loupe(center: drag.now, isFiner: $0.isFiner, optionCenters: optionUse(of: drag.handle) == .fromCenter) }
        source.state.drag = ViewerCanvasState.Drag(
            handle: drag.handle, clipID: start.id, clip: edited, readout: readout, pointer: book.pointer, marks: marks, loupe: loupe
        )
        let binding = source.project, timelineID = source.timelineID
        let write = { binding.wrappedValue.editHandledClip(context, to: edited, in: timelineID) { $0 = edited } }
        if let projectState {
            projectState.hold(write)
            // The panel rows of what the drag changes show it as it goes.
            projectState.showHeld(start.partsChanged(to: edited))
        } else {
            write()
        }
    }

    private func dragEnded() {
        // A click on a Subject Mask's footage fixes it, as the brush
        // paints: plain adds the area, Option removes it, Shift adds the
        // object.
        if !book.didDrag, book.handle == SubjectFixHandles.area, let set = book.set as? SubjectFixHandles, let context = book.shown {
            let flags = NSEvent.modifierFlags
            let kind = SubjectFixHandles.clickKind(shift: flags.contains(.shift), option: flags.contains(.option))
            if let edit = set.click(at: mapping.toFrame(book.startView), kind: kind, context) {
                let edited = edit.applied(to: context.clip)
                source.project.wrappedValue.editHandledClip(context.clip.id, in: source.timelineID) { $0 = edited }
            }
        }
        if source.picksShapes, !book.didDrag { pickShape() }
        marquee = nil
        // A click, never dragged, picks as a click does (`PathPointPicking`).
        if let click = book.pointsOnClick, !book.didDrag {
            source.state.pickPoints(click.points, of: click.effectID, count: click.count)
            if !click.points.contains(PathHandles.Part(source.state.picked)?.vertex ?? -1) {
                source.state.picked = click.points.min().map { PathHandles.Part.vertex($0).handle } ?? .move
            }
        }
        finishDrag()
        book.release()
    }

    /// The Shape Designer: a click that lands on no handle picks the shape
    /// there; with Shift it joins those picked, or leaves them. One in a
    /// group picks all of it, and a second click it alone. One on nothing
    /// lets all of them go.
    private func pickShape() {
        guard let context = book.shown else { return }
        if let id = book.handle, let set = book.set, set.handles(context).contains(where: { $0.id == id && $0.zone == nil }) { return }
        let stack = context.clip.effects
        guard let id = stack.shape(at: mapping.toFrame(book.startView), reach: 6 * mapping.pixelsPerPoint, context) else {
            guard ClickKeys.current.isDisjoint(with: [.command, .shift]) else { return }
            source.state.shapePicks.clear()
            source.effectsState.select(effect: nil)
            return
        }
        let group = stack.withShapeGroups([id]), whole = stack.map(\.id).filter(group.contains)
        if ClickKeys.current.contains(.shift) {
            source.state.shapePicks.clickAll(whole, adding: true, extending: false, in: stack.map(\.id))
        } else if whole.count > 1, source.state.shapePicks.items != group {
            source.state.shapePicks.clickAll(whole, adding: false, extending: false, in: whole)
        } else {
            source.state.shapePicks.click(id)
        }
        let next = source.state.shapePicks.contains(id) ? id : source.state.shapePicks.ordered(in: stack.map(\.id)).last
        if let next, next != source.effectsState.selectedEffectID { source.effectsState.select(effect: next) }
    }

    /// The outlines of the shapes picked beside the one with the handles.
    private func drawPickedShapes(_ shown: Shown, in context: inout GraphicsContext) {
        let picks = source.state.shapePicks, stack = shown.context.clip.effects
        guard source.picksShapes, picks.items.count > 1 else { return }
        let origin = mapping.toView(.zero), scale = mapping.pointsPerPixel
        let toView = CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: origin.x, ty: origin.y)
        for index in stack.indices where picks.contains(stack[index].id) && stack[index].id != source.effectsState.selectedEffectID {
            guard let outline = stack.shapeOutline(at: index, shown.context) else { continue }
            let path = Path(outline).applying(toView)
            context.stroke(path, with: .color(.black.opacity(0.35)), lineWidth: 3)
            context.stroke(path, with: .color(Design.accent), lineWidth: 1)
        }
    }

    // MARK: Picking a path's points

    /// A press on a path's point picks as `PathPointPicking` says: the
    /// points a drag moves now, and what a click leaves for the release.
    private func pickPoint(_ id: HandleID, _ shown: Shown) {
        guard case .vertex(let index)? = PathHandles.Part(id), let effectID = source.effectsState.selectedEffectID,
              let located = PathHandles.locate(effectID, shown.context)
        else { return }
        let count = located.path.vertices.count
        let press = PathPointPicking.press(
            on: index, picked: PathHandles.selected(shown.context, in: located.path),
            command: NSEvent.modifierFlags.contains(.command)
        )
        source.state.picked = id
        source.state.pickPoints(press.points, of: effectID, count: count)
        book.pointsOnClick = (effectID, count, press.onClick)
        book.shown?.picked = id
        book.shown?.pickedPoints = press.points
    }

    /// ⌘A picks every point of the selected path, while the viewer has the
    /// keys and the path's handles show.
    private func selectAllKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard isFocused, flags == .command, event.charactersIgnoringModifiers?.lowercased() == "a" else { return false }
        return pickAllPoints()
    }

    @discardableResult
    private func pickAllPoints() -> Bool {
        guard let shown = resolve(), shown.sets.contains(where: { $0 is PathHandles }),
              let effectID = source.effectsState.selectedEffectID, let located = PathHandles.locate(effectID, shown.context),
              !located.path.isEmpty
        else { return false }
        let count = located.path.vertices.count
        if PathHandles.Part(source.state.picked) == nil { source.state.picked = PathHandles.Part.vertex(0).handle }
        source.state.pickPoints(Set(0..<count), of: effectID, count: count)
        return true
    }

    /// VoiceOver's way to ⌘-click a point: it joins the points picked, or
    /// leaves them.
    private func togglePicked(_ handle: HandleID, _ shown: Shown) {
        guard case .vertex(let index)? = PathHandles.Part(handle), let effectID = source.effectsState.selectedEffectID,
              let located = PathHandles.locate(effectID, shown.context)
        else { return }
        var points = PathHandles.selected(shown.context, in: located.path)
        if points.contains(index) { points.remove(index) } else { points.insert(index) }
        source.state.pickPoints(points, of: effectID, count: located.path.vertices.count)
    }

    /// The drag let go: its last step goes to the project, as one undo.
    private func finishDrag() {
        guard book.began, let start = book.shown?.clip else { return }
        let edited = source.state.drag?.clip ?? start
        SnapMarkDrawing.announce(source.state.drag?.marks ?? [], from: start, to: edited)
        book.endDrag(pointerTo: pointerComingBack())
        projectState?.endHold()
        // A drag let go (`ProjectState.letGo`) has written it already.
        if project.handledClip(start.id, in: source.timelineID) != edited {
            // Only what the drag changed: the clip may have been written
            // from elsewhere since the drag began.
            if let context = book.shown {
                source.project.wrappedValue.editHandledClip(context, to: edited, in: source.timelineID) { $0 = $0.applyingDrag(from: start, to: edited) }
            }
        }
        source.state.drag = nil
        let history = self.history
        Task { @MainActor in history?.endGesture() }
    }

    /// Escape: everything goes back as it was, a Transform the drag added
    /// included, and the rest of the press drags nothing.
    private func cancelDrag() {
        guard book.began, let start = book.shown?.clip else { return }
        book.endDrag(pointerTo: pointerComingBack())
        book.isDead = true
        projectState?.endHold()
        if project.handledClip(start.id, in: source.timelineID) != start {
            source.project.wrappedValue.editHandledClip(start.id, in: source.timelineID) { $0 = start }
        }
        source.state.drag = nil
        let history = self.history
        Task { @MainActor in history?.endGesture() }
    }

    /// A double-click on the crosshair puts the anchor back at the middle
    /// of the picture, keeping the picture still.
    private func doubleClick(at location: CGPoint, _ shown: Shown?) {
        guard let shown, hit(location, shown, handles(shown)) == .anchor, !refuse(.anchor, shown),
              let edit = owner(of: .anchor, shown)?.reset(.anchor, shown.editing)
        else { return }
        apply(edit, shown)
    }

    // MARK: Keys

    private func handleKey(_ press: KeyPress, _ shown: Shown?) -> KeyPress.Result {
        guard let shown else { return .ignored }
        if press.key == .escape {
            // During a drag Escape is the drag's (`DragEscape`); otherwise
            // the keys go back to the timeline.
            isFocused = false
            return .handled
        }
        if press.key == .tab {
            let targets = keyTargets(shown)
            let current = picked(shown).flatMap { picked in targets.firstIndex { $0.target.handle == picked.target.handle } }
            guard let next = TabStep.next(after: current, of: targets.count, back: press.modifiers.contains(.shift)) else { return .ignored }
            source.state.picked = targets[next].target.handle
            return .handled
        }
        let direction: NudgeDirection
        switch press.key {
        case .leftArrow: direction = .left
        case .rightArrow: direction = .right
        case .upArrow: direction = .up
        case .downArrow: direction = .down
        default: return .ignored
        }
        let step: NudgeStep = press.modifiers.contains(.shift) ? .large : press.modifiers.contains(.option) ? .fine : .normal
        guard let picked = picked(shown) else { return .ignored }
        nudge(picked.target.handle, on: picked.set, direction, step, shown)
        return .handled
    }

    /// H shows or hides the handles while the viewer or the timeline has
    /// the keys (`KeyPressMonitor` leaves it alone while text is typed).
    private func toggleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.isDisjoint(with: [.command, .control, .option, .shift]),
              event.charactersIgnoringModifiers?.lowercased() == "h",
              activePanel.map({ $0.current == .viewer || $0.current == .timeline }) ?? true
        else { return false }
        showsHandles.toggle()
        return true
    }

    /// One press of an arrow key, or a VoiceOver adjustment: an edit of its
    /// own, as a nudge on the tone graph is.
    private func nudge(
        _ handle: HandleID, on set: any ViewerHandleSet, _ direction: NudgeDirection, _ step: NudgeStep, _ shown: Shown
    ) {
        guard book.drag == nil, !refuse(handle, shown), let edit = set.nudge(handle, direction, step: step, shown.stepping) else { return }
        apply(edit, shown)
    }

    private func reset(_ handle: HandleID, on set: any ViewerHandleSet, _ shown: Shown) {
        guard !refuse(handle, shown), let edit = set.reset(handle, shown.stepping) else { return }
        apply(edit, shown)
    }

    private func perform(_ action: HandleAction, on handle: HandleID, _ shown: Shown) {
        guard !refuse(handle, shown), let edit = action.edit(shown.editing) else { return }
        apply(edit, shown)
        if edit.actionName == "Remove Point" { SnapMarkDrawing.tellReleased(shown.original.joinCount - edit.applied(to: shown.original).joinCount) }
    }

    private func apply(_ edit: HandleEdit, _ shown: Shown) {
        // The arrows slide what is held along its line.
        let edited = shown.context.held(edit.applied(to: shown.original))
        guard edited != shown.original else { return }
        var context = shown.context
        context.clip = shown.original
        source.project.wrappedValue.editHandledClip(context, to: edited, in: source.timelineID) { $0 = edited }
    }

    // MARK: VoiceOver

    /// Each thing a drag can change, as an adjustable element over the box
    /// (or the points): increment and decrement are the arrow keys'
    /// nudges, with named actions for the ten-fold steps and Reset, and
    /// any more the set offers.
    @ViewBuilder
    private func accessibilityElements(_ shown: Shown) -> some View {
        let box = boxRect(shown)
        let elements = keyTargets(shown).flatMap { entry in entry.target.axes.map { (set: entry.set, target: entry.target, axis: $0) } }
        ZStack {
            ForEach(Array(elements.enumerated()), id: \.offset) { _, element in
                self.element(element.axis, of: element.target, on: element.set, shown)
            }
        }
        .frame(width: max(box.width, 1), height: max(box.height, 1))
        .position(x: box.midX, y: box.midY)
    }

    private func element(_ axis: HandleAxis, of target: HandleKeyTarget, on set: any ViewerHandleSet, _ shown: Shown) -> some View {
        let handle = target.handle
        return Color.clear
            .accessibilityElement()
            .accessibilityLabel(axis.name)
            .accessibilityValue(axis.value)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: nudge(handle, on: set, axis.increment, .normal, shown)
                case .decrement: nudge(handle, on: set, axis.decrement, .normal, shown)
                @unknown default: break
                }
            }
            .accessibilityActions {
                Button(axis.larger.increment) { nudge(handle, on: set, axis.increment, .large, shown) }
                Button(axis.larger.decrement) { nudge(handle, on: set, axis.decrement, .large, shown) }
                Button("Reset") { reset(handle, on: set, shown) }
                if let index = shown.context.movedIndex(handle, by: set, in: shown.original), shown.original.effects[index].hasJoins {
                    Button("Release Join") {
                        apply(HandleEdit(change: { $0.effects[index].releaseHolds() }, readout: "", actionName: "Release Join"), shown)
                    }
                }
                if set is PathHandles {
                    let picked = PathHandles.Part(handle).map { shown.context.pickedPoints.contains($0.vertex) } ?? false
                    Button(picked ? "Remove from Picked Points" : "Add to Picked Points") { togglePicked(handle, shown) }
                    Button("Pick All Points") { pickAllPoints() }
                }
                ForEach(Array(target.actions.enumerated()), id: \.offset) { _, action in
                    Button(action.name) { perform(action, on: handle, shown) }
                }
            }
    }

    /// The box's bounds in the well, where VoiceOver's elements are.
    private func boxRect(_ shown: Shown) -> CGRect {
        let outlined = shown.sets.flatMap { $0.outlines(shown.context) }.flatMap(\.points)
        let points = (outlined.isEmpty ? handles(shown).map(\.place) : outlined).map(mapping.toView)
        guard let first = points.first else { return .zero }
        var rect = CGRect(origin: first, size: .zero)
        for point in points.dropFirst() { rect = rect.union(CGRect(origin: point, size: .zero)) }
        // Points alone are a spot: room round them for VoiceOver's frame.
        return rect.insetBy(dx: -12, dy: -12).intersection(CGRect(origin: .zero, size: mapping.wellSize))
    }
}

/// What a press on the canvas has led to so far: kept by reference, since
/// the gesture's steps, the modifier monitor and Escape all reach it.
@MainActor
private final class HandleDragBook {
    private(set) var isPressed = false
    var startView = CGPoint.zero
    var handle: HandleID?
    /// The context the press found, with the clip from before the drag.
    var shown: HandleContext?
    /// The set the pressed handle belongs to, which edits it.
    var set: (any ViewerHandleSet)?
    /// While the press holds still: opens the loupe when it is up.
    var hold: Task<Void, Never>?
    /// The loupe, once a held press has opened it.
    var fine: FineDrag?
    /// A turn's pointer, while the system's is hidden and held still.
    private(set) var free: FreePointer?
    /// The press drags nothing: it hit nothing, was refused, or Escape
    /// cancelled it.
    var isDead = false
    var began = false
    var drag: HandleDrag?
    /// What the drag can catch on, with snapping on.
    var snap: SnapDrag?
    /// Command was down as the press began, when it picks points together.
    var pressedWithCommand = false
    var pointer = CGPoint.zero
    var escape: DragEscape?
    private var monitor: EventMonitor?
    private var onFlags: ((NSEvent.ModifierFlags) -> Void)?
    private var mouseMonitor: EventMonitor?
    private var onMouse: ((CGPoint) -> Void)?
    /// The system pointer's place on the screens (`NSEvent.mouseLocation`,
    /// y up) as the drag took it, for putting it back.
    private var grabbedOnScreen = CGPoint.zero

    /// A drag began during this press.
    var didDrag = false
    /// The points of a path a click, if it isn't dragged, leaves picked
    /// (`PathPointPicking`).
    var pointsOnClick: (effectID: UUID, count: Int, points: Set<Int>)?
    /// The press landed on nothing beside a path: a drag from it goes
    /// round the path's points.
    var marquee: PointMarquee?

    func press(at point: CGPoint) {
        isPressed = true
        startView = point
        pointer = point
        isDead = false
        began = false
        didDrag = false
        pointsOnClick = nil
        marquee = nil
    }

    /// Calls `onChange` as Shift or Option is pressed or let go, with the
    /// pointer still.
    func watchModifiers(_ onChange: @escaping (NSEvent.ModifierFlags) -> Void) {
        stopWatching()
        onFlags = onChange
        monitor = EventMonitor(.flagsChanged) { [weak self] event in
            self?.onFlags?(event.modifierFlags.intersection(.deviceIndependentFlagsMask))
            return false
        }
    }

    private func stopWatching() {
        monitor?.stop()
        monitor = nil
        onFlags = nil
    }

    func cancelHold() {
        hold?.cancel()
        hold = nil
    }

    /// Hides the pointer and holds it still, and calls `onMove` with the
    /// drag's point as the mouse moves, from `location` on, unbounded.
    func takePointer(at location: CGPoint, onMove: @escaping (CGPoint) -> Void) {
        guard free == nil else { return }
        free = FreePointer(at: location)
        grabbedOnScreen = NSEvent.mouseLocation
        onMouse = onMove
        mouseMonitor = EventMonitor(.leftMouseDragged) { [weak self] event in
            guard let self, var free = self.free else { return false }
            free.move(dx: Double(event.deltaX), dy: Double(event.deltaY))
            self.free = free
            onMouse?(free.location)
            return false
        }
        NSCursor.hide()
        CGAssociateMouseAndMouseCursorPosition(0)
    }

    /// Shows the pointer again, at `place` in view points when given.
    private func givePointerBack(to place: CGPoint?) {
        guard let free else { return }
        mouseMonitor?.stop()
        mouseMonitor = nil
        onMouse = nil
        if let place {
            // View points run y down from the grab; the screens' y up from
            // the bottom of the main one; the warp's y down from its top.
            let x = grabbedOnScreen.x + (place.x - free.grabbed.x)
            let y = grabbedOnScreen.y - (place.y - free.grabbed.y)
            let height = NSScreen.screens.first?.frame.height ?? 0
            CGWarpMouseCursorPosition(CGPoint(x: x, y: height - y))
        }
        CGAssociateMouseAndMouseCursorPosition(1)
        NSCursor.unhide()
        self.free = nil
    }

    /// The drag is over; the press goes on until the button comes up. A
    /// turn's pointer shows again at `pointerTo`.
    func endDrag(pointerTo: CGPoint? = nil) {
        givePointerBack(to: pointerTo)
        cancelHold()
        fine = nil
        escape?.end()
        escape = nil
        stopWatching()
        began = false
        drag = nil
        snap = nil
        isDead = true
    }

    /// The button came up: ready for the next press.
    func release() {
        endDrag()
        isPressed = false
        isDead = false
        handle = nil
        shown = nil
        set = nil
        marquee = nil
    }

    isolated deinit {
        hold?.cancel()
        givePointerBack(to: nil)
    }
}
