import AppKit
import CoreMedia
import SwiftUI

/// Trace on the viewer's canvas (see docs/mask-designer.md, "Tracing an
/// outline"): a click begins an outline, and the line from it follows the
/// pointer along the drawn lines, past the viewer's edge too; a click fixes
/// a point, as at a corner or the tip of a lock of hair. Clicking the first
/// point closes it along the line, a double-click straight back, and
/// everything within it is the shape of the Path Mask picked in the effects
/// panel, or of a new one on the selected clip. Return finds the rest of the
/// way round and shows it dashed: Return again takes it, clicks begun and
/// ended on it correct a stretch, Escape lets it go. Next Drawing finds the
/// mask's outline on the next drawing and shows it the same way.
struct TraceOverlay: View {
    let source: ViewerHandlesSource
    let mapping: ViewerMapping
    let time: CMTime
    let playback: PlaybackModel
    let showsOtherPicture: Bool

    @AppStorage(Preferences.penColor) private var penColor = Preferences.defaultPenColor
    @AppStorage(Preferences.traceReach) private var storedReach = TraceTool.defaultReach
    @AppStorage(Preferences.traceClickSnap) private var storedSnap = TraceTool.defaultSnap
    @AppStorage(Preferences.traceSensitivity) private var sensitivity = InkTrace.defaultSensitivity
    @AppStorage(Preferences.traceLineWidth) private var lineWidth = InkTrace.defaultLineWidth
    @Environment(ProjectState.self) private var projectState: ProjectState?
    @Environment(\.projectHistory) private var history
    @Environment(ActivePanel.self) private var activePanel: ActivePanel?
    /// How the outline being traced, or shown, joins the mask picked.
    @State private var join: MaskCombining?
    /// The drawing the outline shown was carried from, kept for one
    /// traced again in its place.
    @State private var carriedFrom: CMTime?
    @State private var pointer: CGPoint?
    /// The brush's reach where the pointer is, in the picture's pixels,
    /// and where in the picture that is: smaller near other lines and
    /// turns (`InkTrace.reach(at:heading:most:)`).
    @State private var brush: (reach: Double, at: CGPoint)?
    @State private var notice: String?
    /// The click count of the last press, as AppKit counted it: by the
    /// time the press's gesture ends, its event may be gone.
    @State private var pressCount = 1
    @FocusState private var isFocused: Bool

    private static let keys: Set<KeyEquivalent> = [.return, .escape]
    private static let sizeKeys: Set<KeyEquivalent> = ["[", "]"]

    private var model: TraceModel { source.state.trace }
    private var project: EditingProject { source.project.wrappedValue }
    private var reach: Double { TraceTool.held(storedReach) }
    /// How far a click moves onto a line, in the picture's pixels.
    private var clickSnap: Double {
        min(reach, storedSnap.clamped(between: TraceTool.snaps.lowerBound, and: TraceTool.snaps.upperBound) / max(mapping.pointsPerPixel, 1e-6))
    }

    /// Paused on the timeline's picture, as the pen needs.
    private var isLive: Bool {
        !playback.isPlaying && playback.skimTime == nil && !playback.isTapeScrubbing && !showsOtherPicture
            && project.timeline(id: source.timelineID) != nil
    }

    private var setting: PenTool.Setting {
        PenTool.Setting(
            timelineID: source.timelineID, time: time, selection: source.selection,
            selectedEffectID: source.effectsState.selectedEffectID, shownUpTo: source.effectsState.showUpTo?.effectID,
            locked: projectState?.lockedClipIDs ?? [], designedMask: source.designedMask
        )
    }

    /// The mask picked, whose outline shows, goes on to the next drawing
    /// and snaps to lines.
    private var aim: TraceTool.Aim? { aim(nil) }

    private func aim(_ join: MaskCombining?) -> TraceTool.Aim? { try? TraceTool.aim(in: project, setting, adding: join).get() }

    /// The proposal, on the frame it is for.
    private var proposal: TraceModel.Proposal? { model.proposal.flatMap { $0.time == time ? $0 : nil } }

    /// What the picture that is traced depends on.
    private struct Place: Equatable {
        var time: CMTime
        var isLive: Bool
        var clipID: UUID?
        var effectID: UUID?
    }

    private var place: Place {
        Place(time: time, isLive: isLive, clipID: source.selection?.timelineClipID, effectID: source.effectsState.selectedEffectID)
    }

    /// What the lines shown over the picture depend on; nil shows none.
    private struct Lines: Equatable {
        var place: Place
        var tuning: InkTrace.Tuning
    }

    private var lines: Lines? {
        guard isLive, model.showsLines || model.isTuning else { return nil }
        return Lines(place: place, tuning: InkTrace.Tuning(lineWidth: lineWidth, sensitivity: sensitivity))
    }

    var body: some View {
        let live = isLive
        let aim = live ? aim : nil
        ZStack(alignment: .topLeading) {
            if live {
                Canvas { context, _ in draw(aim, in: &context) }.decorative()
                chip
            }
        }
        .frame(width: mapping.wellSize.width, height: mapping.wellSize.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .allowsHitTesting(live)
        // A press is a click where it is let go; moved while down, it moves
        // the pointer as moving without it does.
        .viewerPress(
            onChanged: { value in
                source.state.isTracePressed = true
                pointerMoved(to: value.location)
            },
            onEnded: { value in
                source.state.isTracePressed = false
                clicked(at: value.location, count: pressCount)
            },
            onCancelled: { source.state.isTracePressed = false }
        )
        .onContinuousHover { phase in
            if case .active(let location) = phase { pointerMoved(to: location) } else if model.clicking == nil { pointer = nil }
        }
        // Past the viewer's edge, where hover isn't seen.
        .background(WindowPointerMonitor(
            isActive: live, followsMoves: model.clicking != nil, onMove: { pointerMoved(to: $0) }, onPress: { pressCount = $0 }
        ))
        .focusable(live)
        .focusEffectDisabled()
        .focused($isFocused)
        .claimsKeys(Self.keys, while: $isFocused)
        .onKeyPress(keys: Self.keys) { key($0) }
        .background(KeyClaim(keys: Self.sizeKeys, isActive: takesSizeKeys, onOutsidePress: {}))
        // Delete takes back the last point; SwiftUI's key presses don't
        // see it, so it is heard here, and claimed while there is one.
        .background(KeyClaim(keys: [.delete, .deleteForward], isActive: takesSizeKeys && model.clicking != nil, onOutsidePress: {}))
        .background(KeyPressMonitor(handler: { sizeKey($0) || deleteKey($0) }, takesClaimedKeys: true))
        // Before the project's undo, or the Mask Designer's.
        .background(TraceUndo(
            canUndo: { undoes() }, canRedo: { redoes() }, undo: { undo(through: $0) }, redo: { redo(through: $0) },
            undoTitle: { model.canUndo(at: time) ? "Undo Trace Click" : nil }, redoTitle: { model.canRedo(at: time) ? "Redo Trace Click" : nil }
        ))
        // The picture and its lines are ready by the time a click needs them.
        .task(id: place) {
            // real time: the playhead rests before its frame is read.
            guard live, (try? await Task.sleep(for: .milliseconds(120))) != nil, let aim = self.aim else { return }
            await model.prepare(aim, timelineID: source.timelineID, at: time)
        }
        .task(id: lines) {
            guard lines != nil, let aim = self.aim else { return model.hideLines() }
            await model.showLines(aim, timelineID: source.timelineID, at: time)
        }
        .onChange(of: model.request) { _, request in
            guard let request else { return }
            model.request = nil
            guard isLive else { return }
            switch request {
            case .take: take()
            case .takeAndGoOn: take(goingOn: true)
            case .next: next()
            case .snap: snap()
            }
        }
        .onChange(of: time) { _, time in
            if let waiting = model.proposal, waiting.time != time { model.drop() }
        }
        .onChange(of: source.selection?.timelineClipID) { _, _ in model.drop() }
        .onDisappear {
            source.state.isTracePressed = false
            model.drop()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Trace")
        .accessibilityValue(model.clicking != nil ? "Tracing" : proposal == nil ? "No outline" : "Outline found, not yet used")
        .accessibilityHint("Click on a drawn outline, then click round it to mask what is within it. Without clicks, draw a rough mask with the pen, then Snap Mask to Lines.")
        .accessibilityHidden(!live)
        .accessibilityActions {
            if proposal != nil {
                Button("Use Outline") { take() }
                Button("Let Outline Go") { model.drop() }
            }
            if model.clicking != nil {
                Button("Find the Rest of the Outline") { findTheRest() }
                Button("Take Back the Last Point") { model.takeBack() }
            }
            Button("Snap Mask to Lines") { snap() }
            Button("Find on Next Drawing") { next() }
        }
    }

    // MARK: Drawing

    private func draw(_ aim: TraceTool.Aim?, in context: inout GraphicsContext) {
        let color = PathDrawing.color(penColor)
        func line(_ points: [CGPoint]) -> Path {
            var path = Path()
            guard let aim else { return path }
            path.addLines(points.map { mapping.toView(aim.toFrame($0)) })
            return path
        }
        if let shown = model.shownLines, shown.time == time, let aim {
            // The picture's corners in the view say how it lies there.
            let size = CGSize(width: shown.image.width, height: shown.image.height)
            let o = mapping.toView(aim.toFrame(.zero)), x = mapping.toView(aim.toFrame(CGPoint(x: size.width, y: 0)))
            let y = mapping.toView(aim.toFrame(CGPoint(x: 0, y: size.height)))
            var over = context
            over.concatenate(CGAffineTransform(
                a: (x.x - o.x) / size.width, b: (x.y - o.y) / size.width, c: (y.x - o.x) / size.height, d: (y.y - o.y) / size.height,
                tx: o.x, ty: o.y
            ))
            let rect = CGRect(origin: .zero, size: size)
            over.clipToLayer { $0.draw(Image(decorative: shown.image, scale: 1), in: rect) }
            over.fill(Path(rect), with: .color(color.opacity(0.85)))
        }
        if let proposal {
            // Its two ends met, whichever part they are in.
            var rest = proposal.rest
            if let first = proposal.outline.first { rest.append(first) }
            if let last = proposal.traced.last { rest.insert(last, at: 0) }
            let dashed = line(rest)
            context.stroke(dashed, with: .color(.black.opacity(0.5)), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
            context.stroke(dashed, with: .color(color), style: StrokeStyle(lineWidth: 1.75, lineCap: .butt, lineJoin: .round, dash: [6, 4]))
            if !proposal.traced.isEmpty { PathDrawing.line(line(proposal.traced), color: color, in: &context) }
        } else if model.clicking == nil, let outline = aim?.outline {
            var points = TraceTool.points(along: outline)
            if let first = points.first { points.append(first) }
            PathDrawing.line(line(points), color: color, in: &context)
        }
        if let clicking = model.clicking, clicking.time == time {
            for way in clicking.ways { PathDrawing.line(line(TraceModel.points(way)), color: color, in: &context) }
            if model.live.count > 1 { PathDrawing.line(line(model.live), color: color, in: &context) }
            for point in clicking.points {
                let at = view(point, aim), side = 6.0
                let square = Path(CGRect(x: at.x - side / 2, y: at.y - side / 2, width: side, height: side))
                context.fill(square, with: .color(.white))
                context.stroke(square, with: .color(color), lineWidth: 1.5)
            }
            if let first = clicking.points.first, !clicking.ways.isEmpty, !clicking.corrects, let pointer,
               TraceTool.distance(pointer, view(first, aim)) <= closing {
                PathDrawing.closingRing(at: view(first, aim), color: color, in: &context)
            }
        }
        if let pointer, let at = aim.flatMap({ picture(pointer, $0) }), let lands = model.landing(of: at, at: time, snap: clickSnap) {
            // Where a click here puts its point.
            let spot = view(lands, aim), side = 5.0
            let mark = Path(ellipseIn: CGRect(x: spot.x - side / 2, y: spot.y - side / 2, width: side, height: side))
            context.fill(mark, with: .color(color))
            context.stroke(mark, with: .color(.white), lineWidth: 1)
        }
        if let pointer {
            let width = 2 * (brush?.reach ?? reach) * mapping.pointsPerPixel
            let circle = Path(ellipseIn: CGRect(x: pointer.x - width / 2, y: pointer.y - width / 2, width: width, height: width))
            context.stroke(circle, with: .color(.black.opacity(0.6)), lineWidth: 3)
            context.stroke(circle, with: .color(.white), lineWidth: 1)
        }
    }

    /// How near its first point a click closes an outline, in view points.
    private var closing: Double { 12 }

    /// A place in the picture, in the view.
    private func view(_ point: CGPoint, _ aim: TraceTool.Aim?) -> CGPoint {
        mapping.toView(aim?.toFrame(CGPoint(x: point.x + 0.5, y: point.y + 0.5)) ?? point)
    }
    @ViewBuilder private var chip: some View {
        if let text = notice ?? hint {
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

    private var hint: String? {
        if model.isWorking { return "Finding the outline…" }
        if let clicking = model.clicking {
            if clicking.corrects { return "Click round the stretch that is wrong, then double-click on the outline again" }
            return clicking.ways.isEmpty
                ? "Move along the outline; click at corners and tips"
                : "Click the first point to close, or double-click to close straight; Return finds the rest"
        }
        if let proposal {
            if proposal.from != nil, !proposal.isSure {
                return "Only \(Int(proposal.onLine * 100))% of this is on lines: click on it round what is wrong, then press Return"
            }
            return "Return uses this outline; click on it round any part that is wrong"
        }
        guard let aim else { return "Select a clip to trace on" }
        return aim.outline == nil ? "Click on a drawn outline to trace it" : nil
    }

    private func show(notice text: String) {
        notice = text
        AccessibilityNotification.Announcement(text).post()
        Task { @MainActor in
            // real time: how long the notice stays on screen.
            try? await Task.sleep(for: .seconds(2.5))
            if notice == text { notice = nil }
        }
    }

    // MARK: Clicking

    private func picture(_ point: CGPoint, _ aim: TraceTool.Aim) -> CGPoint? { aim.toPicture(mapping.toFrame(point)) }

    private func pointerMoved(to location: CGPoint) {
        pointer = location
        guard let aim, let at = picture(location, aim) else { return }
        let heading = brush.map { CGVector(dx: at.x - $0.at.x, dy: at.y - $0.at.y) }
        brush = (model.reach(at: at, heading: heading, at: time, most: reach), at)
        guard model.clicking != nil else { return }
        model.move(to: at, reach: reach)
    }

    /// A click, the second of a double-click with `count` 2.
    private func clicked(at location: CGPoint, count: Int) {
        guard isLive else { return }
        isFocused = true
        pointer = location
        if model.clicking == nil {
            guard count == 1 else { return }
            // Clicks begun on an outline waiting are about that one.
            if model.proposal == nil {
                let flags = ClickKeys.current
                join = MaskDrawing.joining(shift: flags.contains(.shift), option: flags.contains(.option), picked: source.state.maskJoin)
            }
            guard case .success = TraceTool.aim(in: project, setting, adding: join) else { return refuse() }
            carriedFrom = proposal?.from
        }
        guard let aim, let at = picture(location, aim) else { return }
        let earlier = carriedFrom
        model.click(
            count >= 2 ? .double : .single, at: at, aim: aim, timelineID: source.timelineID, at: time, reach: reach, snap: clickSnap,
            closing: closing / max(mapping.pointsPerPixel, 1e-6),
            onLoop: { path, _ in keep(path, from: earlier) }, onNothing: { show(notice: $0) }
        )
    }

    private func findTheRest() {
        model.findTheRest(onNothing: { show(notice: $0) })
    }

    // MARK: Taking it

    /// `path` as the mask's shape here, one undo step.
    private func keep(_ path: FreePath, from earlier: CMTime? = nil, goingOn: Bool = false) {
        guard let aim = aim(earlier == nil ? join : nil) else { return refuse() }
        let steps = model.past, joined = join
        join = nil
        model.drop()
        let edited = TraceTool.project(of: aim, tracing: path, from: earlier, timelineID: source.timelineID)
        history?.nameNextStep("Trace Outline")
        source.project.wrappedValue = edited
        model.finish(steps, at: time, project: edited, join: joined, carriedFrom: earlier)
        if let made = aim.made {
            source.state.select?(TimelineSelection(timelineID: source.timelineID, layerID: made.layerID, timelineClipID: made.clipID))
            source.effectsState.select(effect: made.effectID)
        }
        AccessibilityNotification.Announcement("Outline traced").post()
        if goingOn { model.request = .next }
    }

    private func take(goingOn: Bool = false) {
        guard let proposal else { return }
        model.take(
            proposal, reach: reach, onLoop: { keep($0, from: proposal.from, goingOn: goingOn) }, onNothing: { show(notice: $0) }
        )
    }

    /// The mask's outline, found on the next drawing, where the playhead
    /// goes.
    private func next() {
        guard let aim else { return refuse() }
        guard let outline = aim.outline else { return show(notice: "Trace an outline first, or pick a Path Mask in the effects panel.") }
        guard let timeline = project.timeline(id: source.timelineID),
              let clip = project.clipAndLayer(aim.target.clipID, in: source.timelineID)?.clip
        else { return }
        model.carry(
            outline, aim: aim, timelineID: source.timelineID, at: time, frame: timeline.frameDuration, before: clip.endOffset, reach: reach,
            onFound: { found in
                source.playhead.time = found
                playback.seek(to: found)
            },
            onNothing: { show(notice: $0) }
        )
    }

    /// The mask's own outline moved onto the lines near it: the way to a
    /// trace without clicks, from a mask drawn by the pen's keys.
    private func snap() {
        guard let aim else { return refuse() }
        guard let outline = aim.outline else { return show(notice: "Pick a Path Mask with a shape in the effects panel to snap it.") }
        join = nil
        model.snap(
            TraceTool.points(along: outline), aim: aim, timelineID: source.timelineID, at: time, reach: reach,
            onLoop: { keep($0) }, onNothing: { show(notice: $0) }
        )
    }

    private func refuse() {
        guard case .failure(let refusal) = TraceTool.aim(in: project, setting) else { return }
        switch refusal {
        case .nothingToMask: show(notice: "Select a clip to trace on.")
        case .locked: if let projectState { projectState.onRefused(.lockedClip) } else { ClipLockRefusal.signal() }
        case .driven: RefusalNotice.shared.tell(RefusalReason.drivenControl)
        }
    }

    // MARK: Undo

    /// Whether undo is about the outline: the last click on it, or the
    /// outline just taken, whose clicks come back as it goes.
    private func undoes() -> Bool {
        isLive && takesSizeKeys && (model.canUndo(at: time) || model.undoReopens(projectState?.value, at: time))
    }

    private func redoes() -> Bool { isLive && takesSizeKeys && (model.canRedo(at: time) || model.redoTakes(at: time)) }

    /// `projects` undoes what the project's, or the designer's, undo is at.
    private func undo(through projects: () -> Void) {
        if model.canUndo(at: time) {
            model.undo()
            AccessibilityNotification.Announcement("Trace click undone").post()
            return
        }
        let before = projectState?.value
        projects()
        // Refused, the outline is still there.
        guard projectState?.value != before, let finished = model.reopen() else { return }
        join = finished.join
        carriedFrom = finished.carriedFrom
    }

    private func redo(through projects: () -> Void) {
        if model.canRedo(at: time) {
            model.redo()
            AccessibilityNotification.Announcement("Trace click redone").post()
            return
        }
        let before = projectState?.value
        projects()
        if projectState?.value != before { model.retaken() }
    }

    // MARK: Keys

    private func key(_ press: KeyPress) -> KeyPress.Result {
        guard isLive else { return .ignored }
        switch press.key {
        case .return:
            if model.clicking != nil { findTheRest() } else if proposal != nil { take(goingOn: press.modifiers.contains(.shift)) } else { return .ignored }
        case .escape:
            if model.clicking != nil {
                model.cancelClicking()
            } else if model.proposal != nil || model.isWorking {
                model.drop()
            } else {
                source.state.pick(.arrow)
            }
        default:
            return .ignored
        }
        return .handled
    }

    private func deleteKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard event.keyCode == 51 || event.keyCode == 117, flags.isDisjoint(with: [.command, .control, .option]), takesSizeKeys,
              model.clicking != nil
        else { return false }
        model.takeBack()
        return true
    }

    private var takesSizeKeys: Bool { (activePanel?.current ?? .viewer) == .viewer }

    private func sizeKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.isDisjoint(with: [.command, .control, .option]), takesSizeKeys,
              let key = event.charactersIgnoringModifiers, key == "[" || key == "]"
        else { return false }
        storedReach = key == "]" ? TraceTool.larger(than: reach) : TraceTool.smaller(than: reach)
        return true
    }
}

/// Trace's controls in the viewer's rail: taking the outline shown, and the
/// next drawing. How it traces is in the Tool Options (`TraceSettings`).
struct TraceControls: View {
    let model: TraceModel

    var body: some View {
        HStack(spacing: Design.Space.close) {
            if model.proposal != nil {
                Button("Use Outline") { model.request = .take }
                    .help("Mask what the outline goes round (Return)")
                Button { model.drop() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.icon)
                    .help("Let the outline go (Esc)")
                    .accessibilityLabel("Let Outline Go")
            } else {
                Button("Next Drawing") { model.request = .next }
                    .help("Find the mask's outline on the next drawing")
            }
        }
        .controlSize(.small)
        .disabled(model.isWorking)
    }
}
