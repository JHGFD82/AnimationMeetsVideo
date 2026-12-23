import AppKit
import CoreMedia
import SwiftUI

/// The timeline's guides over the viewer's picture (see
/// docs/viewer-handles.md, "Snapping"): dragged out from the viewer's
/// edges, moved, and removed by dragging them off it. They show while the
/// viewer is paused on the timeline's picture, whatever the tool; with the
/// arrow they can be dragged. It lies under the handles, which leave the
/// guides' presses to it.
///
/// The guide being dragged is drawn from here and written as it is let go,
/// as one undo step. For the keyboard and VoiceOver each guide is an
/// element of its own: the arrows move it, Delete removes it, and the View
/// menu makes one.
struct GuidesOverlay: View {
    let source: ViewerHandlesSource
    let mapping: ViewerMapping
    let playback: PlaybackModel
    let showsOtherPicture: Bool

    @AppStorage(Preferences.viewerGuides) private var showsGuides = true
    @AppStorage(Preferences.snapping) private var snapping = true
    @State private var dragged: TimelineGuide?
    /// The pointer is where letting go removes the guide.
    @State private var isOff = false
    @State private var book = GuideDragBook()
    @FocusState private var focused: UUID?

    private static let coordinates = "guides"
    /// How wide a guide is to a press, in points.
    private static let thickness = 7.0
    /// How far in from the viewer's edges a guide is dragged out from.
    private static let strip = 8.0
    private static let keys: Set<KeyEquivalent> = [.leftArrow, .rightArrow, .upArrow, .downArrow, .delete, .deleteForward, .escape]

    private var project: EditingProject { source.project.wrappedValue }
    private var guides: [TimelineGuide] { project.timeline(id: source.timelineID)?.guides ?? [] }

    var body: some View {
        let live = showsGuides && !playback.isPlaying && playback.skimTime == nil && !playback.isTapeScrubbing && !showsOtherPicture
        ZStack(alignment: .topLeading) {
            if live {
                let isArrow = source.state.tool == .arrow
                Canvas { context, size in draw(in: &context, size) }
                    .decorative()
                if isArrow { strips }
                ForEach(guides) { guide in element(guide, isArrow: isArrow) }
                if let dragged { readout(dragged) }
            }
        }
        .frame(width: mapping.wellSize.width, height: mapping.wellSize.height, alignment: .topLeading)
        .coordinateSpace(name: Self.coordinates)
        // Heard here rather than with `onKeyPress`, which Delete doesn't
        // always reach (as in `TraceOverlay`).
        .background(KeyPressMonitor(handler: { deleteKey($0) }, takesClaimedKeys: true))
        .onChange(of: live) { _, isLive in if !isLive { cancel() } }
        .onDisappear { cancel() }
        .onChange(of: source.state.newGuideID) { _, id in
            guard let id else { return }
            focused = id
            source.state.newGuideID = nil
        }
    }

    // MARK: Drawing

    private func draw(in context: inout GraphicsContext, _ size: CGSize) {
        var shown = guides.filter { $0.id != dragged?.id }
        if let dragged, !isOff { shown.append(dragged) }
        for guide in shown {
            var line = Path()
            let at = Self.place(guide, mapping)
            switch guide.axis {
            case .vertical:
                line.move(to: CGPoint(x: at, y: 0))
                line.addLine(to: CGPoint(x: at, y: size.height))
            case .horizontal:
                line.move(to: CGPoint(x: 0, y: at))
                line.addLine(to: CGPoint(x: size.width, y: at))
            }
            let isLit = guide.id == focused || guide.id == dragged?.id
            context.stroke(line, with: .color(.black.opacity(0.35)), lineWidth: isLit ? 4 : 2.5)
            context.stroke(line, with: .color(Design.guide), lineWidth: isLit ? 2 : 1)
        }
        if dragged != nil { SnapMarkDrawing.draw(source.state.snapMarks, through: mapping, in: &context) }
    }

    private func readout(_ guide: TimelineGuide) -> some View {
        Text(isOff ? "Remove" : "\(guide.axis == .vertical ? "X" : "Y") \(HandleFormat.number(guide.position))")
            .font(Design.Typeface.numericSmall)
            .foregroundStyle(Design.textPrimary)
            .padding(.horizontal, Design.Space.close)
            .padding(.vertical, 3)
            .fixedSize()
            .beveledChip(fill: Design.Surface.overlay.color, radius: Design.Radius.control, strong: true)
            .position(
                x: (book.pointer.x + 40).clamped(between: 40, and: max(40, mapping.wellSize.width - 40)),
                y: (book.pointer.y + 22).clamped(between: 14, and: max(14, mapping.wellSize.height - 14))
            )
            .decorative()
    }

    // MARK: Places

    /// Where a guide is in the well, along its own axis.
    private static func place(_ guide: TimelineGuide, _ mapping: ViewerMapping) -> Double {
        guide.axis.position(of: mapping.toView(CGPoint(x: guide.position, y: guide.position)))
    }

    /// Where a press is the guides': on each of them, and on the edges of
    /// the viewer they are dragged out from.
    static func pressAreas(of guides: [TimelineGuide], through mapping: ViewerMapping) -> [CGRect] {
        guides.map { pressArea($0, mapping) } + stripAreas(mapping).map(\.area)
    }

    /// The viewer's edges, where a guide is dragged out from: across the
    /// top and bottom for a level one, down the sides for an upright one.
    /// None on a display the picture fills, whose edges are the frame's.
    private static func stripAreas(_ mapping: ViewerMapping) -> [(axis: TimelineGuide.Axis, area: CGRect)] {
        guard mapping.fitMargin > 0 else { return [] }
        let well = mapping.wellSize, tall = max(0, well.height - 2 * strip)
        return [
            (.horizontal, CGRect(x: 0, y: 0, width: well.width, height: strip)),
            (.horizontal, CGRect(x: 0, y: well.height - strip, width: well.width, height: strip)),
            (.vertical, CGRect(x: 0, y: strip, width: strip, height: tall)),
            (.vertical, CGRect(x: well.width - strip, y: strip, width: strip, height: tall)),
        ]
    }

    private static func pressArea(_ guide: TimelineGuide, _ mapping: ViewerMapping) -> CGRect {
        let at = place(guide, mapping)
        return guide.axis == .vertical
            ? CGRect(x: at - thickness / 2, y: 0, width: thickness, height: mapping.wellSize.height)
            : CGRect(x: 0, y: at - thickness / 2, width: mapping.wellSize.width, height: thickness)
    }

    // MARK: Dragging

    private var strips: some View {
        let places = Self.stripAreas(mapping)
        return ForEach(places.indices, id: \.self) { index in
            let (axis, rect) = places[index]
            Color.clear
                .contentShape(Rectangle())
                .frame(width: rect.width, height: rect.height)
                .gesture(drag(axis: axis) { TimelineGuide(axis: axis, position: 0) })
                .onHover { inside in (inside ? Self.cursor(axis) : .arrow).set() }
                .offset(x: rect.minX, y: rect.minY)
                // The View menu makes one without a pointer.
                .accessibilityHidden(true)
        }
    }

    private static func cursor(_ axis: TimelineGuide.Axis) -> NSCursor {
        HandleCursors.cursor(for: .resize(angle: axis == .vertical ? 0 : .pi / 2))
    }

    private func element(_ guide: TimelineGuide, isArrow: Bool) -> some View {
        let rect = Self.pressArea(guide, mapping)
        return Color.clear
            .contentShape(Rectangle())
            .frame(width: rect.width, height: rect.height)
            .gesture(drag(axis: guide.axis) { guide }, isEnabled: isArrow)
            .onHover { inside in if isArrow { (inside ? Self.cursor(guide.axis) : .arrow).set() } }
            .allowsHitTesting(isArrow)
            .focusable()
            .focusEffectDisabled()
            .focused($focused, equals: guide.id)
            .background(KeyClaim(keys: Self.keys, isActive: focused == guide.id) { if focused == guide.id { focused = nil } })
            .onKeyPress(keys: Self.keys) { press in key(press, guide) }
            .accessibilityElement()
            .accessibilityLabel("\(guide.axis.name) Guide")
            .accessibilityValue(guide.spokenPosition)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: move(guide, by: 1)
                case .decrement: move(guide, by: -1)
                @unknown default: break
                }
            }
            .accessibilityAction(named: "Move 10 Pixels \(guide.axis == .vertical ? "Right" : "Down")") { move(guide, by: 10) }
            .accessibilityAction(named: "Move 10 Pixels \(guide.axis == .vertical ? "Left" : "Up")") { move(guide, by: -10) }
            .accessibilityAction(named: "Delete Guide") { delete(guide.id) }
            .offset(x: rect.minX, y: rect.minY)
    }

    private func drag(axis: TimelineGuide.Axis, _ guide: @escaping () -> TimelineGuide) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.coordinates))
            .onChanged { value in
                if !book.isPressed { began(guide(), at: value.startLocation) }
                moved(to: value.location, from: value.startLocation)
            }
            .onEnded { _ in ended() }
    }

    private func began(_ guide: TimelineGuide, at point: CGPoint) {
        book.isPressed = true
        book.guide = guide
        book.isNew = !guides.contains { $0.id == guide.id }
        if !book.isNew { focused = guide.id }
        if snapping {
            book.snap = SnapDrag(
                targets: targets(near: point), reach: mapping.pixelsPerPoint * SpatialSnapping.reach,
                commandHeld: NSEvent.modifierFlags.contains(.command)
            )
            // Layers not measured yet join as they are.
            if let timeline = project.timeline(id: source.timelineID) {
                let pictures = Set(ViewerSnapTargets.shownClips(in: timeline, at: source.playhead.time).compactMap { ShownPicture($0.clip) })
                Task { @MainActor in
                    await source.state.measure(pictures, in: project)
                    book.snap?.targets = targets(near: point)
                }
            }
        }
        book.escape = DragEscape(onEscape: { cancel() })
        book.watchCommand { step() }
    }

    private func targets(near point: CGPoint) -> [SnapFeature] {
        ViewerSnapTargets.gather(
            in: project, timelineID: source.timelineID, at: source.playhead.time, excluding: nil, guides: false,
            visible: mapping.visibleRect, near: mapping.toFrame(point), pictureSize: { source.state.pictureSizes[$0] }
        )
    }

    private func moved(to point: CGPoint, from start: CGPoint) {
        guard book.guide != nil else { return }
        if !book.began {
            guard hypot(point.x - start.x, point.y - start.y) >= 3 else { return }
            book.began = true
        }
        book.pointer = point
        step()
    }

    private func step() {
        guard var guide = book.guide, book.began else { return }
        let point = mapping.toFrame(book.pointer)
        guide.position = guide.axis.position(of: point).rounded()
        source.state.snapMarks = []
        let size = project.timeline(id: source.timelineID)?.frameSize ?? mapping.frameSize
        let isVertical = guide.axis == .vertical
        if let snap = book.snap?.snap(guide.snapTarget(in: size), across: isVertical, down: !isVertical) {
            guide.position += Double(isVertical ? snap.correction.dx : snap.correction.dy)
            guide.position = (guide.position * 1e6).rounded() / 1e6
            source.state.snapMarks = snap.marks
        }
        // Off is past the edge it comes from, or back on the strip there.
        let along = guide.axis.position(of: book.pointer)
        let length = Double(isVertical ? mapping.wellSize.width : mapping.wellSize.height)
        isOff = along < Self.strip || along > length - Self.strip
        dragged = guide
    }

    private func ended() {
        if let guide = dragged {
            if !isOff {
                source.project.wrappedValue.setGuide(guide, in: source.timelineID)
            } else if !book.isNew {
                source.project.wrappedValue.deleteGuide(guide.id, in: source.timelineID)
            }
        }
        cancel()
        book.isPressed = false
    }

    /// Lets go of the drag, leaving the guide where it was.
    private func cancel() {
        guard book.guide != nil || dragged != nil else { return }
        book.end()
        dragged = nil
        isOff = false
        source.state.snapMarks = []
    }

    // MARK: Keys

    /// The arrows move the guide a pixel, ten with Shift, a tenth with
    /// Option; they never snap. Delete removes it.
    private func key(_ press: KeyPress, _ guide: TimelineGuide) -> KeyPress.Result {
        switch press.key {
        case .escape:
            focused = nil
            return .handled
        case .leftArrow, .rightArrow, .upArrow, .downArrow:
            let isAcross = press.key == .leftArrow || press.key == .rightArrow
            // Along itself there is nowhere to go.
            guard isAcross == (guide.axis == .vertical) else { return .handled }
            let step: NudgeStep = press.modifiers.contains(.shift) ? .large : press.modifiers.contains(.option) ? .fine : .normal
            move(guide, by: press.key == .rightArrow || press.key == .downArrow ? step.multiplier : -step.multiplier)
            return .handled
        default:
            return .ignored
        }
    }

    private func deleteKey(_ event: NSEvent) -> Bool {
        guard let focused, [51, 117].contains(event.keyCode), guides.contains(where: { $0.id == focused }),
              event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift])
        else { return false }
        delete(focused)
        return true
    }

    private func move(_ guide: TimelineGuide, by amount: Double) {
        var guide = guide
        guide.position = ((guide.position + amount) * 1000).rounded() / 1000
        source.project.wrappedValue.setGuide(guide, in: source.timelineID)
    }

    private func delete(_ id: UUID) {
        if focused == id { focused = nil }
        source.project.wrappedValue.deleteGuide(id, in: source.timelineID)
    }
}

/// A guide's drag between its steps.
@MainActor
private final class GuideDragBook {
    var isPressed = false
    var began = false
    var isNew = false
    /// The guide from before the drag; nil once Escape has cancelled it.
    var guide: TimelineGuide?
    var pointer = CGPoint.zero
    var snap: SnapDrag?
    var escape: DragEscape?
    private var monitor: Any?

    /// Calls `onChange` when Command lifts snapping or lets it back.
    func watchCommand(_ onChange: @escaping () -> Void) {
        stopWatching()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            // Local monitors run on the main thread.
            nonisolated(unsafe) let event = event
            MainActor.assumeIsolated {
                if self?.snap?.setCommand(event.modifierFlags.contains(.command)) == true { onChange() }
            }
            return event
        }
    }

    private func stopWatching() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    func end() {
        stopWatching()
        escape?.end()
        escape = nil
        guide = nil
        snap = nil
        began = false
    }

    isolated deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }
}

/// The View menu's items for the guides of the viewer with the keys.
struct GuideActions: Equatable {
    private let source: ViewerHandlesSource
    let hasGuides: Bool

    @MainActor
    init(_ source: ViewerHandlesSource) {
        self.source = source
        hasGuides = source.project.wrappedValue.timeline(id: source.timelineID)?.guides.isEmpty == false
    }

    /// The same timeline, with guides or without: what the menu shows.
    nonisolated static func == (a: GuideActions, b: GuideActions) -> Bool {
        a.source.timelineID == b.source.timelineID && a.source.state === b.source.state && a.hasGuides == b.hasGuides
    }

    /// A guide through the middle of the frame, with the keys.
    @MainActor
    func add(_ axis: TimelineGuide.Axis) {
        guard let size = source.project.wrappedValue.timeline(id: source.timelineID)?.frameSize else { return }
        let guide = TimelineGuide(axis: axis, position: Double(axis == .vertical ? size.width : size.height) / 2)
        source.project.wrappedValue.setGuide(guide, in: source.timelineID)
        source.state.newGuideID = guide.id
    }

    @MainActor
    func clear() {
        source.project.wrappedValue.clearGuides(in: source.timelineID)
    }
}

/// The lines a drag has caught on, with what each is.
enum SnapMarkDrawing {
    /// Says that Joins went with a point an edit took away, or with the one
    /// it was the image of.
    @MainActor static func tellReleased(_ count: Int) {
        guard count > 0 else { return }
        RefusalNotice.shared.tell(count == 1 ? "The point\u{2019}s Join was released with it." : "\(count) Joins were released with their points.")
    }

    /// Says what a drag let go had caught on, and whether that made a Join
    /// or let go of one (docs/accessibility.md).
    static func announce(_ marks: [SnapMark], from before: TimelineClip, to after: TimelineClip) {
        let change = after.joinCount - before.joinCount
        var said = marks.isEmpty ? [] : ["Snapped to " + marks.map(\.name).joined(separator: " and ")]
        if change > 0 { said.append("Joined") } else if change < 0 { said.append("Join released") }
        guard !said.isEmpty else { return }
        AccessibilityNotification.Announcement(said.joined(separator: ". ")).post()
    }

    static func draw(_ marks: [SnapMark], through mapping: ViewerMapping, in context: inout GraphicsContext) {
        var labels: [CGRect] = []
        for mark in marks {
            let a = mapping.toView(mark.from), b = mapping.toView(mark.to)
            var line = Path()
            if hypot(b.x - a.x, b.y - a.y) < 1 {
                line.addEllipse(in: CGRect(x: a.x - 5, y: a.y - 5, width: 10, height: 10))
            } else {
                line.move(to: a)
                line.addLine(to: b)
            }
            context.stroke(line, with: .color(.black.opacity(0.35)), lineWidth: 3)
            context.stroke(line, with: .color(Design.guide), lineWidth: 1)
            let text = context.resolve(Text(mark.name).font(Design.Typeface.micro).foregroundStyle(Design.textPrimary))
            let size = text.measure(in: CGSize(width: 240, height: 40))
            // By the line's middle, in the well, and under a label already there.
            let well = mapping.wellSize
            var box = CGRect(
                x: ((a.x + b.x) / 2 + 8).clamped(between: 4, and: max(4, well.width - size.width - 12)),
                y: ((a.y + b.y) / 2 + 6).clamped(between: 4, and: max(4, well.height - size.height - 8)),
                width: size.width + 8, height: size.height + 4
            )
            while let other = labels.first(where: { $0.intersects(box) }) { box.origin.y = other.maxY + 2 }
            labels.append(box)
            context.fill(Path(roundedRect: box, cornerRadius: 3), with: .color(Design.Surface.overlay.color.opacity(0.92)))
            context.draw(text, in: box.insetBy(dx: 4, dy: 2))
        }
    }
}
