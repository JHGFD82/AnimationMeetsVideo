import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// A clip block clicked, dragged and cancelled with real events (see
/// `EventHarness`; run with `UI_EVENTS=1`).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct ClipBlockInteractionTests {
    /// What the block asked for.
    @MainActor
    final class Calls {
        var selects = 0
        var blades: [CMTime] = []
        var moves: [CMTime] = []
        var toggles = 0
        var ranges = 0
        var groupMoves: [CMTime] = []
        var groupShifts: [LayerShift?] = []
        /// What the next move's edit answers: made, or refused.
        var movesAreMade = true

        /// Clicks heard, whatever they did.
        var clicksHeard: Int { selects + toggles + ranges + blades.count }

        /// Every count, and the keys of the last press, for a failed
        /// expectation: a click whose press carried Shift or Command is a
        /// range or a toggle, not a select (`SelectClick.current`), which
        /// tells a click that was lost from one read with other keys.
        var heard: String {
            "selects \(selects), toggles \(toggles), ranges \(ranges), blades \(blades.count), moves \(moves.count)"
                + ", keys at the press \(ClickKeys.current.rawValue)"
        }
    }

    /// The tool, changed while the block is up.
    @MainActor @Observable
    final class Tool {
        var tool: TimelineTool
        /// The tool the block was last drawn with, which a click is taken
        /// by; not observed, so noting it draws nothing again.
        @ObservationIgnored var drawn: TimelineTool?
        init(_ tool: TimelineTool) { self.tool = tool }
    }

    /// A four-second clip at 50 points a second: 200 by 40 points, from
    /// the window's left edge.
    private struct Block: View {
        let tool: Tool
        let box: LiveClipHandlers
        var readout: DragTimecodeReadout?
        /// Whether the clip is picked with others.
        var inGroup = false

        var body: some View {
            tool.drawn = tool.tool
            var model = ClipBlockModel.sample(Self.clip, selected: inGroup, tool: tool.tool)
            model.isInGroup = inGroup
            return ClipBlockView(model: model, handlers: box)
                .environment(readout)
        }

        static let clip = TimelineClip(id: clipID, source: .media(UUID()), startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 4, timescale: 1))

        static let clipID = UUID()
    }

    private func harness(_ tool: Tool, _ calls: Calls, readout: DragTimecodeReadout? = nil, inGroup: Bool = false) -> EventHarness {
        var handlers = ClipBlockHandlers.inert(
            onSelect: { calls.selects += 1 },
            onToggleInGroup: { calls.toggles += 1 },
            onSelectRange: { calls.ranges += 1 },
            onMove: { start, _ in
                calls.moves.append(start)
                return calls.movesAreMade
            },
            onMoveGroup: { delta, shift in
                calls.groupMoves.append(delta)
                calls.groupShifts.append(shift)
                return true
            }
        )
        handlers.onBlade = { calls.blades.append($0) }
        // Over the lower half of the window is the layer below.
        handlers.resolveGroupMove = { delta, pointer in
            guard let pointer, pointer.y > 30 else { return GroupMovePreview(delta: delta) }
            return GroupMovePreview(delta: delta, shift: LayerShift(kind: .video, by: 1), target: .init(layerID: UUID(), offsetY: 40))
        }
        // Lands wherever it is asked to, on its own layer.
        handlers.resolveMove = { start, _ in ClipMovePreview(start: CMTimeMaximum(.zero, start), layerID: nil, offsetY: 0) }
        handlers.resolveTrimEnd = { end in
            var trimmed = Block.clip
            trimmed.trimEnd = end
            return trimmed
        }
        handlers.resolveSlip = { delta in
            var slipped = Block.clip
            slipped.trimStart = CMTimeAdd(slipped.trimStart, delta)
            slipped.trimEnd = CMTimeAdd(slipped.trimEnd, delta)
            return slipped
        }
        return EventHarness(
            Block(tool: tool, box: LiveClipHandlers(handlers), readout: readout, inGroup: inGroup), size: CGSize(width: 400, height: 40)
        )
    }

    private let middle = CGPoint(x: 100, y: 20)

    /// The time a reading shows, in seconds; NaN for anything else.
    private static func seconds(_ value: DragTimecodeReadout.Value?) -> Double {
        guard case .time(let time) = value else { return .nan }
        return time.seconds
    }

    @Test func aClickSelectsWithTheArrowAndCutsWithTheBlade() async throws {
        let calls = Calls()
        let tool = Tool(.arrow)
        let harness = harness(tool, calls)
        try await harness.click(at: middle)
        try await waitUntil("the click to be heard; \(harness.delivered)") { calls.clicksHeard == 1 }
        #expect(calls.selects == 1, "\(calls.heard)")
        #expect(calls.blades.isEmpty, "\(calls.heard)")

        // The blade's hover overlay doesn't take its click. Clicked once the
        // block is drawn with the blade, not a fixed time after the switch,
        // which a busy Mac may not have drawn yet (a guess for F5's miss at
        // 106, not seen: if it misses again, `drawn` tells which).
        tool.tool = .blade
        try await waitUntil("the block to be drawn with the blade") { tool.drawn == .blade }
        try await harness.click(at: middle)
        try await waitUntil("the click to be heard") { calls.clicksHeard == 2 }
        #expect(calls.blades.count == 1, "\(calls.heard), drawn with \(String(describing: tool.drawn))")
        #expect(calls.selects == 1, "\(calls.heard), drawn with \(String(describing: tool.drawn))")
    }

    /// A click is heard however busy the main actor is around it. Another
    /// test's work on the main actor, run while the button was down, made
    /// a click held over a second, which SwiftUI doesn't take for a tap,
    /// and the first click of a whole-suite run went unheard (F5).
    @Test func aClickIsHeardThoughTheMainActorIsBusyAroundIt() async throws {
        let calls = Calls()
        let harness = harness(Tool(.arrow), calls)
        // Queued now, it runs at the click's first wait on the main actor.
        Task { @MainActor in Self.keepTheMainActorBusy(seconds: 1.2) }
        try await harness.click(at: middle)
        try await waitUntil("the click to be heard; \(harness.delivered)") { calls.clicksHeard == 1 }
        #expect(calls.selects == 1, "\(calls.heard)")
    }

    /// Blocks the main thread, as another test's synchronous work would.
    private static func keepTheMainActorBusy(seconds: Double) {
        Thread.sleep(forTimeInterval: seconds)
    }

    /// How long a press SwiftUI still takes for a tap: ten clicks on fresh
    /// blocks for each hold, reported on standard error. On 2026-12-01 every
    /// one was heard at 0 and 60 ms, none at a second (F5). Gated:
    ///
    ///     UI_EVENTS=1 CLICK_HOLD_PROBE=1 swift test --filter 'ClipBlockInteractionTests/clickHeldProbe'
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CLICK_HOLD_PROBE"] != nil), arguments: [0.0, 0.06, 1.0])
    func clickHeldProbe(seconds: Double) async throws {
        var heard = 0
        for _ in 0..<10 {
            let calls = Calls()
            let harness = harness(Tool(.arrow), calls)
            harness.mouse(.leftMouseDown, at: middle)
            if seconds > 0 { try await Task.sleep(for: .seconds(seconds)) } // real time: the hold is what is tried.
            harness.mouse(.leftMouseUp, at: middle)
            let start = ContinuousClock.now
            while calls.clicksHeard == 0, ContinuousClock.now - start < .seconds(3) {
                try await Task.sleep(for: .milliseconds(20)) // real time: gives up after 3 s, reporting either way.
            }
            heard += calls.clicksHeard
        }
        FileHandle.standardError.write(Data("CLICK_HOLD_PROBE held \(seconds) s: \(heard) of 10 heard\n".utf8))
    }

    /// A Shift-click picks the run by the keys its press carried, though
    /// Shift was let go before the tap is heard.
    @Test func aShiftClickExtendsThoughShiftIsUpWhenItIsHeard() async throws {
        let calls = Calls()
        let harness = harness(Tool(.arrow), calls)
        harness.mouse(.leftMouseDown, at: middle, flags: .shift)
        harness.mouse(.leftMouseUp, at: middle)
        try await waitUntil("the click to be heard") { calls.clicksHeard > 0 }
        #expect(calls.ranges == 1, "\(calls.heard)")
        #expect(calls.selects == 0, "\(calls.heard)")
    }

    /// A clip picked with others moves them all by as much, not alone.
    @Test func draggingAPickedClipMovesTheGroup() async throws {
        let calls = Calls()
        let harness = harness(Tool(.arrow), calls, inGroup: true)
        try await harness.press(at: middle, dragTo: CGPoint(x: 150, y: 20))
        harness.mouse(.leftMouseUp, at: CGPoint(x: 150, y: 20))
        try await harness.settle(250)
        #expect(calls.moves.isEmpty)
        #expect(calls.groupMoves.count == 1)
        #expect(abs((calls.groupMoves.first?.seconds ?? 0) - 1) < 0.05)
    }

    /// Straight down onto the next layer is a move too, with no time in it.
    @Test func draggingAPickedClipDownMovesTheGroupAcrossLayers() async throws {
        let calls = Calls()
        let harness = harness(Tool(.arrow), calls, inGroup: true)
        try await harness.press(at: CGPoint(x: 100, y: 10), dragTo: CGPoint(x: 100, y: 36))
        harness.mouse(.leftMouseUp, at: CGPoint(x: 100, y: 36))
        try await waitUntil("the group to be moved") { calls.groupMoves.count == 1 }
        #expect(calls.groupMoves == [.zero])
        #expect(calls.groupShifts == [LayerShift(kind: .video, by: 1)])
    }

    @Test func aDragMovesTheClip() async throws {
        let calls = Calls()
        let harness = harness(Tool(.arrow), calls)
        try await harness.press(at: middle, dragTo: CGPoint(x: 150, y: 20))
        harness.mouse(.leftMouseUp, at: CGPoint(x: 150, y: 20))
        try await harness.settle(250)
        #expect(calls.moves.count == 1)
        #expect(abs((calls.moves.first?.seconds ?? 0) - 1) < 0.05)
        #expect(!DragEscape.isActive)
    }

    /// While moving, the box over the pointer shows where the clip will
    /// start and how far that is; Escape takes it away.
    @Test func aMoveShowsItsTimecodeOverThePointer() async throws {
        let readout = DragTimecodeReadout()
        let harness = harness(Tool(.arrow), Calls(), readout: readout)
        try await harness.press(at: middle, dragTo: CGPoint(x: 150, y: 20))
        let reading = try #require(readout.reading)
        #expect(abs(Self.seconds(reading.value) - 1) < 0.05)
        #expect(abs(reading.moved.seconds - 1) < 0.05)
        #expect(abs(reading.pointer.x - 150) < 1)
        harness.escape()
        try await harness.settle()
        #expect(readout.reading == nil)
        harness.mouse(.leftMouseUp, at: CGPoint(x: 150, y: 20))
        try await harness.settle(250)
        #expect(readout.reading == nil)
    }

    /// Trimming the end shows where the end will be, and that it moved
    /// back; letting go takes the box away.
    @Test func aTrimShowsTheEdgesTimecode() async throws {
        let readout = DragTimecodeReadout()
        let harness = harness(Tool(.arrow), Calls(), readout: readout)
        try await harness.press(at: CGPoint(x: 200, y: 20), dragTo: CGPoint(x: 150, y: 20))
        let reading = try #require(readout.reading)
        #expect(abs(Self.seconds(reading.value) - 3) < 0.05)
        #expect(abs(reading.moved.seconds + 1) < 0.05)
        harness.mouse(.leftMouseUp, at: CGPoint(x: 150, y: 20))
        try await harness.settle(250)
        #expect(readout.reading == nil)
    }

    /// Slipping shows only how far the footage moved: dragging right
    /// brings earlier frames in.
    @Test func aSlipShowsOnlyItsChange() async throws {
        let readout = DragTimecodeReadout()
        let harness = harness(Tool(.slip), Calls(), readout: readout)
        try await harness.press(at: middle, dragTo: CGPoint(x: 150, y: 20))
        let reading = try #require(readout.reading)
        #expect(reading.value == nil)
        #expect(abs(reading.moved.seconds + 1) < 0.05)
        harness.mouse(.leftMouseUp, at: CGPoint(x: 150, y: 20))
        try await harness.settle(250)
        #expect(readout.reading == nil)
    }

    /// Escape mid-move: nothing is edited, and the next drag works.
    @Test func escapeCancelsAMoveAndTheNextDragStillMoves() async throws {
        let calls = Calls()
        let harness = harness(Tool(.arrow), calls)
        try await harness.press(at: middle, dragTo: CGPoint(x: 150, y: 20))
        #expect(DragEscape.isActive)
        harness.escape()
        try await harness.settle()
        #expect(!DragEscape.isActive)
        // Moving on after Escape, the button still down, does nothing.
        harness.mouse(.leftMouseDragged, at: CGPoint(x: 200, y: 20))
        try await harness.settle()
        harness.mouse(.leftMouseUp, at: CGPoint(x: 200, y: 20))
        try await harness.settle(250)
        #expect(calls.moves.isEmpty)

        try await harness.press(at: middle, dragTo: CGPoint(x: 150, y: 20))
        harness.mouse(.leftMouseUp, at: CGPoint(x: 150, y: 20))
        try await harness.settle(250)
        #expect(calls.moves.count == 1)
    }

    /// Escape and the button coming up in the same turn: not committed.
    @Test func escapeJustBeforeLettingGoCommitsNothing() async throws {
        let calls = Calls()
        let harness = harness(Tool(.arrow), calls)
        try await harness.press(at: middle, dragTo: CGPoint(x: 150, y: 20))
        harness.escape()
        harness.mouse(.leftMouseUp, at: CGPoint(x: 150, y: 20))
        try await harness.settle(250)
        #expect(calls.moves.isEmpty)
        #expect(!DragEscape.isActive)
    }

    /// Outside a drag, Escape isn't the block's: the timeline's own
    /// Escape (select nothing) stands aside only while `isActive`.
    @Test func escapeOutsideADragIsLeftToTheTimeline() async throws {
        let calls = Calls()
        let harness = harness(Tool(.arrow), calls)
        try await harness.click(at: middle)
        #expect(!DragEscape.isActive)
        harness.escape()
        try await harness.settle()
        #expect(!DragEscape.isActive)
    }

    @Test func aRefusedMoveIsAskedForOnce() async throws {
        let calls = Calls()
        calls.movesAreMade = false
        let harness = harness(Tool(.arrow), calls)
        try await harness.press(at: middle, dragTo: CGPoint(x: 150, y: 20))
        harness.mouse(.leftMouseUp, at: CGPoint(x: 150, y: 20))
        try await harness.settle(250)
        #expect(calls.moves.count == 1)
    }

    /// Back to the arrow from the slip tool, dragging moves the clip again.
    @Test func theArrowMovesAClipAfterTheSlipTool() async throws {
        let calls = Calls()
        let tool = Tool(.slip)
        let harness = harness(tool, calls)
        try await harness.press(at: middle, dragTo: CGPoint(x: 150, y: 20))
        harness.mouse(.leftMouseUp, at: CGPoint(x: 150, y: 20))
        try await harness.settle(250)
        #expect(calls.moves.isEmpty)

        tool.tool = .arrow
        try await waitUntil("the block to be drawn with the arrow") { tool.drawn == .arrow }
        try await harness.press(at: middle, dragTo: CGPoint(x: 150, y: 20))
        harness.mouse(.leftMouseUp, at: CGPoint(x: 150, y: 20))
        try await waitUntil("the move") { !calls.moves.isEmpty }
        #expect(calls.moves.count == 1)
    }
}
}
