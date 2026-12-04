import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// A press on the cut between two clips, where both clips' trim handles
/// lie and the later clip's is on top, dragged with real events (see
/// `EventHarness`; run with `UI_EVENTS=1`): its first sideways move says
/// which clip's edge it drags.
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct CutEdgeDragTests {
    /// What each clip's block asked for.
    @MainActor
    final class Calls {
        var leftTrimEnds: [CMTime] = []
        var rightTrimStarts: [CMTime] = []
        var leftRetimes: [(ClipEdge, CMTime)] = []
        var rightRetimes: [(ClipEdge, CMTime)] = []

        var heard: String {
            "left trims \(leftTrimEnds.map(\.seconds)), right trims \(rightTrimStarts.map(\.seconds)), "
                + "left retimes \(leftRetimes.count), right retimes \(rightRetimes.count)"
        }
    }

    /// Two four-second clips at 50 points a second, meeting at x 200: the
    /// left one drawn first, so the right one's handle is on top.
    private struct Row: View {
        let tool: TimelineTool
        let left: LiveClipHandlers
        let right: LiveClipHandlers
        var leftLocked = false

        var body: some View {
            var leftModel = ClipBlockModel.sample(Self.left, tool: tool)
            leftModel.isLocked = leftLocked
            return ZStack(alignment: .topLeading) {
                ClipBlockView(model: leftModel, handlers: left)
                ClipBlockView(model: .sample(Self.right, tool: tool), handlers: right)
            }
            .frame(width: 400, height: 40, alignment: .topLeading)
        }

        static let left = TimelineClip(
            id: UUID(), source: .media(UUID()), startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 4, timescale: 1)
        )
        static let right = TimelineClip(
            id: UUID(), source: .media(UUID()), startOffset: CMTime(value: 4, timescale: 1),
            trimStart: CMTime(value: 4, timescale: 1), trimEnd: CMTime(value: 8, timescale: 1)
        )
    }

    private func harness(_ tool: TimelineTool, _ calls: Calls, leftLocked: Bool = false) -> EventHarness {
        let relay = EdgeDragRelay()
        let clips = [Row.left, Row.right]

        var left = ClipBlockHandlers.inert()
        left.resolveTrimEnd = { end in
            var trimmed = Row.left
            trimmed.trimEnd = end
            return trimmed
        }
        left.onTrimEnd = { calls.leftTrimEnds.append($0); return true }
        left.resolveRetime = { edge, time in
            var retimed = Row.left
            if edge == .trailing { retimed.trimEnd = time }
            return retimed
        }
        left.onRetime = { calls.leftRetimes.append(($0, $1)); return true }
        left.adjoiningClip = { EdgeDragRelay.adjoining(Row.left, at: $0, among: clips, pixelsPerSecond: 50) }
        left.edgeRelay = relay

        var right = ClipBlockHandlers.inert()
        right.resolveTrimStart = { start in
            var trimmed = Row.right
            trimmed.startOffset = start
            trimmed.trimStart = start
            return trimmed
        }
        right.onTrimStart = { calls.rightTrimStarts.append($0); return true }
        right.resolveRetime = { edge, time in
            var retimed = Row.right
            if edge == .leading { retimed.startOffset = time }
            return retimed
        }
        right.onRetime = { calls.rightRetimes.append(($0, $1)); return true }
        right.adjoiningClip = { EdgeDragRelay.adjoining(Row.right, at: $0, among: clips, pixelsPerSecond: 50) }
        right.edgeRelay = relay

        return EventHarness(
            Row(tool: tool, left: LiveClipHandlers(left), right: LiveClipHandlers(right), leftLocked: leftLocked),
            size: CGSize(width: 400, height: 40)
        )
    }

    private let cut = CGPoint(x: 200, y: 20)

    private func drag(_ harness: EventHarness, toX x: CGFloat) async throws {
        try await harness.press(at: cut, dragTo: CGPoint(x: x, y: 20))
        harness.mouse(.leftMouseUp, at: CGPoint(x: x, y: 20))
        try await harness.settle(250)
    }

    @Test func draggingLeftFromTheCutTrimsTheLeftClip() async throws {
        let calls = Calls()
        try await drag(harness(.arrow, calls), toX: 150)
        #expect(calls.leftTrimEnds.count == 1, "\(calls.heard)")
        #expect(abs((calls.leftTrimEnds.first?.seconds ?? 0) - 3) < 0.05, "\(calls.heard)")
        #expect(calls.rightTrimStarts.isEmpty, "\(calls.heard)")
    }

    @Test func draggingRightFromTheCutTrimsTheRightClip() async throws {
        let calls = Calls()
        try await drag(harness(.arrow, calls), toX: 250)
        #expect(calls.rightTrimStarts.count == 1, "\(calls.heard)")
        #expect(abs((calls.rightTrimStarts.first?.seconds ?? 0) - 5) < 0.05, "\(calls.heard)")
        #expect(calls.leftTrimEnds.isEmpty, "\(calls.heard)")
    }

    /// The first point decides, though the drag then goes the other way.
    @Test func aFirstPointLeftGivesTheDragToTheLeftClip() async throws {
        let calls = Calls()
        let harness = harness(.arrow, calls)
        harness.mouse(.leftMouseDown, at: cut)
        try await harness.settle()
        harness.mouse(.leftMouseDragged, at: CGPoint(x: 199, y: 20))
        try await harness.settle(30)
        for x in stride(from: 205, through: 230, by: 5) {
            harness.mouse(.leftMouseDragged, at: CGPoint(x: CGFloat(x), y: 20))
            try await harness.settle(30)
        }
        harness.mouse(.leftMouseUp, at: CGPoint(x: 230, y: 20))
        try await harness.settle(250)
        #expect(calls.leftTrimEnds.count == 1, "\(calls.heard)")
        #expect(calls.rightTrimStarts.isEmpty, "\(calls.heard)")
    }

    @Test func retimingFollowsTheFirstMoveToo() async throws {
        let calls = Calls()
        try await drag(harness(.retime, calls), toX: 150)
        #expect(calls.leftRetimes.count == 1, "\(calls.heard)")
        #expect(calls.leftRetimes.first?.0 == .trailing, "\(calls.heard)")
        #expect(calls.rightRetimes.isEmpty, "\(calls.heard)")

        let rightward = Calls()
        try await drag(harness(.retime, rightward), toX: 250)
        #expect(rightward.rightRetimes.count == 1, "\(rightward.heard)")
        #expect(rightward.rightRetimes.first?.0 == .leading, "\(rightward.heard)")
        #expect(rightward.leftRetimes.isEmpty, "\(rightward.heard)")
    }

    /// A locked clip refuses the drag, which the pressed clip keeps.
    @Test func aLockedNeighbourLeavesTheDragWithThePressedClip() async throws {
        let calls = Calls()
        try await drag(harness(.arrow, calls, leftLocked: true), toX: 150)
        #expect(calls.leftTrimEnds.isEmpty, "\(calls.heard)")
        #expect(calls.rightTrimStarts.count == 1, "\(calls.heard)")
    }

    /// Escape drops a handed drag in the clip it went to.
    @Test func escapeCancelsAHandedDrag() async throws {
        let calls = Calls()
        let harness = harness(.arrow, calls)
        try await harness.press(at: cut, dragTo: CGPoint(x: 150, y: 20))
        #expect(DragEscape.isActive)
        harness.escape()
        try await harness.settle()
        harness.mouse(.leftMouseUp, at: CGPoint(x: 150, y: 20))
        try await harness.settle(250)
        #expect(calls.leftTrimEnds.isEmpty, "\(calls.heard)")
        #expect(calls.rightTrimStarts.isEmpty, "\(calls.heard)")
    }
}
}
