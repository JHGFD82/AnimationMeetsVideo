import AppKit
import CoreMedia
import SwiftUI

/// The brush over the viewer's picture (docs/subject-mask.md, "The
/// brush"): with a clip's Subject Mask selected in the effects panel, a
/// stroke paints what it covers as the background, or with Option held as
/// it starts, the subject. Each stroke is a fix to the frame of the
/// footage shown, for every frame of its drawing, and the scene is made
/// again with it. A circle the brush's size follows the pointer; [ and ]
/// change the size while the viewer is the active panel (the timeline's
/// loop takes them otherwise).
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
    static func takesSizeKeys(tool: ViewerTool, activePanel: EditorPanel?) -> Bool {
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
    }

    var body: some View {
        let target = resolve()
        ZStack(alignment: .topLeading) {
            BrushStrokes(
                width: size * mapping.pointsPerPixel, canPaint: target.map { !$0.isLocked && $0.isReady } ?? false,
                isPressed: { source.state.isBrushPressed = $0 }
            ) { points, paintsIn in
                if let target { painted(points, paintsIn: paintsIn, on: target) }
            }
            chip(target)
        }
        .frame(width: mapping.wellSize.width, height: mapping.wellSize.height, alignment: .topLeading)
        .background(KeyClaim(
            keys: Self.sizeKeys,
            isActive: Self.takesSizeKeys(tool: source.state.tool, activePanel: activePanel?.current),
            onOutsidePress: {}
        ))
        .background(KeyPressMonitor(handler: { sizeKey($0) }, takesClaimedKeys: true))
        .onDisappear { source.state.isBrushPressed = false }
        .accessibilityElement()
        .accessibilityLabel("Subject Mask Brush")
        .accessibilityValue("Size \(Int(size)) pixels")
        .accessibilityHint(target == nil ? Self.noTargetText : "Drag to paint over what is wrong; Option paints the subject back in")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: storedSize = SubjectBrush.larger(than: size)
            case .decrement: storedSize = SubjectBrush.smaller(than: size)
            @unknown default: break
            }
        }
        .accessibilityAction(named: "Brush Out at Fix Point") { dabAtFixPoint(.brushOut, target) }
        .accessibilityAction(named: "Brush In at Fix Point") { dabAtFixPoint(.brushIn, target) }
    }

    // MARK: What it paints

    private static let noTargetText = "Select a Subject Mask in the effects panel to paint its fixes"

    private func resolve() -> Target? {
        guard !playback.isPlaying, playback.skimTime == nil, !playback.isTapeScrubbing, !showsOtherPicture,
              let selection = source.selection, selection.timelineID == source.timelineID,
              let effectID = source.effectsState.selectedEffectID,
              let found = project.clipAndLayer(selection.timelineClipID, in: source.timelineID),
              found.clip.enabled, time >= found.clip.startOffset, time < found.clip.endOffset,
              let effect = found.clip.effect(id: effectID), effect.kind == .subjectMask
        else { return nil }
        let ready = SubjectFixAiming.aim(
            of: found.clip, in: source.timelineID, at: time, project: project, follows: effect.subjectFollows
        ) != nil
        return Target(
            clip: found.clip, effectID: effectID,
            isLocked: projectState?.lockedClipIDs.contains(found.clip.id) ?? false, isReady: ready
        )
    }

    @ViewBuilder
    private func chip(_ target: Target?) -> some View {
        if let text = notice ?? chipText(target) {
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
    private func painted(_ points: [CGPoint], paintsIn: Bool, on target: Target) {
        guard let fix = SubjectFixAiming.stroke(
            through: points.map(mapping.toFrame), radius: size / 2, of: target.clip, in: source.timelineID, at: time,
            project: project, kind: paintsIn ? .brushIn : .brushOut,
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
    /// locked, and its matte here is made.
    let canPaint: Bool
    let isPressed: (Bool) -> Void
    /// A stroke ended: its points, and whether it paints the subject in.
    let onStroke: ([CGPoint], Bool) -> Void

    @State private var pointer: CGPoint?
    @State private var stroke: [CGPoint] = []
    @State private var paintsIn = false

    private var strokeColor: Color {
        paintsIn ? Color(red: 0.25, green: 0.85, blue: 0.45) : Color(red: 1, green: 0.3, blue: 0.35)
    }

    var body: some View {
        Canvas { context, _ in draw(in: &context) }
            .decorative()
            .contentShape(Rectangle())
            .gesture(paint)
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
            context.stroke(path, with: .color(strokeColor.opacity(0.45)), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
        if let pointer, canPaint {
            let circle = Path(ellipseIn: CGRect(x: pointer.x - width / 2, y: pointer.y - width / 2, width: width, height: width))
            context.stroke(circle, with: .color(.black.opacity(0.6)), lineWidth: 3)
            context.stroke(circle, with: .color(.white), lineWidth: 1)
        }
    }

    private var paint: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                guard canPaint || !stroke.isEmpty else { return }
                if stroke.isEmpty {
                    paintsIn = NSEvent.modifierFlags.contains(.option)
                    isPressed(true)
                    stroke = [value.startLocation]
                }
                // Points closer than a point of the view add nothing.
                if let last = stroke.last, hypot(value.location.x - last.x, value.location.y - last.y) >= 1 {
                    stroke.append(value.location)
                }
                pointer = value.location
            }
            .onEnded { _ in
                guard !stroke.isEmpty else { return }
                let points = stroke, inward = paintsIn
                stroke = []
                isPressed(false)
                onStroke(points, inward)
            }
    }
}
