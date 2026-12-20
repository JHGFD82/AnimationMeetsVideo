import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// Blocks of linked audio too narrow for a label, which are drawn
/// together, pressed with real events (see `EventHarness`; run with
/// `UI_EVENTS=1`) as blocks of their own would be.
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct LinkedAudioLaneEventTests {
    @MainActor
    final class Calls {
        var selected: [UUID] = []
    }

    /// A clip of a second every two, so there are gaps as wide as they are.
    private func harness(_ calls: Calls, pixelsPerSecond: CGFloat) -> (harness: EventHarness, clips: [TimelineClip]) {
        let media = MediaClip(
            name: "Take", kind: .video, url: URL(filePath: "/nonexistent/take.mov"), duration: CMTime(value: 100, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "Test", hasAudio: true
        )
        let clips = (0..<40).map { index in
            TimelineClip(
                id: UUID(), source: .media(media.id), startOffset: CMTime(value: Int64(index) * 2, timescale: 1),
                trimStart: .zero, trimEnd: CMTime(value: 1, timescale: 1)
            )
        }
        var project = EditingProject.empty
        project.addMedia(media)
        let lane = LinkedAudioLane(
            layer: TimelineLayer(kind: .video, clips: clips), project: project, pixelsPerSecond: pixelsPerSecond, width: 600, height: 40,
            showsChannels: false, visibleX: 0...600, onSelectClip: { calls.selected.append($0.id) }, onDetachAudio: { _ in }
        )
        return (EventHarness(lane, size: CGSize(width: 600, height: 40)), clips)
    }

    /// Drawn together at 10 points wide, and each with its block at 60.
    @Test(arguments: [10, 60] as [CGFloat])
    func clickingABlockSelectsItsClip(pixelsPerSecond: CGFloat) async throws {
        let calls = Calls()
        let (harness, clips) = harness(calls, pixelsPerSecond: pixelsPerSecond)
        try await harness.settle()
        try await harness.click(at: CGPoint(x: 6.5 * pixelsPerSecond, y: 20))
        #expect(calls.selected == [clips[3].id], "\(harness.delivered)")
    }

    @Test func clickingBetweenNarrowBlocksSelectsNothing() async throws {
        let calls = Calls()
        let (harness, _) = harness(calls, pixelsPerSecond: 10)
        try await harness.settle()
        try await harness.click(at: CGPoint(x: 75, y: 20))
        #expect(calls.selected.isEmpty, "\(harness.delivered)")
    }
}
}
