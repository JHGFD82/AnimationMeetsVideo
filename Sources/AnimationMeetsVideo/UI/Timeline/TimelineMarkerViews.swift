import AppKit
import CoreMedia
import SwiftUI

/// What a marker's flag does, wherever it is drawn: on the ruler, a
/// section or a clip. The defaults do nothing.
struct MarkerActions {
    /// A click: the playhead goes to the marker.
    var seek: (CMTime) -> Void = { _ in }
    /// The snap target near a time, leaving out what the marker is on;
    /// nil with snapping off or nothing near.
    var snap: (CMTime, PlacedMarker) -> CMTime? = { _, _ in nil }
    /// Where a marker dragged to a time would land.
    var resolve: (PlacedMarker.ID, CMTime) -> CMTime? = { _, _ in nil }
    var move: (PlacedMarker.ID, CMTime) -> Void = { _, _ in }
    /// Asks for a new name.
    var rename: (PlacedMarker) -> Void = { _ in }
    var delete: (PlacedMarker.ID) -> Void = { _ in }
    var indicate: (CMTime?) -> Void = { _ in }
}

/// A pennant on a pole at a marker's time, flying to its right.
struct MarkerPennant: Shape {
    /// The pennant's own size; the pole goes on down the frame.
    nonisolated static let size = CGSize(width: 8, height: 8)

    func path(in rect: CGRect) -> Path {
        var path = Path(CGRect(x: rect.minX, y: rect.minY, width: 1.5, height: rect.height))
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + Self.size.width, y: rect.minY + Self.size.height / 2))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + Self.size.height))
        path.closeSubpath()
        return path
    }

    /// Draws a marker in a canvas, its pole from `minY` for `height`.
    static func draw(in context: inout GraphicsContext, atX x: CGFloat, minY: CGFloat, height: CGFloat) {
        let rect = CGRect(x: x - 0.75, y: minY, width: size.width, height: height)
        context.fill(MarkerPennant().path(in: rect), with: .color(Design.timelineMarker))
    }
}

/// A marker on the timeline: click it to go to it, drag it to move it
/// (Escape puts it back), double-click it to name it.
struct MarkerFlag: View {
    let marker: PlacedMarker
    /// Where a timeline time is across the view the flag is laid out in.
    let x: (CMTime) -> CGFloat
    let pixelsPerSecond: CGFloat
    let frameRate: Double
    /// How far its pole goes down.
    let height: CGFloat
    /// False where another tool or a lock has the clip it is on.
    var isEditable = true
    let actions: MarkerActions

    /// Where a drag has it. Kept after the drop until the edit arrives, or
    /// for a moment when it never does.
    @State private var draft: CMTime?
    @State private var escape = EscapableDrag()
    /// Whether the press has gone far enough to be a drag.
    @State private var isDragging = false
    @Environment(DragTimecodeReadout.self) private var readout: DragTimecodeReadout?

    /// How far a press goes before it drags, so a click never moves one.
    private static let dragDistance: CGFloat = 3

    var body: some View {
        let shape = MarkerPennant()
        shape
            .fill(Design.timelineMarker)
            .overlay { shape.stroke(.black.opacity(0.45), lineWidth: 0.5) }
            .frame(width: MarkerPennant.size.width, height: height)
            // Only the pennant takes the pointer: the pole lies over what
            // is under it, which must still be grabbed there.
            .allowsHitTesting(false)
            .overlay(alignment: .topLeading) {
                Color.clear
                    .frame(width: MarkerPennant.size.width + 2, height: MarkerPennant.size.height + 2)
                    .contentShape(Rectangle())
                    .gesture(press)
                    .contextMenu {
                        Button("Go to Marker") { actions.seek(marker.time) }
                        Button("Rename…") { actions.rename(marker) }
                        Divider()
                        Button("Delete Marker", role: .destructive) { actions.delete(marker.id) }
                    }
                    .help(marker.name.isEmpty ? "Marker: click to go to it, drag to move it, double-click to name it" : marker.name)
                    .allowsHitTesting(isEditable)
            }
            .offset(x: x(draft ?? marker.time) - 0.75)
            .onChange(of: marker) { _, _ in if !isDragging { draft = nil } }
            .onDisappear { if isDragging { cancel() } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(marker.title)
            .accessibilityValue("at \(marker.time.timecode(frameRate: frameRate))")
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Moves the playhead to it")
            .accessibilityAction { actions.seek(marker.time) }
            .accessibilityActions {
                let frame = Timeline.frameDuration(for: frameRate)
                Button("Move one frame earlier") { actions.move(marker.id, CMTimeSubtract(marker.time, frame)) }
                Button("Move one frame later") { actions.move(marker.id, CMTimeAdd(marker.time, frame)) }
                Button("Rename marker") { actions.rename(marker) }
                Button("Delete marker") { actions.delete(marker.id) }
            }
    }

    /// Measured in the window, since the flag moves as it is dragged.
    private var press: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { value in
                guard isDragging || abs(value.translation.width) >= Self.dragDistance else { return }
                guard escape.follow(onEscape: cancel) else { return }
                isDragging = true
                let proposed = CMTimeAdd(marker.time, CMTime(seconds: Double(value.translation.width / pixelsPerSecond), preferredTimescale: 48_000))
                let target = actions.snap(proposed, marker)
                guard let landing = actions.resolve(marker.id, target ?? proposed) else { return }
                // Held at an end of what it is on, it isn't on the target.
                actions.indicate(target.flatMap { abs(CMTimeSubtract($0, landing).seconds) < Timeline.frameDuration(for: frameRate).seconds ? $0 : nil })
                draft = landing
                readout?.show(landing, from: marker.time, pointer: value.location)
            }
            .onEnded { _ in
                guard isDragging else {
                    if NSApp.currentEvent?.clickCount == 2 { actions.rename(marker) } else { actions.seek(marker.time) }
                    return
                }
                isDragging = false
                guard escape.end() else { return }
                readout?.hide()
                actions.indicate(nil)
                guard let landing = draft, landing != marker.time else {
                    draft = nil
                    return
                }
                actions.move(marker.id, landing)
                // An edit that was refused never comes back down.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(500))
                    if draft == landing, !isDragging { draft = nil }
                }
            }
    }

    /// Escape, or the flag going mid-drag: the marker stays where it was.
    /// `isDragging` stays set after Escape, so letting go isn't a click.
    private func cancel() {
        readout?.hide()
        actions.indicate(nil)
        draft = nil
    }
}

/// The timeline's own markers, along the foot of the ruler. A view of its
/// own over it, as they take the pointer and VoiceOver, and the ruler
/// under them is the playhead's.
struct TimelineMarkerLane: View {
    let parent: TimelineView
    let width: CGFloat

    /// Above the status strips along the ruler's foot.
    static let height: CGFloat = 12

    var body: some View {
        let model = parent.viewportModel
        let viewport = parent.viewport(width: width)
        let actions = parent.markerActions(tolerance: parent.snapTolerance(viewport))
        ZStack(alignment: .topLeading) {
            ForEach(parent.timeline.markers) { marker in
                let x = viewport.x(atSeconds: marker.time.seconds)
                if x > -MarkerPennant.size.width, x < viewport.width + 1 {
                    MarkerFlag(
                        marker: PlacedMarker(id: .init(owner: .timeline, marker: marker.id), name: marker.name, time: marker.time),
                        x: { viewport.x(atSeconds: $0.seconds) }, pixelsPerSecond: viewport.pixelsPerSecond,
                        frameRate: parent.timeline.frameRate, height: Self.height, actions: actions
                    )
                }
            }
        }
        .frame(width: viewport.width, height: Self.height, alignment: .topLeading)
        .rubberBandStretch(model.zoomBand)
        .rubberBandScroll(model.scrollBand, length: model.trackAreaWidth)
        .clipped()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Markers")
    }
}

/// Faint lines down the tracks under the timeline's own markers. Those of
/// sections and clips stay on what they are on.
struct TimelineMarkerLines: View {
    let markers: [TimelineMarker]
    let viewport: TimelineViewport
    let rulerHeight: CGFloat
    let height: CGFloat

    var body: some View {
        Canvas { context, size in
            for marker in markers {
                let x = viewport.x(atSeconds: marker.time.seconds)
                guard x >= -1, x <= size.width + 1 else { continue }
                context.fill(
                    Path(CGRect(x: x - 0.5, y: rulerHeight, width: 1, height: max(0, height - rulerHeight))),
                    with: .color(Design.timelineMarker.opacity(0.4))
                )
            }
        }
        .frame(width: viewport.width, height: height)
        .decorative()
    }
}

// M, the Timeline menu's marker items and what the flags do.
extension TimelineView {
    func markerActions(tolerance: CMTime) -> MarkerActions {
        MarkerActions(
            seek: { parkPlayhead(at: $0) },
            snap: { [liveSnap] time, marker in
                liveSnap.targets?.nearest(to: time, within: tolerance, excluding: marker.snapOwnerID, framed: true)
            },
            resolve: { id, time in host.readProject().resolvedMarkerMove(id, in: timelineID, to: time) },
            move: { id, time in host.dispatch(.editProject { $0.moveMarker(id, in: timelineID, to: time) }) },
            rename: { beginRenamingMarker($0) },
            delete: { id in host.dispatch(.editProject { $0.deleteMarker(id, in: timelineID) }) },
            indicate: { viewportModel.snapIndicator = $0 }
        )
    }

    /// What M marks, by the same order as `deleteSelection`: the clips
    /// picked together, the selected section, the selected layer's clips
    /// (the one at the playhead is marked), the selected clip, or with
    /// none of them, or the loop region selected, the timeline.
    var markerOwners: [MarkerOwner] {
        if isLoopSelected { return [.timeline] }
        if !groupSelection.isEmpty { return groupSelection.map { .clip($0) } }
        if let selectedSectionID, timeline.sections.contains(where: { $0.id == selectedSectionID }) { return [.section(selectedSectionID)] }
        if let selectedLayerID, let layer = timeline.layer(id: selectedLayerID) { return layer.clips.map { .clip($0.id) } }
        if let selection, selection.timelineID == timelineID { return [.clip(selection.timelineClipID)] }
        return [.timeline]
    }

    /// M: marks what is selected at the playhead, while playing too, or
    /// takes the marker there away. Says so when the playhead isn't on it.
    func toggleMarker() {
        let owners = markerOwners
        let time = livePlayheadTime
        guard let timeline = host.readProject().timeline(id: timelineID) else { return }
        guard owners.contains(where: { timeline.canMark($0, at: time) }) else {
            let what = switch owners.first {
            case .section: "the selected section"
            case .clip where owners.count > 1: "a selected clip"
            default: "the selected clip"
            }
            RefusalNotice.shared.tell("Move the playhead onto \(what) to mark it, or select nothing to mark the timeline.")
            return
        }
        var done: MarkerToggle?
        host.dispatch(.editProject { done = $0.toggleMarkers(on: owners, at: time, in: timelineID) })
        switch done {
        case .added: AccessibilityNotification.Announcement("Marker added").post()
        case .removed: AccessibilityNotification.Announcement("Marker removed").post()
        case nil: break
        }
    }

    /// The nearest marker after the playhead, or before it, on anything.
    /// False when there is none that way.
    @discardableResult
    func jumpToMarker(forward: Bool) -> Bool {
        let now = timeline.snappedToFrame(livePlayheadTime)
        let frames = timeline.placedMarkers().map { timeline.snappedToFrame($0.time) }
        guard let target = forward ? frames.first(where: { $0 > now }) : frames.last(where: { $0 < now }) else { return false }
        parkPlayhead(at: target)
        return true
    }

    /// The markers at the playhead: those on what is selected, or without
    /// any there, whichever are.
    private var markersAtPlayhead: [PlacedMarker] {
        guard let timeline = host.readProject().timeline(id: timelineID) else { return [] }
        let now = timeline.snappedToFrame(livePlayheadTime)
        let here = timeline.placedMarkers().filter { timeline.snappedToFrame($0.time) == now }
        let owners = Set(markerOwners)
        let selected = here.filter { owners.contains($0.id.owner) }
        return selected.isEmpty ? here : selected
    }

    /// Moves the markers at the playhead `frames` frames along, and the
    /// playhead with them: the keyboard path for dragging one. False
    /// without one there.
    @discardableResult
    func nudgeMarker(byFrames frames: Int) -> Bool {
        let markers = markersAtPlayhead
        guard let first = markers.first else { return false }
        let time = CMTimeAdd(timeline.snappedToFrame(first.time), CMTimeMultiply(timeline.frameDuration, multiplier: Int32(clamping: frames)))
        guard let landing = host.readProject().resolvedMarkerMove(first.id, in: timelineID, to: time) else { return true }
        host.dispatch(.editProject { project in
            for marker in markers { project.moveMarker(marker.id, in: timelineID, to: time) }
        })
        parkPlayhead(at: landing)
        return true
    }

    func renameMarkerAtPlayhead() {
        if let marker = markersAtPlayhead.first { beginRenamingMarker(marker) }
    }

    private func beginRenamingMarker(_ marker: PlacedMarker) {
        markerName = marker.name
        renamingMarker = marker
    }

    /// An empty name is one too: the marker goes without.
    func commitMarkerName() {
        guard let marker = renamingMarker else { return }
        let name = markerName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name != marker.name else { return }
        host.dispatch(.editProject { $0.renameMarker(marker.id, in: timelineID, to: name) })
    }
}
