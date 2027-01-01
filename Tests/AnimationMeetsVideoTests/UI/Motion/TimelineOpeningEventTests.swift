import AppKit
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// A nested timeline opening out of its clip, and closing into it, in the
/// whole editor (run with `UI_EVENTS=1`).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct TimelineOpeningEventTests {
    private func isCard(_ layer: CALayer) -> Bool { layer.masksToBounds && layer.sublayers?.count == 1 }

    @Test func aNestedTimelineOpensOutOfItsClipAndClosesIntoIt() async throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let inner = project.addTimeline(name: "Inner", frameSize: CGSize(width: 1920, height: 1080), frameRate: 24, colorSpace: .rec709)
        project.addShapeLayer(.star, to: inner)
        try #require(project.embedTimeline(inner, intoTimeline: main) != nil)
        let editor = try await MovingEditor(project)
        editor.events.keepPicture("timeline-opening-editor")
        // Down the video area, whose one row is some 12 points tall here.
        // Each is given half a second before the next.
        for y in stride(from: 740.0, to: 768, by: 5) where editor.moves.isEmpty {
            try await editor.events.doubleClick(at: CGPoint(x: 330, y: y))
            for _ in 0..<50 where editor.moves.isEmpty { try await editor.events.settle(10) }
        }
        try await editor.seesMove("the timeline opening", isCard)
        editor.events.keepPicture("timeline-opening-inside")
        // The breadcrumb's Main.
        try await editor.events.click(at: CGPoint(x: 137, y: 20))
        try await editor.seesMove("the timeline closing", isCard)
        editor.events.keepPicture("timeline-opening-back")
    }
}
}
