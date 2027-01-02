import AppKit
import CoreMedia
import SwiftUI

/// The brush over the viewer's picture (docs/subject-mask.md, "The
/// brush"): with a clip's Subject Mask selected in the effects panel, a
/// stroke adds what it covers to the subject, or takes it away into the
/// background, as the ⊕ and ⊖ under the viewer say (`brushMode`, add
/// unless picked otherwise); Option held as it starts turns it the other
/// way. Each stroke is a fix to the frame of the footage shown, for every
/// frame of its drawing, and the scene is made again with it.
///
/// It paints only while the effect's View shows the matte (Matte, or
/// Matte Over Picture), or for a part in the Mask Designer, the designer's:
/// on Result what a stroke changes can't be seen, so the chip offers to
/// show it instead. A circle the brush's size, with a
/// plus or a minus, follows the pointer; [ and ] change the size while the
/// viewer is the active panel (the timeline's loop takes them otherwise).
struct SubjectBrushOverlay: View {
    let source: ViewerHandlesSource
    let mapping: ViewerMapping
    let time: CMTime
    let playback: PlaybackModel
    let showsOtherPicture: Bool

    @AppStorage(Preferences.subjectBrushSize) private var storedSize = SubjectBrush.defaultSize
    @Environment(ProjectState.self) private var projectState: ProjectState?
    @Environment(ActivePanel.self) private var activePanel: ActivePanel?
    @State private var notice: String?

    /// The keys that change the size.
    static let sizeKeys: Set<KeyEquivalent> = ["[", "]"]

    /// Whether [ and ] change the brush's size rather than the loop's
    /// ends: while the brush is picked and the viewer is the active panel.
    /// A viewer in a window with no panels (the external display's) has
    /// them while the brush is picked.
    nonisolated static func takesSizeKeys(tool: ViewerTool, activePanel: EditorPanel?) -> Bool {
        tool == .brush && (activePanel ?? .viewer) == .viewer
    }

    private var size: Double { SubjectBrush.held(storedSize) }
    private var project: EditingProject { source.project.wrappedValue }

    /// The Subject Mask the brush paints the fixes of.
    private struct Target {
        var clip: TimelineClip
        var effectID: UUID
        var isLocked: Bool
        /// The footage's matte here is made, which says where its pixels
        /// are: until it is, nothing can be painted.
        var isReady: Bool
        /// The viewer shows the matte, so what a stroke changes can be
        /// seen; on Result nothing is painted.
        var showsMatte: Bool
        /// The Mask Designer, where the mask is a part of the one in it:
        /// its view is what shows, and a part's own View nothing.
        var design: MaskDesign?

        var canPaint: Bool { !isLocked && isReady && showsMatte }
    }

    var body: some View {
        let target = resolve()
        ZStack(alignment: .topLeading) {
            BrushStrokes(
                width: size * mapping.pointsPerPixel, canPaint: target?.canPaint ?? false,
                shown: source.state.brushPaints,
                startingMode: {
                    NSEvent.modifierFlags.contains(.option) ? source.state.brushMode.flipped : source.state.brushMode
                },
                isPressed: { source.state.isBrushPressed = $0 }
            ) { points, mode in
                if let target { painted(points, mode: mode, on: target) }
            }
            chip(target)
        }
        .frame(width: mapping.wellSize.width, height: mapping.wellSize.height, alignment: .topLeading)
        // Option turns the brush the other way while held: the pointer's
        // sign and the rail's ⊕ and ⊖ follow it.
        .background(FlagsMonitor { flags in setFlipped(flags.contains(.option)) })
        .onAppear { setFlipped(NSEvent.modifierFlags.contains(.option)) }
        .background(KeyClaim(
            keys: Self.sizeKeys,
            isActive: Self.takesSizeKeys(tool: source.state.tool, activePanel: activePanel?.current),
            onOutsidePress: {}
        ))
        .background(KeyPressMonitor(handler: { sizeKey($0) }, takesClaimedKeys: true))
        .onDisappear {
            source.state.isBrushPressed = false
            setFlipped(false)
        }
        .accessibilityElement()
        .accessibilityLabel("Subject Mask Brush")
        .accessibilityValue("\(source.state.brushMode.name), size \(Int(size)) pixels")
        .accessibilityHint(accessibilityHint(target))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: storedSize = SubjectBrush.larger(than: size)
            case .decrement: storedSize = SubjectBrush.smaller(than: size)
            @unknown default: break
            }
        }
        .accessibilityAction(named: "Add to Mask at Fix Point") { dabAtFixPoint(.brushIn, target) }
        .accessibilityAction(named: "Remove from Mask at Fix Point") { dabAtFixPoint(.brushOut, target) }
        .accessibilityActions {
            if let target, !target.isLocked, !target.showsMatte {
                Button(Self.showMatteName) { showMatte(on: target) }
            }
        }
    }

    private func setFlipped(_ flipped: Bool) {
        if source.state.isBrushFlipped != flipped { source.state.isBrushFlipped = flipped }
    }

    private func accessibilityHint(_ target: Target?) -> String {
        guard let target else { return Self.noTargetText }
        if !target.showsMatte { return Self.hiddenMatteText }
        let mode = source.state.brushMode
        return "Drag to \(mode == .add ? "add to" : "remove from") the mask; Option \(mode == .add ? "removes" : "adds")"
    }

    // MARK: What it paints

    private static let noTargetText = "Select a Subject Mask in the effects panel to paint its fixes"
    private static let hiddenMatteText = "The matte is hidden, as the View is Result, so painting is off until it shows"
    private static let showMatteName = "Show Matte Over Picture"

    private func resolve() -> Target? {
        guard !playback.isPlaying, playback.skimTime == nil, !playback.isTapeScrubbing, !showsOtherPicture,
              let selection = source.selection, selection.timelineID == source.timelineID,
              let effectID = source.effectsState.selectedEffectID,
              let found = project.clipAndLayer(selection.timelineClipID, in: source.timelineID),
              found.layer.plays(found.clip), time >= found.clip.startOffset, time < found.clip.endOffset,
              let effect = found.clip.effect(id: effectID), effect.kind == .subjectMask
        else { return nil }
        let ready = SubjectFixAiming.aim(
            of: found.clip, in: source.timelineID, at: time, project: project, follows: effect.subjectFollows
        ) != nil
        let design = source.state.designing.brushesMask ? source.state.designing.design : nil
        return Target(
            clip: found.clip, effectID: effectID,
            isLocked: projectState?.lockedClipIDs.contains(found.clip.id) ?? false, isReady: ready,
            showsMatte: (design?.view ?? effect.subjectView) != .result, design: design
        )
    }

    @ViewBuilder
    private func chip(_ target: Target?) -> some View {
        if notice == nil, !playback.isPlaying, let target, !target.isLocked, !target.showsMatte {
            // Painting where it can't be seen makes no sense: the way to
            // see it, a click away.
            HStack(spacing: Design.Space.step) {
                Text("The matte is hidden (View: Result)")
                    .font(Design.Typeface.label)
                    .foregroundStyle(Design.textPrimary)
                Button(Self.showMatteName) { showMatte(on: target) }
                    .controlSize(.small)
                    .help(
                        target.design == nil
                            ? "Set the Subject Mask's View to Matte Over Picture, which tints red what it cuts, so painting shows. Set it back to Result when done."
                            : "Set the Mask Designer to Over Picture, which tints red what the mask cuts, so painting shows"
                    )
            }
            .padding(.horizontal, Design.Space.step)
            .padding(.vertical, Design.Space.tight)
            .beveledChip(fill: Design.Surface.overlay.color, radius: Design.Radius.control, strong: true)
            .frame(width: mapping.wellSize.width, alignment: .center)
            .padding(.top, Design.Space.group)
            .accessibilityHidden(true)
        } else if let text = notice ?? chipText(target) {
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

    private func chipText(_ target: Target?) -> String? {
        guard !playback.isPlaying else { return nil }
        guard let target else { return Self.noTargetText }
        if target.isLocked { return "The clip is locked" }
        if !target.isReady { return "The subject isn't found in this frame yet" }
        return nil
    }

    // MARK: Painting

    /// A stroke through `points`, in view points, made a fix.
    private func painted(_ points: [CGPoint], mode: SubjectBrush.Mode, on target: Target) {
        guard let fix = SubjectFixAiming.stroke(
            through: points.map(mapping.toFrame), radius: size / 2, of: target.clip, in: source.timelineID, at: time,
            project: project, kind: mode.kind,
            follows: target.clip.effect(id: target.effectID)?.subjectFollows ?? .top
        ) else {
            show(notice: "The stroke missed the footage")
            return
        }
        add(fix, to: target)
    }

    /// The keys' way to the brush: a dab its size at the Fix Point.
    private func dabAtFixPoint(_ kind: SubjectEdit.Kind, _ target: Target?) {
        guard let target, !target.isLocked, let fix = SubjectFixAiming.atFixPoint(
            of: target.effectID, on: target.clip, in: source.timelineID, at: time, project: project, kind: kind, radius: size / 2
        ) else { return }
        add(fix, to: target)
    }

    /// Sets the effect's View to Matte Over Picture, or the Mask Designer's
    /// to Over Picture, so painting shows.
    private func showMatte(on target: Target) {
        if let design = target.design {
            design.view = .overlay
            return
        }
        let effectID = target.effectID
        source.project.wrappedValue.editClip(target.clip.id, in: source.timelineID) { clip in
            guard let index = clip.effects.index(of: effectID) else { return }
            clip.effects[index].changeControl(.subjectView) {
                $0.choice = SubjectMaskView.overlay.rawValue
                $0.enabled = true
            }
        }
    }

    private func add(_ fix: SubjectFix, to target: Target) {
        let effectID = target.effectID
        source.project.wrappedValue.editClip(target.clip.id, in: source.timelineID) { clip in
            guard let index = clip.effects.index(of: effectID) else { return }
            clip.effects[index].subjectFixes.append(fix)
        }
    }

    // MARK: Size

    /// [ makes the brush smaller and ] larger, while it has those keys
    /// (`takesSizeKeys`).
    private func sizeKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.isDisjoint(with: [.command, .control, .option]),
              Self.takesSizeKeys(tool: source.state.tool, activePanel: activePanel?.current),
              let key = event.charactersIgnoringModifiers, key == "[" || key == "]"
        else { return false }
        storedSize = key == "]" ? SubjectBrush.larger(than: size) : SubjectBrush.smaller(than: size)
        return true
    }

    /// Says `text` a moment in the well, and to VoiceOver.
    private func show(notice text: String) {
        notice = text
        AccessibilityNotification.Announcement(text).post()
        Task { @MainActor in
            // real time: how long the notice stays on screen.
            try? await Task.sleep(for: .seconds(2.5))
            if notice == text { notice = nil }
        }
    }
}

/// The brush's circle under the pointer and the stroke being painted,
/// apart from the overlay, so the pointer moving draws only this.
private struct BrushStrokes: View {
    /// The brush's width, in view points.
    let width: Double
    /// A stroke may start: there is a Subject Mask to paint, its clip isn't
    /// locked, its matte here is made and its View shows it.
    let canPaint: Bool
    /// What a stroke started now would do, shown in the pointer's circle.
    let shown: SubjectBrush.Mode
    /// What a stroke starting now does, read as it starts.
    let startingMode: () -> SubjectBrush.Mode
    let isPressed: (Bool) -> Void
    /// A stroke ended: its points, and what it does.
    let onStroke: ([CGPoint], SubjectBrush.Mode) -> Void

    @State private var pointer: CGPoint?
    @State private var stroke: [CGPoint] = []
    @State private var mode = SubjectBrush.Mode.add

    /// Green adding, red removing, as Matte Over Picture tints red what is
    /// cut.
    static func color(_ mode: SubjectBrush.Mode) -> Color {
        mode == .add ? Color(red: 0.25, green: 0.85, blue: 0.45) : Color(red: 1, green: 0.3, blue: 0.35)
    }

    var body: some View {
        Canvas { context, _ in draw(in: &context) }
            .decorative()
            .contentShape(Rectangle())
            .viewerPress(onChanged: { painting($0) }, onEnded: { _ in painted() }, onCancelled: { painted() })
            .onContinuousHover { phase in
                if case .active(let location) = phase { pointer = location } else { pointer = nil }
            }
            .onDisappear { if !stroke.isEmpty { isPressed(false) } }
    }

    private func draw(in context: inout GraphicsContext) {
        if !stroke.isEmpty {
            var path = Path()
            path.move(to: stroke[0])
            // A dab: a line of no length still draws its round cap.
            path.addLine(to: stroke[0])
            for point in stroke.dropFirst() { path.addLine(to: point) }
            context.stroke(path, with: .color(Self.color(mode).opacity(0.45)), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
        if let pointer, canPaint {
            let circle = Path(ellipseIn: CGRect(x: pointer.x - width / 2, y: pointer.y - width / 2, width: width, height: width))
            context.stroke(circle, with: .color(.black.opacity(0.6)), lineWidth: 3)
            context.stroke(circle, with: .color(.white), lineWidth: 1)
            drawSign(stroke.isEmpty ? shown : mode, at: pointer, in: &context)
        }
    }

    /// A plus or a minus at the circle's middle, cased in black so it
    /// reads over any picture, in the stroke's color.
    private func drawSign(_ mode: SubjectBrush.Mode, at center: CGPoint, in context: inout GraphicsContext) {
        // Small brushes keep a sign big enough to read; it then shows past
        // the circle rather than vanish.
        let arm = max(4, min(9, width * 0.22))
        var sign = Path()
        sign.move(to: CGPoint(x: center.x - arm, y: center.y))
        sign.addLine(to: CGPoint(x: center.x + arm, y: center.y))
        if mode == .add {
            sign.move(to: CGPoint(x: center.x, y: center.y - arm))
            sign.addLine(to: CGPoint(x: center.x, y: center.y + arm))
        }
        context.stroke(sign, with: .color(.black.opacity(0.7)), style: StrokeStyle(lineWidth: 4, lineCap: .round))
        context.stroke(sign, with: .color(Self.color(mode)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
    }

    private func painting(_ value: DragGesture.Value) {
        guard canPaint || !stroke.isEmpty else { return }
        if stroke.isEmpty {
            mode = startingMode()
            isPressed(true)
            stroke = [value.startLocation]
        }
        // Points closer than a point of the view add nothing.
        if let last = stroke.last, hypot(value.location.x - last.x, value.location.y - last.y) >= 1 {
            stroke.append(value.location)
        }
        pointer = value.location
    }

    private func painted() {
        guard !stroke.isEmpty else { return }
        let points = stroke, painted = mode
        stroke = []
        isPressed(false)
        onStroke(points, painted)
    }
}
