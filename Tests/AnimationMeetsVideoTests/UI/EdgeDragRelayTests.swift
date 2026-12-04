import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Which clip shares a trim handle with another, and the relay passing an
/// edge drag between their blocks.
@MainActor
struct EdgeDragRelayTests {
    private static func clip(from start: Double, to end: Double) -> TimelineClip {
        TimelineClip(
            id: UUID(), source: .media(UUID()), startOffset: CMTime(seconds: start, preferredTimescale: 600),
            trimStart: .zero, trimEnd: CMTime(seconds: end - start, preferredTimescale: 600)
        )
    }

    @Test func clipsMeetingAtACutAdjoinEachOther() {
        let left = Self.clip(from: 0, to: 4), right = Self.clip(from: 4, to: 8)
        let clips = [left, right]
        #expect(EdgeDragRelay.adjoining(right, at: .leading, among: clips, pixelsPerSecond: 50) == left.id)
        #expect(EdgeDragRelay.adjoining(left, at: .trailing, among: clips, pixelsPerSecond: 50) == right.id)
        #expect(EdgeDragRelay.adjoining(left, at: .leading, among: clips, pixelsPerSecond: 50) == nil)
        #expect(EdgeDragRelay.adjoining(right, at: .trailing, among: clips, pixelsPerSecond: 50) == nil)
    }

    /// A gap adjoins while it is narrower on screen than a handle, so the
    /// two handles still lie over each other; zoomed in, it doesn't.
    @Test func aGapAdjoinsOnlyWhileTheHandlesOverlap() {
        let left = Self.clip(from: 0, to: 4), right = Self.clip(from: 4.1, to: 8)
        let clips = [left, right]
        // 0.1 s is 5 points at 50 a second, under the 8-point handle.
        #expect(EdgeDragRelay.adjoining(right, at: .leading, among: clips, pixelsPerSecond: 50) == left.id)
        // 10 points at 100 a second.
        #expect(EdgeDragRelay.adjoining(right, at: .leading, among: clips, pixelsPerSecond: 100) == nil)
    }

    @Test func aClipOverlappingIsNotAdjoining() {
        let left = Self.clip(from: 0, to: 5), right = Self.clip(from: 4, to: 8)
        #expect(EdgeDragRelay.adjoining(right, at: .leading, among: [left, right], pixelsPerSecond: 50) == nil)
    }

    /// The pressed clip is kept drawn from the moment its drag is taken
    /// until the drag ends; a refused hand-off keeps nothing.
    @Test func theRelayKeepsThePressedClipWhileItsDragIsHandedOn() {
        let relay = EdgeDragRelay()
        let pressed = UUID(), taker = UUID(), refuser = UUID()
        var heard: [ClipEdge] = []
        relay.register(taker) { edge, _ in
            heard.append(edge)
            return true
        }
        relay.register(refuser) { _, _ in false }

        #expect(!relay.send(.changed(translation: -5, location: .zero), edge: .trailing, from: pressed, to: refuser))
        #expect(relay.pressedClipID == nil)
        #expect(!relay.send(.changed(translation: -5, location: .zero), edge: .trailing, from: pressed, to: UUID()))

        #expect(relay.send(.changed(translation: -5, location: .zero), edge: .trailing, from: pressed, to: taker))
        #expect(relay.pressedClipID == pressed)
        relay.send(.ended, edge: .trailing, from: pressed, to: taker)
        #expect(relay.pressedClipID == nil)
        #expect(heard == [.trailing, .trailing])

        relay.unregister(taker)
        #expect(!relay.send(.changed(translation: -5, location: .zero), edge: .trailing, from: pressed, to: taker))
    }
}
