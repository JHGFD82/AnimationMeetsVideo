import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// The pointer over the timeline (`TimelinePointer`, `TimelinePointers`).
@MainActor
@Suite(.serialized) struct TimelinePointerTests {
    /// Every tool has a pointer of its own over a clip, over its edges and
    /// off the clips.
    @Test func eachToolIsKnownByItsPointer() {
        let overClips = TimelineTool.allCases.map { TimelinePointer.clip($0, isCarried: false) }
        #expect(Set(overClips).count == TimelineTool.allCases.count)
        #expect(Set(overClips.map { ObjectIdentifier($0.cursor) }).count == TimelineTool.allCases.count)
        let edges = TimelineTool.allCases.filter(\.dragsEdges).map { TimelinePointer.sideways($0) }
        #expect(Set(edges.map { ObjectIdentifier($0.cursor) }).count == edges.count)
        let offClips = TimelineTool.allCases.map { TimelinePointer.tool($0) }
        #expect(Set(offClips.map { ObjectIdentifier($0.cursor) }).count == TimelineTool.allCases.count)
        // Carried, a clip is in hand whatever tool took it; a slip carries
        // nothing.
        #expect(TimelinePointer.clip(.retime, isCarried: true) == .closedHand)
        #expect(TimelinePointer.clip(.slip, isCarried: true) == .sideways(.slip))
    }

    /// The edge is over the clip, which is over the track; each has the
    /// pointer back as what is over it is left.
    @Test func theTopmostPartHasThePointer() {
        let pointers = TimelinePointers()
        pointers.moved(over: "edge", .sideways(.arrow), .edge, at: 1)
        pointers.moved(over: "track", .tool(.arrow), .track, at: 1)
        pointers.moved(over: "clip", .hand, .clip, at: 1)
        #expect(pointers.shown == .sideways(.arrow))
        pointers.left("edge")
        #expect(pointers.shown == .hand)
        // Another tool is picked with the pointer where it is.
        pointers.changed("clip", to: .tool(.blade))
        #expect(pointers.shown == .tool(.blade))
        pointers.changed("edge", to: .sideways(.loop))
        #expect(pointers.shown == .tool(.blade))
        pointers.left("clip")
        pointers.left("track")
        #expect(pointers.shown == nil)
    }

    /// A part whose hover never ended, as when a designer opens over it,
    /// lets go once the pointer moves elsewhere.
    @Test func aLostHoverLetsGo() {
        let pointers = TimelinePointers()
        pointers.moved(over: "edge", .sideways(.arrow), .edge, at: 1)
        pointers.moved(over: "clip", .hand, .clip, at: 5)
        #expect(pointers.shown == .hand)
    }
}

extension EventSuites {
/// The pointer as it moves over a clip, with real events (run with
/// `UI_EVENTS=1`).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct TimelinePointerEventTests {
    @Observable final class Picked { var tool = TimelineTool.arrow }

    private struct Block: View {
        let picked: Picked

        var body: some View {
            ClipBlockView(model: .sample(clip, tool: picked.tool), handlers: LiveClipHandlers(.inert()))
        }

        private let clip = TimelineClip(source: .media(UUID()), startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 4, timescale: 1))
    }

    /// The clip is 200 points wide from the window's left edge: its middle
    /// has the tool's pointer and its end the edge's, set again at a move
    /// after something else had set a crosshair.
    @Test func aClipsEdgeShowsTheResizeArrows() async throws {
        let picked = Picked()
        let harness = EventHarness(Block(picked: picked), size: CGSize(width: 400, height: 40))
        try await harness.settle()
        // Given to the hosting view, as its tracking area would: a move sent
        // through the app reaches no view without the real pointer there.
        func move(toX x: CGFloat) async throws {
            let content = try #require(harness.window.contentView)
            let location = content.convert(CGPoint(x: x, y: content.isFlipped ? 20 : content.bounds.height - 20), to: nil)
            let event = try #require(NSEvent.mouseEvent(
                with: .mouseMoved, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: harness.window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
            ))
            content.mouseMoved(with: event)
            try await harness.settle()
        }
        try await move(toX: 100)
        #expect(TimelinePointers.shared.shown == .hand)
        try await move(toX: 199)
        #expect(TimelinePointers.shared.shown == .sideways(.arrow))
        NSCursor.crosshair.set()
        try await move(toX: 198)
        #expect(NSCursor.current == .resizeLeftRight)

        picked.tool = .retime
        try await waitUntil("the edge to show the retime tool") { TimelinePointers.shared.shown == .sideways(.retime) }
        try await move(toX: 100)
        #expect(TimelinePointers.shared.shown == .tool(.retime))
    }
}
}
