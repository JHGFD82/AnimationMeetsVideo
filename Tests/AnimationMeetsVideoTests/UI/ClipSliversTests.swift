import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

private func seconds(_ value: Double) -> CMTime {
    CMTime(seconds: value, preferredTimescale: 600)
}

/// `count` clips of `length` seconds, end to end from 0 s.
private func clips(_ count: Int, length: Double) -> [TimelineClip] {
    (0..<count).map {
        TimelineClip(id: UUID(), source: .adjustment, startOffset: seconds(Double($0) * length), trimStart: .zero, trimEnd: seconds(length))
    }
}

/// Which clips of a row are too narrow for a block of their own, and which
/// of those get one anyway (`LayerClipRow`).
struct ClipSliversTests {
    @Test func aClipNarrowerThanAPressIsNarrow() {
        let clip = clips(1, length: 1)[0]
        #expect(LayerClipRow.isNarrow(clip, pixelsPerSecond: 5.9))
        #expect(!LayerClipRow.isNarrow(clip, pixelsPerSecond: 6))
    }

    @Test func thePointerIsOverTheClipItIsIn() {
        let row = clips(5, length: 1)
        #expect(LayerClipRow.clipID(atX: 5, among: row, pixelsPerSecond: 2) == row[2].id)
        // On a cut, the clip that starts there.
        #expect(LayerClipRow.clipID(atX: 4, among: row, pixelsPerSecond: 2) == row[2].id)
    }

    @Test func thePointerReachesAClipJustBesideIt() {
        let row = [clips(1, length: 1)[0], clips(11, length: 1)[10]]
        // The first ends at 2 points, the second starts at 20.
        #expect(LayerClipRow.clipID(atX: 4, among: row, pixelsPerSecond: 2) == row[0].id)
        #expect(LayerClipRow.clipID(atX: 18, among: row, pixelsPerSecond: 2) == row[1].id)
        #expect(LayerClipRow.clipID(atX: 11, among: row, pixelsPerSecond: 2) == nil)
    }

    /// Zoomed out, what is still to be rendered shows along the clips as
    /// it does on their own blocks.
    @Test func narrowClipsShowWhatIsStillToRender() {
        let slivers = (0..<3).map { ClipSlivers.Sliver(clipID: UUID(), x: CGFloat($0) * 4, width: 4, tone: .blue) }
        let progress = [slivers[1].clipID: 0.0, slivers[2].clipID: 0.5]
        let bars = ClipSlivers.progressBars(slivers, height: 40) { progress[$0] }
        #expect(bars.pending == [CGRect(x: 4, y: 37, width: 4, height: 3), CGRect(x: 8, y: 37, width: 4, height: 3)])
        #expect(bars.done == [CGRect(x: 8, y: 37, width: 2, height: 3)])
    }

    /// A drag of an edge can go to the clip beside it, which must have a
    /// block to take it.
    @Test func theClipsBesideOneInUseHaveBlocksToo() {
        let row = clips(5, length: 1)
        #expect(LayerClipRow.wholeClipIDs([row[2].id], among: row) == Set(row[1...3].map(\.id)))
        #expect(LayerClipRow.wholeClipIDs([row[0].id], among: row) == Set(row[0...1].map(\.id)))
        #expect(LayerClipRow.wholeClipIDs([], among: row).isEmpty)
    }
}

extension EventSuites {
/// Clips two points wide, drawn together, pressed and dragged with real
/// events (see `EventHarness`; run with `UI_EVENTS=1`) as their own blocks
/// would be.
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct ClipSliversEventTests {
    @MainActor
    final class Calls {
        var selected: [UUID] = []
        var toggled: [UUID] = []
        var bladed: [UUID] = []
        var trimmed: [UUID] = []
        var moved: [(id: UUID, start: CMTime)] = []

        var heard: String { "selected \(selected.count), toggled \(toggled.count), bladed \(bladed.count), moved \(moved.count), trimmed \(trimmed.count)" }
    }

    /// 100 clips of a second, at two points a second unless said.
    private let row = clips(100, length: 1)

    private func harness(_ calls: Calls, tool: TimelineTool = .arrow, pixelsPerSecond: CGFloat = 2) -> EventHarness {
        let layer = TimelineLayer(kind: .video, clips: row)
        var project = EditingProject.empty
        project.timelines[0].layers = [layer]
        let view = LayerClipRow(
            layer: layer, name: "Video", frameRate: 24, project: project, structure: project, timelineID: project.rootTimelineID,
            selection: nil, groupSelected: [], onToggleGroup: { calls.toggled.append($0) }, onSelectRange: { _ in },
            resolveGroupMove: { delta, _ in GroupMovePreview(delta: delta) }, onGroupMovePreview: { _ in },
            onMoveGroup: { _, _ in true }, onMoveLayers: { _, _ in }, onOpenTimeline: { _, _ in },
            pixelsPerSecond: pixelsPerSecond, width: 600, height: 40, showsChannels: false, visibleX: 0...600,
            onSelectClip: { calls.selected.append($0.id) },
            resolveMove: { _, _, start in ClipMovePreview(start: start, layerID: nil, offsetY: 0) },
            onMoveClip: { id, _, start in
                calls.moved.append((id, start))
                return true
            },
            onMoveClipToNewLayer: { _, _, _ in false }, onDraggingClip: { _ in }, pushed: [:], onMovePreview: { _ in },
            onDropScenes: { _, _ in false }, onEditJoint: { _ in }, 
            onTrimClipStart: { id, _ in
                calls.trimmed.append(id)
                return true
            },
            onTrimClipEnd: { id, _ in
                calls.trimmed.append(id)
                return true
            },
            onRetimeClip: { _, _, _ in true }, onLoopClip: { _, _, _ in true }, onSetIteration: { _, _ in true }, sceneTracks: { [:] }, onSetTransition: { _, _, _ in }, onRemoveTransition: { _, _ in },
            onSelectTransition: { _, _ in }, onSetTransitionCurve: { _, _, _ in }, onDetachAudio: { _ in }, tool: tool, snap: { $0 },
            onBlade: { id, _ in calls.bladed.append(id) }, onSlip: { _, _ in true }, liveSnap: LiveSnapTargets(), snapTolerance: .zero,
            onSnapIndicator: { _ in }, onTrimPreview: { _, _ in }, onApplyJointEdit: { _, _ in }, onSetTransitionDuration: { _, _, _ in },
            onAddEffect: { _, _ in }, onApplyPreset: { _, _ in }, onPasteEffects: { _ in }, onClipboard: { _, _ in },
            onCopyClip: { _, _, _, _ in }, onDropFiles: { _, _ in }, onDropGenerator: { _, _ in }, onSetPassThrough: { _, _ in },
            showsVolumeLines: false, onEditTime: { _, _ in }, onEditClip: { _, _ in }, onSetReach: { _, _ in },
            onAttachToMusic: { _, _ in }, onMotionDesign: { _ in }, onMaskDesign: { _ in }, onConformTimeline: { _ in }
        )
        return EventHarness(view, size: CGSize(width: 600, height: 40))
    }

    /// The middle of the clip at `index`.
    private func point(_ index: Int, pixelsPerSecond: CGFloat = 2) -> CGPoint {
        CGPoint(x: (CGFloat(index) + 0.5) * pixelsPerSecond, y: 20)
    }

    @Test func clickingANarrowClipSelectsIt() async throws {
        let calls = Calls()
        let harness = harness(calls)
        try await harness.settle()
        try await harness.click(at: point(40))
        #expect(calls.selected == [row[40].id], "\(calls.heard); \(harness.delivered)")
    }

    /// Its own block once clicked, under the next clip's press area.
    @Test func aSecondClickReachesTheSameClip() async throws {
        let calls = Calls()
        let harness = harness(calls)
        try await harness.settle()
        try await harness.click(at: point(40))
        try await harness.settle(400)
        try await harness.click(at: point(40))
        #expect(calls.selected == [row[40].id, row[40].id], "\(calls.heard); \(harness.delivered)")
    }

    @Test func commandClickingANarrowClipPicksIt() async throws {
        let calls = Calls()
        let harness = harness(calls)
        try await harness.settle()
        try await harness.click(at: point(40), flags: .command)
        #expect(calls.toggled == [row[40].id], "\(calls.heard); \(harness.delivered)")
        #expect(calls.selected.isEmpty)
    }

    @Test func theBladeCutsANarrowClip() async throws {
        let calls = Calls()
        let harness = harness(calls, tool: .blade)
        try await harness.settle()
        try await harness.click(at: point(40))
        #expect(calls.bladed == [row[40].id], "\(calls.heard); \(harness.delivered)")
    }

    /// Once the pointer has been on it, which a click stands for here:
    /// SwiftUI hears only the real pointer hover.
    @Test func draggingANarrowClipMovesIt() async throws {
        let calls = Calls()
        let from = point(40, pixelsPerSecond: 5)
        let harness = harness(calls, pixelsPerSecond: 5)
        try await harness.settle()
        try await harness.click(at: from)
        try await harness.press(at: from, dragTo: CGPoint(x: from.x + 60, y: 20))
        harness.mouse(.leftMouseUp, at: CGPoint(x: from.x + 60, y: 20))
        try await harness.settle(250)
        #expect(calls.moved.map(\.id) == [row[40].id], "\(calls.heard); \(harness.delivered)")
        #expect(abs((calls.moved.first?.start.seconds ?? 0) - 52) < 1)
    }
}
}
