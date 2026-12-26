import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// The Arrow's trims of a clip that plays backwards, with real events (see
/// `EventHarness`; run with `UI_EVENTS=1`): what is committed is what the
/// drag showed.
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct BackwardsTrimEventTests {
    /// A four-second clip at -100%, from one second, trimmed as the block
    /// asks.
    @MainActor @Observable
    final class Editing {
        var project = EditingProject.empty
        let layerID = UUID()
        let clipID = UUID()
        var trims = 0

        init() {
            let media = MediaClip(
                name: "Shot", kind: .video, url: nil, duration: CMTime(value: 20, timescale: 1), frameRate: 24,
                colorSpace: .rec709, codecName: "ProRes 422"
            )
            project.addMedia(media)
            project.timelines[0].frameRate = 24
            var clip = TimelineClip(
                id: clipID, source: .media(media.id), startOffset: CMTime(value: 1, timescale: 1),
                trimStart: CMTime(value: 5, timescale: 1), trimEnd: CMTime(value: 9, timescale: 1)
            )
            clip.time.speed = AnimatedValue(-100)
            project.timelines[0].layers.append(TimelineLayer(id: layerID, customName: nil, kind: .video, clips: [clip]))
        }

        var clip: TimelineClip { project.timelines[0].layer(id: layerID)!.clips[0] }

        var handlers: ClipBlockHandlers {
            var handlers = ClipBlockHandlers.inert()
            let timelineID = project.rootTimelineID
            handlers.resolveTrimStart = { [unowned self] in project.resolvedTrimStart(of: clipID, in: timelineID, layer: layerID, to: $0) }
            handlers.resolveTrimEnd = { [unowned self] in project.resolvedTrimEnd(of: clipID, in: timelineID, layer: layerID, to: $0) }
            handlers.onTrimStart = { [unowned self] in
                trims += 1
                project.trimClipStart(clipID, in: timelineID, layer: layerID, to: $0)
                return true
            }
            handlers.onTrimEnd = { [unowned self] in
                trims += 1
                project.trimClipEnd(clipID, in: timelineID, layer: layerID, to: $0)
                return true
            }
            return handlers
        }
    }

    private struct Block: View {
        let editing: Editing
        let box: LiveClipHandlers

        var body: some View { ClipBlockView(model: .sample(editing.clip), handlers: box) }
    }

    /// At 50 points a second, the clip is from 50 to 250.
    private func drag(_ editing: Editing, from: CGFloat, to: CGFloat) async throws {
        let harness = EventHarness(Block(editing: editing, box: LiveClipHandlers(editing.handlers)), size: CGSize(width: 400, height: 40))
        try await harness.press(at: CGPoint(x: from, y: 20), dragTo: CGPoint(x: to, y: 20))
        harness.mouse(.leftMouseUp, at: CGPoint(x: to, y: 20))
        try await waitUntil("the trim to be made") { editing.trims == 1 }
    }

    /// Its start is the end of its trim.
    @Test func trimmingTheStart() async throws {
        let editing = Editing()
        try await drag(editing, from: 51, to: 101)
        #expect(abs(editing.clip.startOffset.seconds - 2) < 0.05)
        #expect(editing.clip.endOffset == CMTime(value: 5, timescale: 1))
        #expect(editing.clip.trimStart == CMTime(value: 5, timescale: 1))
    }

    @Test func trimmingTheEnd() async throws {
        let editing = Editing()
        try await drag(editing, from: 249, to: 199)
        #expect(editing.clip.startOffset == CMTime(value: 1, timescale: 1))
        #expect(abs(editing.clip.endOffset.seconds - 4) < 0.05)
        #expect(editing.clip.trimEnd == CMTime(value: 9, timescale: 1))
    }
}
}
