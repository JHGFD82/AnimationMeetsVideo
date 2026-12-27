import AppKit
import CoreMedia
import SwiftUI

/// The Shape tool on the viewer's canvas (see docs/shape-designer.md,
/// "Drawing shapes"): a drag draws a Rectangle, Ellipse, Polygon or Star
/// from corner to corner, in the selected shape clip or on a layer of its
/// own (`ShapeDrawing`). It snaps as a handle's drag does.
struct ShapeDrawingOverlay: View {
    let source: ViewerHandlesSource
    let mapping: ViewerMapping
    let time: CMTime
    let playback: PlaybackModel
    let showsOtherPicture: Bool

    @AppStorage(Preferences.viewerGuides) private var showsGuides = true
    @AppStorage(Preferences.snapping) private var snapping = true
    @AppStorage(Preferences.penColor) private var penColor = Preferences.defaultPenColor
    @Environment(ProjectState.self) private var projectState: ProjectState?
    @Environment(\.projectHistory) private var history
    @State private var drag: Drag?
    /// Escape dropped the drag under way.
    @State private var isDead = false
    @FocusState private var isFocused: Bool

    private static let keys: Set<KeyEquivalent> = [.return, .escape]

    private struct Drag {
        var aim: ShapeDrawing.Aim
        /// Where it began, in the frame, on what it caught on there.
        var from: CGPoint
        var snap: SnapDrag?
        /// The pointer, in view points.
        var pointer: CGPoint
        var shape: Effect?
    }

    private var project: EditingProject { source.project.wrappedValue }
    private var kind: EffectKind { source.state.drawnShape }

    private var isLive: Bool {
        !playback.isPlaying && playback.skimTime == nil && !playback.isTapeScrubbing && !showsOtherPicture
            && project.timeline(id: source.timelineID) != nil
    }

    private var setting: PenTool.Setting {
        PenTool.Setting(
            timelineID: source.timelineID, time: time, selection: source.selection,
            selectedEffectID: source.effectsState.selectedEffectID, shownUpTo: source.effectsState.showUpTo?.effectID,
            locked: projectState?.lockedClipIDs ?? [], followed: source.design?.gauge.followedCell(of: source.timelineID),
            leastSeconds: source.state.newObjects?.leastSeconds ?? 0,
            currentLayerID: source.state.newObjects?.currentLayerID
        )
    }

    /// The layers' pictures at the playhead, whose edges it can catch on.
    private var picturesToMeasure: Set<ShownPicture> {
        guard snapping, isLive, let timeline = project.timeline(id: source.timelineID) else { return [] }
        return Set(ViewerSnapTargets.shownClips(in: timeline, at: time).compactMap { ShownPicture($0.clip) })
    }

    var body: some View {
        let live = isLive
        ZStack(alignment: .topLeading) {
            if live {
                Canvas { context, _ in draw(in: &context) }.decorative()
                if let drag, let shape = drag.shape { readout(ShapeDrawing.readout(shape), near: drag.pointer) }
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
        .onContinuousHover { phase in if case .active = phase { NSCursor.crosshair.set() } else { NSCursor.arrow.set() } }
        .background(FlagsMonitor { flags in
            guard drag != nil else { return }
            drag?.snap?.setCommand(flags.contains(.command))
            step(flags)
        })
        .focusable(live)
        .focusEffectDisabled()
        .focused($isFocused)
        .claimsKeys(Self.keys, while: $isFocused)
        .onKeyPress(keys: Self.keys) { key($0) }
        .task(id: picturesToMeasure) { await source.state.measure(picturesToMeasure, in: project) }
        .onChange(of: live) { _, isLive in if !isLive { drop() } }
        .onDisappear { drop() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(kind.name) Tool")
        .accessibilityHint("Drag to draw a \(kind.name.lowercased()). Return adds one in the middle, to move and size with the arrows.")
        .accessibilityHidden(!live)
        .accessibilityActions { Button("Add \(kind.name) in the Middle") { addInMiddle() } }
    }

    private func draw(in context: inout GraphicsContext) {
        if let drag, let shape = drag.shape, let outline = ShapeDrawing.outline(shape, drag.aim) {
            PathDrawing.line(Path(outline).applying(toView), color: PathDrawing.color(penColor), in: &context)
        }
        SnapMarkDrawing.draw(source.state.snapMarks, through: mapping, in: &context)
    }

    /// From the frame's pixels to the well's points.
    private var toView: CGAffineTransform {
        let origin = mapping.toView(.zero), across = mapping.toView(CGPoint(x: 1, y: 0)), down = mapping.toView(CGPoint(x: 0, y: 1))
        return CGAffineTransform(
            a: across.x - origin.x, b: across.y - origin.y, c: down.x - origin.x, d: down.y - origin.y, tx: origin.x, ty: origin.y
        )
    }

    private func readout(_ text: String, near point: CGPoint) -> some View {
        Text(text)
            .font(Design.Typeface.numericSmall)
            .foregroundStyle(Design.textPrimary)
            .padding(.horizontal, Design.Space.close)
            .padding(.vertical, 3)
            .fixedSize()
            .beveledChip(fill: Design.Surface.overlay.color, radius: Design.Radius.control, strong: true)
            .position(
                x: (point.x + 60).clamped(between: 60, and: max(60, mapping.wellSize.width - 60)),
                y: (point.y + 26).clamped(between: 14, and: max(14, mapping.wellSize.height - 14))
            )
            .decorative()
    }

    // MARK: Dragging

    private func moved(_ value: DragGesture.Value) {
        guard !isDead else { return }
        if drag == nil {
            isFocused = true
            guard let aim = ShapeDrawing.aim(kind, in: project, setting) else {
                isDead = true
                return
            }
            var from = mapping.toFrame(value.startLocation)
            let snap = snapping ? SnapDrag(
                targets: ViewerSnapTargets.gather(
                    in: project, timelineID: source.timelineID, at: time, excluding: nil, guides: showsGuides,
                    visible: mapping.visibleRect, near: from, pictureSize: { source.state.pictureSizes[$0] }
                ),
                reach: mapping.pixelsPerPoint * SpatialSnapping.reach
            ) : nil
            if let caught = snap?.snap(from) { from = from + caught.correction }
            drag = Drag(aim: aim, from: from, snap: snap, pointer: value.location)
            source.state.isShapePressed = true
        }
        drag?.pointer = value.location
        step(NSEvent.modifierFlags)
    }

    /// The shape as the pointer and the keys held now have it.
    private func step(_ flags: NSEvent.ModifierFlags) {
        guard var drag else { return }
        let far = hypot(drag.pointer.x - mapping.toView(drag.from).x, drag.pointer.y - mapping.toView(drag.from).y)
        var to = mapping.toFrame(drag.pointer), marks: [SnapMark] = []
        let square = flags.contains(.shift)
        // Kept square, its corner isn't at the pointer, to catch on things.
        if !square, kind == .rectangle || kind == .ellipse, let caught = drag.snap?.snap(to) {
            to = to + caught.correction
            marks = caught.marks
        }
        // A click draws nothing.
        drag.shape = far >= 3 || drag.shape != nil
            ? ShapeDrawing.shape(drag.aim, from: drag.from, to: to, square: square, fromMiddle: flags.contains(.option)) : nil
        self.drag = drag
        source.state.snapMarks = drag.shape == nil ? [] : marks
    }

    private func ended() {
        let drawn = drag
        isDead = false
        drop()
        guard let drawn, let shape = drawn.shape else { return }
        keep(drawn.aim, shape)
    }

    private func drop() {
        drag = nil
        if source.state.isShapePressed { source.state.isShapePressed = false }
        if !source.state.snapMarks.isEmpty { source.state.snapMarks = [] }
    }

    /// One undo step, with the shape picked.
    private func keep(_ aim: ShapeDrawing.Aim, _ shape: Effect) {
        history?.nameNextStep("Draw \(shape.kind.name)")
        let isNewLayer = project.timeline(id: source.timelineID)?.layer(id: aim.made.layerID) == nil
        source.project.wrappedValue = ShapeDrawing.project(aim, with: shape, in: source.timelineID)
        source.state.select?(TimelineSelection(timelineID: source.timelineID, layerID: aim.made.layerID, timelineClipID: aim.made.clipID))
        source.effectsState.select(effect: aim.made.effectID)
        if isNewLayer { source.state.newObjects?.show(layer: aim.made.layerID) }
        AccessibilityNotification.Announcement("\(shape.kind.name) drawn, \(ShapeDrawing.readout(shape))").post()
    }

    /// One the size the browser adds, in the middle: a shape without a drag.
    private func addInMiddle() {
        guard let aim = ShapeDrawing.aim(kind, in: project, setting) else { return }
        keep(aim, aim.shape)
        // Where the arrows move it.
        source.state.pick(.arrow)
    }

    private func key(_ press: KeyPress) -> KeyPress.Result {
        guard isLive else { return .ignored }
        if press.key == .return {
            guard drag == nil else { return .ignored }
            addInMiddle()
        } else if drag != nil {
            drop()
            isDead = true
        } else {
            source.state.pick(.arrow)
        }
        return .handled
    }
}
