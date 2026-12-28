import AppKit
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
        #expect(areApart(overClips.map(\.cursor)))
        let edges = TimelineTool.allCases.filter(\.dragsEdges).map { TimelinePointer.sideways($0) }
        #expect(areApart(edges.map(\.cursor)))
        let offClips = TimelineTool.allCases.map { TimelinePointer.tool($0) }
        #expect(areApart(offClips.map(\.cursor)))
        #expect(areApart(TimelinePointer.TrimAction.allCases.map { TimelinePointer.trim($0).cursor }))
        // Carried, a clip is in hand whatever tool took it; a slip carries
        // nothing.
        #expect(TimelinePointer.clip(.retime, isCarried: true) == .closedHand)
        #expect(TimelinePointer.clip(.trim, isCarried: true) == .trimMiddle)
    }

    /// Over a clip's middle the Trim tool slips, and slides with Option:
    /// the key alone changes the pointer, and only there.
    @Test func optionTurnsTheSlipPointerIntoTheSlides() {
        defer { NSCursor.arrow.set() }
        let pointers = TimelinePointers()
        pointers.moved(over: "clip", .trimMiddle, .clip, at: 1)
        pointers.modifiersChanged(to: .option)
        #expect(pointers.shown == .trim(.slide))
        pointers.modifiersChanged(to: [])
        #expect(pointers.shown == .trim(.slip))
        pointers.moved(over: "cut", .trim(.roll), .edge, at: 1)
        pointers.modifiersChanged(to: .option)
        #expect(pointers.shown == .trim(.roll))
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

    /// Something else's crosshair, set while the pointer is on an edge,
    /// goes at the next move there, and the arrow is back once it leaves.
    /// The moves are given here: SwiftUI hears only the real pointer hover.
    @Test func theNextMovePutsAStrayCrosshairRight() {
        defer { NSCursor.arrow.set() }
        let pointers = TimelinePointers(), arrows = TimelinePointer.sideways(.arrow).cursor
        pointers.moved(over: "edge", .sideways(.arrow), .edge, at: 1)
        #expect(NSCursor.current === arrows)
        NSCursor.crosshair.set()
        #expect(NSCursor.current !== arrows)
        pointers.moved(over: "edge", .sideways(.arrow), .edge, at: 1.1)
        #expect(NSCursor.current === arrows)
        pointers.left("edge")
        #expect(NSCursor.current !== arrows)
    }

    /// Whether no two are the same object.
    private func areApart(_ cursors: [NSCursor]) -> Bool {
        cursors.indices.allSatisfy { index in cursors[..<index].allSatisfy { $0 !== cursors[index] } }
    }
}
