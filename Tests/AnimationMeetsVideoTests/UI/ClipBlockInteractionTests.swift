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

    /// Footage opens in the Color Designer with the arrow, its edge's handle
    /// included, and in the Motion Designer with the retime tool.
    @Test func aDoubleClickOpensADesignerByTheTool() async throws {
        let calls = Calls()
        var opened: [String] = []
        var handlers = ClipBlockHandlers.inert(onSelect: { calls.selects += 1 })
        handlers.effectDesigners = [.color]
        handlers.onDesignEffect = { opened.append($0.name) }
        handlers.onMotionDesign = { opened.append("Motion") }
        let tool = Tool(.arrow)
        let harness = EventHarness(Block(tool: tool, box: LiveClipHandlers(handlers)), size: CGSize(width: 400, height: 40))
        try await harness.doubleClick(at: middle)
        try await waitUntil("the middle to open; \(harness.delivered)") { opened.count == 1 }
        try await harness.settle(Int(NSEvent.doubleClickInterval * 1000) + 100)
        try await harness.doubleClick(at: CGPoint(x: 197, y: 20))
        try await waitUntil("the edge to open; \(harness.delivered)") { opened.count == 2 }
        #expect(opened == ["Color Designer", "Color Designer"])

        tool.tool = .retime
        try await waitUntil("the block to be drawn with the retime tool") { tool.drawn == .retime }
        try await harness.settle(Int(NSEvent.doubleClickInterval * 1000) + 100)
        try await harness.doubleClick(at: middle)
        try await waitUntil("the retime tool to open; \(harness.delivered)") { opened.count == 3 }
        #expect(opened.last == "Motion")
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

    /// Dragged, it leans the way it goes, and stands upright once the
    /// pointer rests and once the move is dropped, having gone as far as it
    /// would without.
    @Test func aDraggedClipLeansAndEndsUpright() async throws {
        let isOn = ClipLean.isOn
        ClipLean.isOn = { true }
        defer { ClipLean.isOn = isOn }
        let calls = Calls()
        let harness = harness(Tool(.arrow), calls)
        func picture() throws -> NSBitmapImageRep {
            let host = try #require(harness.window.contentView)
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            return rep
        }
        /// How far the clip's right edge is ahead near the top of where it
        /// is near the foot, in points.
        func lead() throws -> Double {
            let rep = try picture(), scale = Double(rep.pixelsWide) / 400
            func edge(_ y: Double) throws -> Double {
                func brightness(_ x: Int) throws -> Double {
                    let color = try #require(rep.colorAt(x: x, y: Int(y * scale))?.usingColorSpace(.sRGB))
                    return color.redComponent + color.greenComponent + color.blueComponent
                }
                let empty = try brightness(rep.pixelsWide - 2)
                let end = try stride(from: rep.pixelsWide - 2, through: 0, by: -1).first { try abs(brightness($0) - empty) > 0.25 }
                return Double(end ?? 0) / scale
            }
            return try edge(8) - edge(30)
        }
        func data() throws -> Data { try #require(picture().representation(using: .png, properties: [:])) }
        /// The farthest it leaned on the way there, `step` points a turn.
        func drag(from start: CGFloat, to end: CGFloat, by step: CGFloat) async throws -> Double {
            var most = 0.0
            for x in stride(from: start, through: end, by: step) {
                harness.mouse(.leftMouseDragged, at: CGPoint(x: x, y: 20))
                try await harness.settle(16)
                let lead = try lead()
                if abs(lead) > abs(most) {
                    most = lead
                    if abs(lead) >= 2 { harness.keepPicture(step > 0 ? "clip-leaning" : "clip-leaning-back") }
                }
            }
            return most
        }
        try await harness.settle(300)
        let before = try data()
        #expect(abs(try lead()) < 0.6)
        harness.mouse(.leftMouseDown, at: middle)
        try await harness.settle()
        // Over 22 of its 40 points, 400 points a second is four.
        var right = 0.0, left = 0.0
        for _ in 0..<5 where right < 2 || left > -2 {
            right = max(right, try await drag(from: 110, to: 250, by: 10))
            left = min(left, try await drag(from: 250, to: 110, by: -10))
        }
        #expect(right >= 2, "leaned \(right) going right")
        #expect(left <= -2, "leaned \(left) going left")
        try await waitUntil("the clip to stand up as the pointer rests", limit: .seconds(30)) { abs(try lead()) < 0.6 }
        harness.escape()
        try await waitUntil("the clip to be where it was", limit: .seconds(30)) { try data() == before }
        harness.mouse(.leftMouseUp, at: CGPoint(x: 110, y: 20))
        try await harness.settle(250)
        #expect(calls.moves.isEmpty)

        try await harness.press(at: middle, dragTo: CGPoint(x: 150, y: 20))
        harness.mouse(.leftMouseUp, at: CGPoint(x: 150, y: 20))
        try await waitUntil("the clip to be moved") { calls.moves.count == 1 }
        #expect(abs((calls.moves.first?.seconds ?? 0) - 1) < 0.05)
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
        let harness = harness(Tool(.trim), Calls(), readout: readout)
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

    /// The selected song's marks: 50 points a second on a 40-point clip,
    /// sung from 1 s to 3 s of its 4, its strip along the foot.
    private func singing(_ calls: Calls, _ edits: @escaping (SungRanges?) -> Void) throws -> EventHarness {
        let url = URL(filePath: "/nonexistent/sung-\(UUID().uuidString).wav")
        SungRangesCache.shared.store(SungRanges([1...3]), for: url)
        let song = MediaClip(
            name: "Song", kind: .audio, url: url, duration: CMTime(value: 4, timescale: 1), frameRate: 0, colorSpace: .rec709, codecName: "WAV"
        )
        let clip = TimelineClip(source: .media(song.id), startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 4, timescale: 1))
        var model = ClipBlockModel.sample(clip, info: .media(song), color: Design.ClipTone.music.color, selected: true)
        model.marksSinging = true
        var handlers = ClipBlockHandlers.inert(onSelect: { calls.selects += 1 }, onMove: { start, _ in
            calls.moves.append(start)
            return true
        })
        handlers.resolveMove = { start, _ in ClipMovePreview(start: CMTimeMaximum(.zero, start), layerID: nil, offsetY: 0) }
        handlers.onCorrectSinging = edits
        return EventHarness(ClipBlockView(model: model, handlers: LiveClipHandlers(handlers)), size: CGSize(width: 400, height: 40))
    }

    /// Dragged on the strip, an end of a bar moves, a gap is marked and a
    /// bar cleared, and the clip stays where it is.
    @Test(arguments: [(150, 175, [1...3.5]), (25, 40, [0.5...0.8, 1...3]), (90, 110, [1...1.8, 2.2...3])] as [(Double, Double, [ClosedRange<Double>])])
    func aDragOnTheMarksCorrectsThem(from: Double, to: Double, wanted: [ClosedRange<Double>]) async throws {
        let calls = Calls()
        var edits: [SungRanges?] = []
        let harness = try singing(calls) { edits.append($0) }
        try await harness.press(at: CGPoint(x: from, y: 35), dragTo: CGPoint(x: to, y: 35))
        #expect(edits.isEmpty)
        harness.mouse(.leftMouseUp, at: CGPoint(x: to, y: 35))
        try await waitUntil("the singing to be corrected") { edits.count == 1 }
        let ranges = edits.first??.ranges ?? []
        #expect(ranges.count == wanted.count, "\(ranges)")
        for (range, want) in zip(ranges, wanted) {
            #expect(abs(range.lowerBound - want.lowerBound) < 0.05 && abs(range.upperBound - want.upperBound) < 0.05, "\(ranges)")
        }
        #expect(calls.moves.isEmpty)
    }

    /// Escape puts the marks back, a click on them is the clip's, and above
    /// them a drag still moves it.
    @Test func theMarksLeaveClicksAndMovesToTheClip() async throws {
        let calls = Calls()
        var edits: [SungRanges?] = []
        let harness = try singing(calls) { edits.append($0) }
        try await harness.press(at: CGPoint(x: 90, y: 35), dragTo: CGPoint(x: 110, y: 35))
        harness.escape()
        harness.mouse(.leftMouseUp, at: CGPoint(x: 110, y: 35))
        try await harness.settle(250)
        #expect(edits.isEmpty)
        try await harness.click(at: CGPoint(x: 100, y: 35))
        try await waitUntil("the click to be heard") { calls.selects == 1 }
        try await harness.press(at: CGPoint(x: 100, y: 12), dragTo: CGPoint(x: 150, y: 12))
        harness.mouse(.leftMouseUp, at: CGPoint(x: 150, y: 12))
        try await waitUntil("the clip to be moved") { calls.moves.count == 1 }
        #expect(edits.isEmpty)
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

    /// Back to the arrow from the trim tool, dragging moves the clip again.
    @Test func theArrowMovesAClipAfterTheTrimTool() async throws {
        let calls = Calls()
        let tool = Tool(.trim)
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
