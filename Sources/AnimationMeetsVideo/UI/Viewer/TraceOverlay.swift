import AppKit
import CoreMedia
import SwiftUI

/// Trace on the viewer's canvas (see docs/mask-designer.md, "Tracing an
/// outline"): a drag roughly along a drawn outline finds the line and
/// follows it. Closed, everything within it is the shape of the Path Mask
/// picked in the effects panel, or of a new one on the selected clip. Let
/// go partway, the rest of the way round is found and shown dashed: Return
/// takes it, another drag corrects it, Escape lets it go. Next Drawing
/// finds the mask's outline on the next drawing and shows it the same way.
struct TraceOverlay: View {
    let source: ViewerHandlesSource
    let mapping: ViewerMapping
    let time: CMTime
    let playback: PlaybackModel
    let showsOtherPicture: Bool

    @AppStorage(Preferences.penColor) private var penColor = Preferences.defaultPenColor
    @AppStorage(Preferences.traceReach) private var storedReach = TraceTool.defaultReach
    @Environment(ProjectState.self) private var projectState: ProjectState?
    @Environment(\.projectHistory) private var history
    @Environment(ActivePanel.self) private var activePanel: ActivePanel?
    /// The drag so far, in view points.
    @State private var drag: [CGPoint] = []
    /// How the outline being traced, or shown, joins the mask picked.
    @State private var join: MaskCombining?
    @State private var pointer: CGPoint?
    /// The drag was refused, or Escape ended it.
    @State private var isDead = false
    @State private var notice: String?
    @FocusState private var isFocused: Bool

    private static let keys: Set<KeyEquivalent> = [.return, .escape]
    private static let sizeKeys: Set<KeyEquivalent> = ["[", "]"]

    private var model: TraceModel { source.state.trace }
    private var project: EditingProject { source.project.wrappedValue }
    private var reach: Double { TraceTool.held(storedReach) }

    /// Paused on the timeline's picture, as the pen needs.
    private var isLive: Bool {
        !playback.isPlaying && playback.skimTime == nil && !playback.isTapeScrubbing && !showsOtherPicture
            && project.timeline(id: source.timelineID) != nil
    }

    private var setting: PenTool.Setting {
        PenTool.Setting(
            timelineID: source.timelineID, time: time, selection: source.selection,
            selectedEffectID: source.effectsState.selectedEffectID, shownUpTo: source.effectsState.showUpTo?.effectID,
            locked: projectState?.lockedClipIDs ?? []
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
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { moved($0) }
                .onEnded { _ in ended() }
        )
        .onContinuousHover { phase in
            if case .active(let location) = phase { pointer = location } else { pointer = nil }
        }
        .focusable(live)
        .focusEffectDisabled()
        .focused($isFocused)
        .claimsKeys(Self.keys, while: $isFocused)
        .onKeyPress(keys: Self.keys) { key($0) }
        .background(KeyClaim(keys: Self.sizeKeys, isActive: takesSizeKeys, onOutsidePress: {}))
        .background(KeyPressMonitor(handler: { sizeKey($0) }, takesClaimedKeys: true))
        // The picture and its lines are ready by the time a drag needs them.
        .task(id: Place(time: time, isLive: live, clipID: source.selection?.timelineClipID, effectID: source.effectsState.selectedEffectID)) {
            // real time: the playhead rests before its frame is read.
            guard live, (try? await Task.sleep(for: .milliseconds(120))) != nil, let aim = self.aim else { return }
            await model.prepare(aim, timelineID: source.timelineID, at: time)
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
        .accessibilityValue(proposal == nil ? "No outline" : "Outline found, not yet used")
        .accessibilityHint("Drag along a drawn outline to mask what is within it. Without a drag, draw a rough mask with the pen, then Snap Mask to Lines.")
        .accessibilityHidden(!live)
        .accessibilityActions {
            if proposal != nil {
                Button("Use Outline") { take() }
                Button("Let Outline Go") { model.drop() }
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
        if let proposal {
            // Its two ends met, whichever part they are in.
            var rest = proposal.rest
            if let first = proposal.outline.first { rest.append(first) }
            if let last = proposal.traced.last { rest.insert(last, at: 0) }
            let dashed = line(rest)
            context.stroke(dashed, with: .color(.black.opacity(0.5)), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
            context.stroke(dashed, with: .color(color), style: StrokeStyle(lineWidth: 1.75, lineCap: .butt, lineJoin: .round, dash: [6, 4]))
            if !proposal.traced.isEmpty { PathDrawing.line(line(proposal.traced), color: color, in: &context) }
        } else if drag.isEmpty, let outline = aim?.outline {
            var points = TraceTool.points(along: outline)
            if let first = points.first { points.append(first) }
            PathDrawing.line(line(points), color: color, in: &context)
        }
        if !drag.isEmpty {
            var rough = Path()
            rough.addLines(drag)
            context.stroke(
                rough, with: .color(.white.opacity(0.28)),
                style: StrokeStyle(lineWidth: max(2, 2 * reach * mapping.pointsPerPixel), lineCap: .round, lineJoin: .round)
            )
            if model.live.count > 1 { PathDrawing.line(line(model.live), color: color, in: &context) }
            if let first = drag.first, TraceTool.closes(drag, near: closing) { PathDrawing.closingRing(at: first, color: color, in: &context) }
        }
        if let pointer {
            let width = 2 * reach * mapping.pointsPerPixel
            let circle = Path(ellipseIn: CGRect(x: pointer.x - width / 2, y: pointer.y - width / 2, width: width, height: width))
            context.stroke(circle, with: .color(.black.opacity(0.6)), lineWidth: 3)
            context.stroke(circle, with: .color(.white), lineWidth: 1)
        }
    }

    /// How near its start a drag closes, in view points.
    private var closing: Double { max(12, reach * mapping.pointsPerPixel) }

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
        guard drag.isEmpty else { return nil }
        if let proposal {
            if proposal.from != nil, !proposal.isSure {
                return "Only \(Int(proposal.onLine * 100))% of this is on lines: drag along what is wrong, then press Return"
            }
            return "Return uses this outline; drag along any part that is wrong"
        }
        guard let aim else { return "Select a clip to trace on" }
        return aim.outline == nil ? "Drag along a drawn outline" : nil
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

    // MARK: Dragging

    private func moved(_ value: DragGesture.Value) {
        guard !isDead else { return }
        if drag.isEmpty {
            isFocused = true
            // A drag on an outline waiting is about that one.
            if model.proposal == nil {
                let flags = ClickKeys.current
                join = MaskDrawing.joining(shift: flags.contains(.shift), option: flags.contains(.option), picked: source.state.maskJoin)
            }
            guard case .success = TraceTool.aim(in: project, setting, adding: join) else {
                refuse()
                isDead = true
                return
            }
            source.state.isTracePressed = true
            drag = [value.startLocation]
        }
        pointer = value.location
        // Points closer than two of the view add nothing.
        guard let last = drag.last, TraceTool.distance(last, value.location) >= 2 else { return }
        drag.append(value.location)
        guard let aim else { return }
        model.follow(drag.compactMap { picture($0, aim) }, aim: aim, timelineID: source.timelineID, at: time, reach: reach)
    }

    private func picture(_ point: CGPoint, _ aim: TraceTool.Aim) -> CGPoint? { aim.toPicture(mapping.toFrame(point)) }

    private func ended() {
        let drawn = drag
        drag = []
        source.state.isTracePressed = false
        defer { isDead = false }
        guard !isDead, let aim, TraceTool.length(of: drawn) >= 8 else {
            // A click takes the outline shown.
            if !isDead, let proposal, let aim, let at = drawn.first.flatMap({ picture($0, aim) }),
               let nearest = TraceTool.nearest(at, on: proposal.outline), nearest.distance <= reach {
                take()
            }
            return
        }
        let points = drawn.compactMap { picture($0, aim) }
        let near = reach * 1.5
        if let proposal {
            if let corrected = TraceTool.correcting(proposal.outline, with: points, near: near) {
                propose(corrected, aim, from: proposal.from)
            } else if !proposal.traced.isEmpty {
                let joined = TraceTool.carryingOn(proposal.traced, with: points, near: near)
                run(joined, closed: TraceTool.closes(joined, near: near), aim)
            } else {
                run(points, closed: TraceTool.closes(drawn, near: closing), aim, from: proposal.from)
            }
        } else {
            run(points, closed: TraceTool.closes(drawn, near: closing), aim)
        }
    }

    private func run(_ points: [CGPoint], closed: Bool, _ aim: TraceTool.Aim, from earlier: CMTime? = nil) {
        model.finish(
            points, closed: closed, aim: aim, timelineID: source.timelineID, at: time, reach: reach, from: earlier,
            onLoop: { keep($0, from: earlier) }, onNothing: { show(notice: $0) }
        )
    }

    /// A corrected outline, whole, shown again to be taken.
    private func propose(_ outline: [CGPoint], _ aim: TraceTool.Aim, from earlier: CMTime?) {
        model.proposal = TraceModel.Proposal(traced: outline, onLine: 1, time: time, from: earlier)
    }

    // MARK: Taking it

    /// `path` as the mask's shape here, one undo step.
    private func keep(_ path: FreePath, from earlier: CMTime? = nil, goingOn: Bool = false) {
        guard let aim = aim(earlier == nil ? join : nil) else { return refuse() }
        join = nil
        model.drop()
        let edited = TraceTool.project(of: aim, tracing: path, from: earlier, timelineID: source.timelineID)
        history?.nameNextStep("Trace Outline")
        source.project.wrappedValue = edited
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
    /// trace without a drag, from a mask drawn by the pen's keys.
    private func snap() {
        guard let aim else { return refuse() }
        guard let outline = aim.outline else { return show(notice: "Pick a Path Mask with a shape in the effects panel to snap it.") }
        join = nil
        run(TraceTool.points(along: outline), closed: true, aim)
    }

    private func refuse() {
        guard case .failure(let refusal) = TraceTool.aim(in: project, setting) else { return }
        switch refusal {
        case .nothingToMask: show(notice: "Select a clip to trace on.")
        case .locked: if let projectState { projectState.onRefused(.lockedClip) } else { ClipLockRefusal.signal() }
        case .driven: RefusalNotice.shared.tell(RefusalReason.drivenControl)
        }
    }

    // MARK: Keys

    private func key(_ press: KeyPress) -> KeyPress.Result {
        guard isLive else { return .ignored }
        if press.key == .return {
            guard proposal != nil else { return .ignored }
            take(goingOn: press.modifiers.contains(.shift))
        } else if !drag.isEmpty {
            drag = []
            isDead = true
            source.state.isTracePressed = false
            model.drop()
        } else if model.proposal != nil || model.isWorking {
            model.drop()
        } else {
            source.state.pick(.arrow)
        }
        return .handled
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

/// Trace's controls in the viewer's rail: which side of the line it ends
/// on, how far it looks for lines and how wide they are, and what to do
/// with the outline found.
struct TraceControls: View {
    let model: TraceModel

    @AppStorage(Preferences.traceEdge) private var edge = InkTrace.Edge.withLine
    @AppStorage(Preferences.traceReach) private var storedReach = TraceTool.defaultReach
    @AppStorage(Preferences.traceLineWidth) private var lineWidth = InkTrace.defaultLineWidth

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
            Menu {
                Picker("Edge", selection: $edge) {
                    ForEach(InkTrace.Edge.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.inline)
                Picker("Widest Line", selection: $lineWidth) {
                    Text("Fine (4 px)").tag(4.0)
                    Text("Normal (8 px)").tag(InkTrace.defaultLineWidth)
                    Text("Bold (16 px)").tag(16.0)
                    Text("Heavy (28 px)").tag(28.0)
                }
                .pickerStyle(.inline)
                Divider()
                Button("Snap Mask to Lines") { model.request = .snap }
            } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Which side of the line the mask ends on, and how wide the lines are")
            .accessibilityLabel("Trace Settings")
            .accessibilityValue(edge.name)
            Slider(
                value: Binding(get: { TraceTool.held(storedReach) }, set: { storedReach = TraceTool.held($0) }), in: TraceTool.reaches
            )
            .frame(width: 70)
            .help("How far from your drag a line is looked for, in the frame's pixels: [ and ] change it while the viewer is active")
            .accessibilityLabel("Trace Reach")
            .accessibilityValue("\(Int(TraceTool.held(storedReach))) pixels")
        }
        .controlSize(.small)
        .disabled(model.isWorking)
    }
}
