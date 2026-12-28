import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// The Trim tool: where on a clip it does what, and its keys.
@MainActor
struct TrimToolTests {
    @Test func tPicksItAndSoDoesTheSlipToolsY() {
        #expect(TimelineTool(shortcutKey: "t") == .trim)
        #expect(TimelineTool(shortcutKey: "y") == .trim)
        #expect(TimelineTool(shortcutKey: "q") == nil)
        for tool in TimelineTool.allCases {
            #expect(NSImage(systemSymbolName: tool.systemImage, accessibilityDescription: nil) != nil, "\(tool)")
        }
    }

    /// At a cut the roll is nearest it and the ripple next; an edge with
    /// nothing beside it ripples, from a little outside.
    @Test func whereAPressIsSaysTheEdit() {
        let parts = TrimPart.parts(ofClipWidth: 200, cuts: ClipCuts(leading: true, trailing: false))
        #expect(parts.map(\.edit) == [.roll(.leading), .ripple(.leading), .ripple(.trailing)])
        #expect(parts[0].x == 0)
        #expect(parts[1].x == parts[0].width)
        #expect(parts[1].x + parts[1].width == TrimPart.reach)
        #expect(parts[2].x + parts[2].width == 200 + TrimPart.outside)
    }

    /// However narrow the clip, half of it is left to slip, and no part
    /// lies over another.
    @Test(arguments: [6.0, 12, 30, 48, 500]) func theMiddleIsLeftToSlip(width: CGFloat) {
        let parts = TrimPart.parts(ofClipWidth: width, cuts: ClipCuts(leading: true, trailing: true))
        #expect(parts.map(\.edit) == [.roll(.leading), .ripple(.leading), .ripple(.trailing), .roll(.trailing)])
        for (part, next) in zip(parts, parts.dropFirst()) { #expect(part.x + part.width <= next.x + 0.001) }
        #expect(parts[2].x - (parts[1].x + parts[1].width) >= width / 2 - 0.001)
    }

    /// Held at the end of the footage, the edge of this clip that is at the
    /// cut turns red, whichever clip has run out.
    @Test func theEdgeOutOfFootageIsMarked() throws {
        let row = TrimRowFixture()
        let t = row.project.rootTimelineID
        func stop(_ edit: TrimEdit, _ frames: Int64) throws -> ClipEdge? {
            let result = try #require(row.project.resolvedTrimEdit(
                edit, of: row.b, in: t, layer: row.layerID, by: CMTime(value: frames, timescale: 24)
            ))
            return ClipBlockView.footageStop(in: result, of: row.b)
        }
        #expect(try stop(.ripple(.trailing), 500) == .trailing)
        #expect(try stop(.ripple(.leading), -500) == .leading)
        #expect(try stop(.ripple(.trailing), 5) == nil)
        row.project.timelines[0].layers[0].clips[0].trimEnd = CMTime(value: 230, timescale: 24)
        row.project.timelines[0].layers[0].clips[0].trimStart = CMTime(value: 182, timescale: 24)
        // The clip before has ten frames left, so its cut is what stops.
        #expect(try stop(.roll(.leading), 40) == .leading)
        #expect(try stop(.slide, 40) == .leading)
    }

    @Test func theNearestEditPointIsPicked() {
        let row = TrimRowFixture()
        let t = row.project.rootTimelineID
        func point(_ frame: Int64, _ side: EditPointSide) -> EditPoint? {
            row.project.editPoint(nearest: CMTime(value: frame, timescale: 24), side: side, in: t, layer: row.layerID)
        }
        #expect(point(50, .left) == EditPoint(layerID: row.layerID, clipID: row.a, edit: .ripple(.trailing)))
        #expect(point(50, .right) == EditPoint(layerID: row.layerID, clipID: row.b, edit: .ripple(.leading)))
        #expect(point(90, .both) == EditPoint(layerID: row.layerID, clipID: row.c, edit: .roll(.leading)))
        // No two clips meet at the start or the end.
        #expect(point(0, .both)?.clipID == row.b)
        #expect(point(500, .left)?.clipID == row.c)
        row.project.timelines[0].layers[0].clips.removeLast(2)
        #expect(point(50, .both) == nil)
    }

    @Test func theViewerShowsTheClipsEitherSide() {
        let row = TrimRowFixture()
        let clips = row.project.timelines[0].layers[0].clips
        func beside(_ edit: TrimEdit, _ id: UUID) -> [UUID?] {
            let found = row.project.clipsBeside(edit, of: id, among: clips)
            return [found.outgoing?.id, found.incoming?.id]
        }
        #expect(beside(.roll(.leading), row.b) == [row.a, row.b])
        #expect(beside(.ripple(.trailing), row.b) == [row.b, row.c])
        #expect(beside(.slide, row.b) == [row.a, row.c])
        #expect(beside(.ripple(.leading), row.a) == [nil, row.a])
    }

    @Test func aCutPreviewShowsTheSidesThereAre() {
        let model = TrimPreviewModel()
        let frame = TrimPreviewFrame(source: .file(URL(fileURLWithPath: "/dev/null")), time: .zero, label: CMTime(value: 2, timescale: 1))
        model.showCut(outgoing: nil, incoming: frame)
        #expect(model.isActive && model.isCut)
        #expect(model.frames == .last)
        #expect(model.lastTime == frame.label)
        model.showCut(outgoing: frame, incoming: frame)
        #expect(model.frames == .both)
        // Between two clips with no pictures there is nothing to show.
        model.showCut(outgoing: nil, incoming: nil)
        #expect(!model.isActive && !model.isCut)
    }

    /// Tapped, a tool's key picks it; held, or used while down, it only
    /// lends it.
    @Test func aToolsKeyHeldLendsTheTool() {
        func hold() -> ToolHold { ToolHold(previous: .arrow, chosen: .trim, keyCode: 17, pressedAt: 10, presses: 3) }
        var tapped = hold(), held = hold(), used = hold(), dragging = hold()
        #expect(tapped.released(at: 10.1, presses: 3, isDragging: false) == .keeps)
        #expect(held.released(at: 11, presses: 3, isDragging: false) == .restores)
        #expect(used.released(at: 10.1, presses: 4, isDragging: false) == .restores)
        #expect(dragging.released(at: 11, presses: 4, isDragging: true) == .waits)
        #expect(dragging.waitsForDrag)
    }
}

extension EventSuites {
/// The Trim tool's drags on a row of clips with real events (see
/// `EventHarness`; run with `UI_EVENTS=1`). The clips meet at x 200 and 400.
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct TrimToolEventTests {
    private func drag(from x: CGFloat, to end: CGFloat, flags: NSEvent.ModifierFlags = [], on row: TrimRowFixture) async throws {
        let harness = EventHarness(row.view(), size: CGSize(width: 600, height: 40))
        try await harness.settle()
        try await harness.press(at: CGPoint(x: x, y: 20), dragTo: CGPoint(x: end, y: 20), flags: flags)
        harness.mouse(.leftMouseUp, at: CGPoint(x: end, y: 20), flags: flags)
        try await harness.settle(250)
    }

    @Test func eachPartOfAClipMakesItsEdit() async throws {
        for (x, edit, clip) in [
            (CGFloat(202), TrimEdit.roll(.leading), 1), (198, .roll(.trailing), 0),
            (209, .ripple(.leading), 1), (191, .ripple(.trailing), 0),
        ] {
            let row = TrimRowFixture()
            try await drag(from: x, to: x + 50, on: row)
            let made = try #require(row.edits.first, "at \(x)")
            #expect(row.edits.count == 1)
            #expect(made.edit == edit)
            #expect(made.clipID == [row.a, row.b][clip])
            #expect(made.by == CMTime(value: 12, timescale: 24))
        }
    }

    @Test func theMiddleSlipsAndWithOptionSlides() async throws {
        let slipped = TrimRowFixture()
        try await drag(from: 300, to: 350, on: slipped)
        #expect(slipped.edits.isEmpty)
        #expect(slipped.slips.count == 1)
        #expect((slipped.slips.first?.seconds ?? 0) < 0)
        let slid = TrimRowFixture()
        try await drag(from: 300, to: 350, flags: .option, on: slid)
        #expect(slid.slips.isEmpty)
        #expect(slid.edits.map(\.edit) == [.slide])
        #expect(slid.edits.first?.by == CMTime(value: 12, timescale: 24))
    }

    @Test func aClickOnACutPicksIt() async throws {
        let row = TrimRowFixture()
        let harness = EventHarness(row.view(), size: CGSize(width: 600, height: 40))
        try await harness.settle()
        try await harness.click(at: CGPoint(x: 202, y: 20))
        try await harness.settle(250)
        #expect(row.picked == [.roll(.leading)])
        #expect(row.edits.isEmpty)
    }

    @Test func escapeDropsTheEdit() async throws {
        let row = TrimRowFixture()
        let harness = EventHarness(row.view(), size: CGSize(width: 600, height: 40))
        try await harness.settle()
        try await harness.press(at: CGPoint(x: 202, y: 20), dragTo: CGPoint(x: 250, y: 20))
        harness.escape()
        try await harness.settle()
        harness.mouse(.leftMouseUp, at: CGPoint(x: 250, y: 20))
        try await harness.settle(250)
        #expect(row.edits.isEmpty)
    }
}
}
