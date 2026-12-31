import CoreMedia
import SwiftUI

/// The Mask Designer (docs/mask-designer.md): a card along the bottom of
/// the editor, under the viewer it leaves working, for one Combined Mask.
/// Along the top, playing and looping, stepping by frame and by drawing, how
/// the viewer shows the mask; then a picture of each of the shot's drawings
/// (`MaskDrawingStrip`); below, the ways to add a part (`MaskAddBar`) and
/// the mask's settings and parts with their keyframes, as the effects panel
/// lists them (`list`). A mask with nothing in it has only the ways to
/// start one (`MaskStart`). Shapes are drawn with the viewer's own tools and
/// handles, and what doesn't apply to the part picked isn't shown.
struct MaskDesigner<List: View>: View {
    let hud: KeyframeGraphHUDs
    let design: MaskDesign
    let timelineID: UUID
    let effects: EffectsPanelState
    let canvas: ViewerCanvasState
    let playhead: PlayheadState
    @ViewBuilder let list: () -> List

    @Environment(RenderScheduler.self) private var renderer: RenderScheduler?
    @Environment(ActivePanel.self) private var activePanel: ActivePanel?
    /// A drawing being looked for.
    @State private var stepping: Task<Void, Never>?
    @State private var isStepping = false
    @State private var picture: MaskPicture?

    private var project: EditingProject { hud.project }
    private var clip: TimelineClip? { project.clipAndLayer(design.clipID, in: timelineID)?.clip }
    private var timeline: Timeline? { project.timeline(id: timelineID) }

    /// The part picked, which Solo and Only Here are about.
    private var part: Effect? { design.part(effects.selectedEffectID, in: project, timelineID: timelineID) }
    private var isEmpty: Bool { clip?.effects.everyMaskPart(of: design.maskID).isEmpty ?? true }

    /// The part the next outline drawn is a shape of, by name.
    private var redrawing: String? {
        guard let redrawing = canvas.redrawing, let part, part.id == redrawing.effectID, playhead.time == redrawing.time else { return nil }
        return part.displayName
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            if clip?.effect(id: design.maskID) != nil {
                MaskDrawingStrip(hud: hud, design: design, timelineID: timelineID, part: part)
                Groove()
                otherMasks
                if isEmpty {
                    MaskStart(canvas: canvas, make: make)
                } else {
                    MaskAddBar(canvas: canvas, redrawing: redrawing, make: make)
                    Groove()
                    list()
                }
            } else {
                Text("This mask is no longer on the clip.")
                    .font(Design.Typeface.label)
                    .foregroundStyle(Design.textTertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Design.Surface.base.color)
        .toolEdge(.maskDesigner)
        .background(KeyPressMonitor(handler: toolKey))
        .onChange(of: effects.selectedEffectID) { _, _ in canvas.redrawing = nil }
        .onDisappear { stepping?.cancel() }
    }

    // MARK: Making parts

    /// Picks the tool that draws one, or puts it down again, or adds the
    /// effect that finds it, beside the part picked, in its region.
    private func make(_ way: MaskMaking) {
        switch way {
        case .draw(let tool, let shape):
            let wasPicked = way.isPicked(in: canvas)
            if let shape { canvas.marquee = shape }
            canvas.pick(wasPicked ? .arrow : tool)
            // The keys are the picture's: Return, Escape and the arrows.
            activePanel?.current = .viewer
        case .find(let kind):
            canvas.pick(.arrow)
            var added: UUID?
            hud.history?.nameNextStep("Add \(kind.name)")
            hud.onEdit { added = $0.addMaskPart(kind, to: design.maskID, within: part?.part?.within, ofClip: design.clipID, in: timelineID) }
            guard let added else { return }
            effects.expandedParts.insert(added)
            effects.select(effect: added)
        }
    }

    /// The drawing tools' own keys while the designer is worked in; the
    /// viewer hears them itself while it is.
    private func toolKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard activePanel?.current == .sidePanel, flags.isSubset(of: .shift), !DragEscape.isActive, !ValueDragSession.isActive,
              let typed = event.charactersIgnoringModifiers?.lowercased(),
              let tool = ViewerTool.allCases.first(where: { $0.key.map { String($0.letter) == typed && $0.shift == flags.contains(.shift) } ?? false }),
              canvas.offers(tool)
        else { return false }
        canvas.pick(canvas.tool == tool ? .arrow : tool)
        return true
    }

    /// The clip's masks that are effects of their own, outside this one, and
    /// a button to make them parts of it.
    @ViewBuilder private var otherMasks: some View {
        let others = gathered(in: project)?.1.combined.filter { $0 != design.maskID }.count ?? 0
        if others > 0 {
            HStack(spacing: Design.Space.step) {
                Text(others == 1 ? "Another mask on this clip isn\u{2019}t part of this one." : "\(others) other masks on this clip aren\u{2019}t part of this one.")
                    .font(Design.Typeface.label)
                    .foregroundStyle(Design.textSecondary)
                Button(others == 1 ? "Bring It In" : "Bring Them In", action: bringIn)
                    .controlSize(.small)
                    .help("Make the keys and masks in this clip\u{2019}s stack parts of this mask, to work on them here. What is cut stays the same.")
                    .accessibilityLabel(others == 1 ? "Bring In Other Mask" : "Bring In Other Masks")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Design.Space.group)
            .padding(.vertical, Design.Space.tight)
            Groove()
        }
    }

    private func gathered(in project: EditingProject) -> (EditingProject, MaskGathering)? {
        var edited = project
        let others = clip?.effects.stackMasks.map(\.id).filter { $0 != design.maskID } ?? []
        guard !others.isEmpty else { return nil }
        return edited.gatherMasks(others, into: design.maskID, onClip: design.clipID, in: timelineID).map { (edited, $0) }
    }

    private func bringIn() {
        guard let others = clip?.effects.stackMasks.map(\.id).filter({ $0 != design.maskID }), let made = gathered(in: project)?.1 else { return }
        hud.history?.nameNextStep("Bring In Masks")
        hud.onEdit { $0.gatherMasks(others, into: design.maskID, onClip: design.clipID, in: timelineID) }
        effects.select(effect: design.maskID)
        if let told = made.told { RefusalNotice.shared.tell(told) } else { AccessibilityNotification.Announcement("Masks brought in").post() }
    }

    /// The bar every designer of an effect has, whose Play and loop are how
    /// a mask is checked against what it follows.
    private var toolbar: some View {
        EffectDesignerBar(
            hud: hud, tone: .maskDesigner, key: KeyframeDesignerKey(timelineID: timelineID, clipID: design.clipID),
            showsTime: clip?.effect(id: design.maskID) == nil
        ) {
            steps
            // Nothing is cut yet, so there is only the picture to see.
            if !isEmpty {
                Groove(axis: .vertical).frame(height: 18)
                views
            }
            if part != nil {
                Groove(axis: .vertical).frame(height: 18)
                Toggle("Solo", isOn: Binding(get: { design.isSolo }, set: { design.isSolo = $0 }))
                    .toggleStyle(.button)
                    .fixedSize()
                    .help("Show only the picked part, with what is in it, in the viewer")
                // In a menu where the bar hasn't room for them.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Design.Space.step) { drawingControls.toggleStyle(.button) }
                        .fixedSize()
                    Menu("This Drawing") { drawingControls }
                        .fixedSize()
                        .help("What to do with the mask on the drawing shown")
                }
                .layoutPriority(1)
            }
        }
    }

    private var views: some View {
        Picker("View", selection: Binding(get: { design.view }, set: { design.view = $0 })) {
            Text("Result").tag(SubjectMaskView.result)
            Text("Matte").tag(SubjectMaskView.matte)
            Text("Over Picture").tag(SubjectMaskView.overlay)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .help("What the viewer shows while this is open: the cut picture, the matte in black and white, or the matte tinted over the picture. Renders and exports always have the result.")
        .accessibilityLabel("Viewer Shows")
    }

    /// What is done to the picked part on the drawing at the playhead: what
    /// can be, of its kind.
    @ViewBuilder private var drawingControls: some View {
        if part?.isDrawnMask == true {
            Button("Redraw", action: redraw)
                .disabled(isStepping)
                .help("Give the picked part a shape of its own from this drawing on: draw it again, or adjust it. The one before holds until here.")
        }
        if shownSource.flatMap({ part?.shapeBlendsToNext(at: $0) }) != nil { blendToggle }
        Button("Only Here", action: countOnlyHere)
            .disabled(isStepping)
            .help("Count the picked part on this drawing alone: its Amount holds at 0% before and after it")
    }

    private var blendToggle: some View {
        let time = shownSource
        let blends = time.flatMap { part?.shapeBlendsToNext(at: $0) }
        return Toggle("Blend to Next", isOn: Binding(get: { blends ?? false }, set: { on in
            guard let part, let time else { return }
            hud.history?.nameNextStep(on ? "Blend to Next" : "Hold Shape")
            hud.onEdit { $0.setShape(of: part.id, blendsToNext: on, at: time, ofClip: design.clipID, in: timelineID) }
        }))
        .help("Ease this shape into the picked part's next one, as for a mask that follows a pan, rather than hold it until then")
    }

    private var steps: some View {
        HStack(spacing: 0) {
            step("backward.end", "Previous Drawing", "Go back to where a drawing began: footage on twos or threes holds each for several frames") { goToDrawing(later: false) }
                .disabled(isStepping)
            step("chevron.left", "Previous Frame", "Back a frame") { goByFrame(-1) }
            step("chevron.right", "Next Frame", "On a frame") { goByFrame(1) }
            step("forward.end", "Next Drawing", "Go on to the next frame that shows another drawing") { goToDrawing(later: true) }
                .disabled(isStepping)
            if isStepping { ProgressView().controlSize(.mini).padding(.leading, Design.Space.tight) }
        }
    }

    private func step(_ symbol: String, _ name: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(.icon)
            .help("\(name): \(help)")
            .accessibilityLabel(name)
    }

    // MARK: Stepping

    /// The time parked at, on a frame, held in the clip.
    private func now(_ clip: TimelineClip, _ timeline: Timeline) -> CMTime {
        CMTimeMaximum(clip.startOffset, CMTimeMinimum(timeline.snappedToFrame(playhead.time), CMTimeSubtract(clip.endOffset, timeline.frameDuration)))
    }

    private func goByFrame(_ frames: Int32) {
        guard let clip, let timeline else { return }
        let to = CMTimeAdd(timeline.snappedToFrame(playhead.time), CMTimeMultiply(timeline.frameDuration, multiplier: frames))
        hud.onSeek(CMTimeMaximum(clip.startOffset, CMTimeMinimum(to, CMTimeSubtract(clip.endOffset, timeline.frameDuration))))
    }

    /// The picture the mask cuts, kept while what is above the mask is as
    /// it was.
    private func source() -> MaskPicture? {
        guard let made = MaskPicture(before: design.maskID, ofClip: design.clipID, in: timelineID, of: project, copies: renderer?.viewerCopies.index) else { return nil }
        if let picture, picture.matches(made) { return picture }
        picture = made
        return made
    }

    private func look(_ work: @escaping @MainActor () async -> Void) {
        stepping?.cancel()
        isStepping = true
        stepping = Task {
            await work()
            if !Task.isCancelled { isStepping = false }
        }
    }

    private func goToDrawing(later: Bool) {
        guard let clip, let timeline, let source = source() else { return }
        let at = now(clip, timeline)
        look {
            let found = later
                ? await source.nextDrawing(after: at, frame: timeline.frameDuration, before: clip.endOffset)?.time
                : await source.previousDrawing(before: at, frame: timeline.frameDuration, from: clip.startOffset)
            guard !Task.isCancelled else { return }
            if let found { hud.onSeek(found) } else {
                AccessibilityNotification.Announcement(later ? "No other drawing after this one" : "This is the first drawing").post()
            }
        }
    }

    /// The drawing at the playhead (`TimelineClip.sourceSpan`).
    private func drawing(at: CMTime, _ clip: TimelineClip, _ timeline: Timeline, _ source: MaskPicture) async -> (shows: CMTime, from: CMTime, to: CMTime?)? {
        let frame = timeline.frameDuration
        guard let start = await source.drawingStart(at: at, frame: frame, from: clip.startOffset) else { return nil }
        let next = await source.nextDrawing(after: at, frame: frame, before: clip.endOffset)?.time
        guard !Task.isCancelled else { return nil }
        return clip.sourceSpan(ofDrawingFrom: start, to: next, frame: frame)
    }

    /// The picked part on the drawing at the playhead alone.
    private func countOnlyHere() {
        guard let part, let clip, let timeline, let source = source() else { return }
        let at = now(clip, timeline)
        look {
            guard let found = await drawing(at: at, clip, timeline, source) else { return }
            hud.history?.nameNextStep("Only Here")
            hud.onEdit { $0.countPart(part.id, onlyFrom: found.from, to: found.to, ofClip: clip.id, in: timelineID) }
            AccessibilityNotification.Announcement("\(part.displayName) counts on this drawing alone").post()
        }
    }

    /// The picked part's shape from this drawing on, and the playhead at
    /// its first frame, where adjusting it changes that shape.
    private func redraw() {
        guard let part, let clip, let timeline, let source = source() else { return }
        let at = now(clip, timeline)
        look {
            guard let found = await drawing(at: at, clip, timeline, source) else { return }
            hud.history?.nameNextStep("Redraw")
            hud.onEdit { $0.redrawShape(of: part.id, at: found.from, ofClip: clip.id, in: timelineID) }
            if found.shows != playhead.time { hud.onSeek(found.shows) }
            if part.kind == .pathMask { canvas.redrawing = .init(effectID: part.id, time: found.shows) }
            AccessibilityNotification.Announcement("\(part.displayName) has a shape of its own from this drawing on").post()
        }
    }

    private var shownSource: CMTime? {
        guard let clip, let timeline else { return nil }
        return clip.shownSourceTime(atTimelineTime: now(clip, timeline), frame: timeline.frameDuration)
    }
}
