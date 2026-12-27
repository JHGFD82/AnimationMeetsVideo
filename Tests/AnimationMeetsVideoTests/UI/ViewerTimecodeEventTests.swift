import AppKit
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
    /// The timecode under the viewer clicked and typed over. Run with
    /// `UI_EVENTS=1`.
    @Suite(.serialized, .eventsOneAtATime, .enabled(if: EventHarness.isEnabled))
    @MainActor struct ViewerTimecodeEventTests {
        /// Type "3m 2s" and Return: the playhead goes there and the field
        /// closes. Past the end it stays open, to be put right.
        @Test func aTimeTypedIsGoneTo() async throws {
            var went: [Int] = []
            let harness = EventHarness(
                ViewerTimecode(playback: PlaybackModel(), frameRate: 24) { frame in
                    guard frame < 10_000 else { return false }
                    went.append(frame)
                    return true
                },
                size: CGSize(width: 300, height: 80)
            )
            try await harness.settle()
            func field() -> NSTextView? { harness.window.firstResponder as? NSTextView }
            func enter(_ text: String) async throws {
                // It is at the top left of the window.
                try await harness.click(at: CGPoint(x: 40, y: 8))
                try await waitUntil("the field to take the keys; \(harness.delivered)") { field() != nil }
                field()?.selectAll(nil)
                field()?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
                harness.key(code: 36, characters: "\r")
            }
            try await enter("3m 2s")
            try await waitUntil("the field to close") { field() == nil }
            #expect(went == [4_368])
            try await enter("9h")
            try await harness.settle()
            #expect(went == [4_368])
            #expect(field()?.string == "9h")
        }
    }
}
