import AppKit
import CoreMedia
import SwiftUI

/// Marquee and Lasso on the viewer's canvas (see docs/mask-designer.md,
/// "Drawing on the picture"): a drag makes a Box or Ellipse Mask, or a Path
/// Mask, in place of the one picked in the effects panel or joined to it.
struct MaskDrawingOverlay: View {
    let source: ViewerHandlesSource
    let mapping: ViewerMapping
    let time: CMTime
    let playback: PlaybackModel
    let showsOtherPicture: Bool

    @AppStorage(Preferences.penColor) private var penColor = Preferences.defaultPenColor
    @AppStorage(Preferences.lassoSmoothing) private var smoothing = TraceTool.defaultSmoothing
    @Environment(ProjectState.self) private var projectState: ProjectState?
    @Environment(\.projectHistory) private var history
    /// The drag so far, in view points: a marquee's two corners, or a
    /// lasso's line.
    @State private var drag: [CGPoint] = []
    @State private var join: MaskCombining?
    /// Shift was down as the drag began, which says how it joins; let go
    /// and pressed again it keeps a marquee square.
    @State private var startedWithShift = false
    @State private var isDead = false
    @FocusState private var isFocused: Bool

    private static let keys: Set<KeyEquivalent> = [.return, .escape]

    private var project: EditingProject { source.project.wrappedValue }
    private var isLasso: Bool { source.state.tool == .lasso }
    private var shape: TraceTool.Marquee.Shape { source.state.marquee }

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

    var body: some View {
        let live = isLive
        ZStack(alignment: .topLeading) {
            if live {
                Canvas { context, _ in draw(in: &context) }.decorative()
                if drag.isEmpty, source.selection == nil {
                    chip("Select a clip to mask")
                } else if !drag.isEmpty {
                    chip(join.map { "\($0.name): \($0.help.lowercased(with: nil))" } ?? "New shape")
                }
            }
        }
        .frame(width: mapping.wellSize.width, height: mapping.wellSize.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .allowsHitTesting(live)
        .viewerPress(onChanged: { moved($0) }, onEnded: { ended($0) }, onCancelled: { dropDrag() })
        .hoverCursor(.crosshair)
        .focusable(live)
        .focusEffectDisabled()
        .focused($isFocused)
        .claimsKeys(Self.keys, while: $isFocused)
        .onKeyPress(keys: Self.keys) { key($0) }
        .onDisappear { source.state.isMaskPressed = false }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(source.state.tool.name)
        .accessibilityHint(isLasso
            ? "Drag round something to mask it. Without a drag, use the pen's keys."
            : "Drag to mask a \(shape.name.lowercased()). Return adds one in the middle, to move and size with the arrows.")
        .accessibilityHidden(!live)
        .accessibilityActions { if !isLasso { Button("Add \(shape.name) in the Middle") { addInMiddle() } } }
    }

    // MARK: Drawing

    /// The marquee's corners in view points.
    private var corners: (CGPoint, CGPoint)? {
        guard let a = drag.first, let b = drag.last, drag.count > 1 else { return nil }
        return (a, b)
    }

    private func draw(in context: inout GraphicsContext) {
        guard drag.count > 1 else { return }
        var path = Path()
        if isLasso {
            path.addLines(drag)
        } else if let (a, b) = corners {
            let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            path = shape == .rectangle ? Path(rect) : Path(ellipseIn: rect)
        }
        PathDrawing.line(path, color: PathDrawing.color(penColor), in: &context)
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(Design.Typeface.label)
            .foregroundStyle(Design.textPrimary)
            .padding(.horizontal, Design.Space.step)
            .padding(.vertical, Design.Space.tight)
            .beveledChip(fill: Design.Surface.overlay.color, radius: Design.Radius.control, strong: true)
            .frame(width: mapping.wellSize.width, alignment: .center)
            .padding(.top, Design.Space.group)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }

    // MARK: Dragging

    private func moved(_ value: DragGesture.Value) {
        guard !isDead else { return }
        if drag.isEmpty {
            isFocused = true
            let pressed = ClickKeys.current
            startedWithShift = pressed.contains(.shift)
            join = MaskDrawing.joining(shift: startedWithShift, option: pressed.contains(.option), picked: source.maskJoin)
            if case .failure(let refusal) = TraceTool.aim(in: project, setting, adding: join) {
                refuse(refusal)
                isDead = true
                return
            }
            source.state.isMaskPressed = true
            drag = [value.startLocation]
        }
        // Those held now, which change as it goes.
        let isShiftDown = NSEvent.modifierFlags.contains(.shift)
        if !isShiftDown { startedWithShift = false }
        if isLasso {
            if let last = drag.last, TraceTool.distance(last, value.location) >= 2 { drag.append(value.location) }
        } else {
            let square = isShiftDown && !startedWithShift
            drag = [drag[0], TraceTool.corner(from: drag[0], to: value.location, square: square)]
        }
    }

    private func ended(_ value: DragGesture.Value) {
        let drawn = drag, dead = isDead
        drag = []
        isDead = false
        source.state.isMaskPressed = false
        guard !dead, drawn.count > 1, let a = drawn.first, let b = drawn.last else { return }
        guard case .success(let aim) = TraceTool.aim(in: project, setting, adding: join) else { return }
        if isLasso {
            guard let path = TraceTool.path(lassoing: drawn.compactMap { aim.toPicture(mapping.toFrame($0)) }, smoothing: smoothing) else { return }
            keep(TraceTool.project(of: aim, tracing: path, timelineID: source.timelineID), aim)
        } else {
            // A click isn't a marquee.
            guard abs(a.x - b.x) >= 3, abs(a.y - b.y) >= 3 else { return }
            add(from: mapping.toFrame(a), to: mapping.toFrame(b), aim)
        }
    }

    /// The press went without ending: nothing is drawn.
    private func dropDrag() {
        drag = []
        isDead = false
        source.state.isMaskPressed = false
    }

    private func add(from a: CGPoint, to b: CGPoint, _ aim: TraceTool.Aim) {
        guard let marquee = TraceTool.Marquee(from: a, to: b, aim) else { return }
        keep(TraceTool.project(of: aim, drawing: marquee, shape, timelineID: source.timelineID), aim)
    }

    /// One undo step, with what was drawn picked.
    private func keep(_ edited: EditingProject, _ aim: TraceTool.Aim) {
        history?.nameNextStep(isLasso ? "Lasso Mask" : "Marquee Mask")
        source.project.wrappedValue = edited
        if let made = aim.made {
            source.state.select?(TimelineSelection(timelineID: source.timelineID, layerID: made.layerID, timelineClipID: made.clipID))
        }
        source.effectsState.select(effect: aim.target.effectID)
        source.state.redrawing = nil
        AccessibilityNotification.Announcement("Mask drawn").post()
    }

    /// Half the frame, in its middle: a marquee without a drag.
    private func addInMiddle() {
        guard let frame = project.timeline(id: source.timelineID)?.frameSize else { return }
        switch TraceTool.aim(in: project, setting, adding: source.maskJoin) {
        case .failure(let refusal): refuse(refusal)
        case .success(let aim):
            add(from: CGPoint(x: frame.width / 4, y: frame.height / 4), to: CGPoint(x: frame.width * 3 / 4, y: frame.height * 3 / 4), aim)
        }
    }

    private func refuse(_ refusal: PenTool.Refusal) {
        switch refusal {
        case .nothingToMask: RefusalNotice.shared.tell("Select a clip under the playhead to mask.")
        case .locked: if let projectState { projectState.onRefused(.lockedClip) } else { ClipLockRefusal.signal() }
        case .driven: RefusalNotice.shared.tell(RefusalReason.drivenControl)
        }
    }

    private func key(_ press: KeyPress) -> KeyPress.Result {
        guard isLive else { return .ignored }
        if press.key == .return {
            guard !isLasso, drag.isEmpty else { return .ignored }
            addInMiddle()
        } else if !drag.isEmpty {
            drag = []
            isDead = true
            source.state.isMaskPressed = false
        } else {
            source.state.pick(.arrow)
        }
        return .handled
    }
}
