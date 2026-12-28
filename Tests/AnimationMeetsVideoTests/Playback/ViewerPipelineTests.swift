import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The viewer's build and swap logic (`ViewerPipeline`), driven with a fake
/// player, renderer and builder: no view, player item or composition is made.
@MainActor @Suite struct ViewerPipelineTests {
    /// Holds what waits on it until opened, or until `release` lets one
    /// waiter through.
    @MainActor final class Gate {
        private var waiting: [CheckedContinuation<Void, Never>] = []
        var isOpen = false
        var waiters: Int { waiting.count }

        func wait() async {
            guard !isOpen else { return }
            await withCheckedContinuation { waiting.append($0) }
        }

        func releaseOne() {
            guard !waiting.isEmpty else { return }
            waiting.removeFirst().resume()
        }

        func open() {
            isOpen = true
            let all = waiting
            waiting = []
            all.forEach { $0.resume() }
        }
    }

    final class FakePlayer: ViewerPlayer {
        var isPlaying = false
        var resumeTime: CMTime = .zero
        var shownValues = 0
        var storedValues = 0
        var unrendered = 0
        var cleared = 0
        /// The keys swapped in, in order, once each swap's frame showed.
        var swapped: [StructureKey] = []
        var swapsStarted = 0
        /// Each swap waits here: the new item's frame being ready.
        let readiness = Gate()

        init() { readiness.open() }

        func showValues(_ clips: [UUID: TimelineClip]) { shownValues += 1 }
        func storeValues(_ clips: [UUID: TimelineClip]) { storedValues += 1 }
        func playWithoutRenders() -> Bool {
            unrendered += 1
            return true
        }
        func swap(to composed: ComposedTimeline, key: StructureKey, frameRate: Double, at time: CMTime) async -> Bool {
            swapsStarted += 1
            await readiness.wait()
            swapped.append(key)
            return true
        }
        func clearItem() { cleared += 1 }

        /// The picture on screen, as `shownFrame` reports it.
        var screen: ViewerFrame?
        /// The times of the kept pictures put on screen, with how many swaps
        /// had started by then.
        var keptShown: [(time: CMTime, swapsStarted: Int)] = []
        func shownFrame() -> ViewerFrame? { screen }
        func show(_ frame: ViewerFrame) {
            keptShown.append((frame.time, swapsStarted))
            screen = frame
        }
    }

    /// A picture of the item at `seconds`.
    static func frame(at seconds: Double) -> ViewerFrame {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 4, 4, kCVPixelFormatType_32BGRA, nil, &buffer)
        return ViewerFrame(buffer: buffer!, time: CMTime(seconds: seconds, preferredTimescale: 600))
    }

    final class FakeRenderer: ViewerRenderer {
        var cache: RenderCache? { nil }
        var updates = 0
        var interacting: [Bool] = []
        var isInteracting: Bool { interacting.last ?? false }
        func update(project: EditingProject, timelineID: UUID, segments: [RenderSegment]?) { updates += 1 }
        func noteRequested(project: EditingProject, timelineID: UUID) {}
        func noteShown(copies: ViewerCopyIndex?) {}
        func setInteracting(_ interacting: Bool) { self.interacting.append(interacting) }
        func setPlaying(_ playing: Bool) {}
        func noteActivity() {}
    }

    /// A builder whose builds wait at `gate`, recording what each was of.
    @MainActor final class FakeBuilder {
        let gate = Gate()
        var built: [ViewerSource] = []
        var started: [ViewerSource] = []

        var build: ViewerPipeline.Builder {
            { [self] source, _ in
                started.append(source)
                await gate.wait()
                try Task.checkCancellation()
                built.append(source)
                return ComposedTimeline(composition: AVMutableComposition(), videoComposition: nil)
            }
        }
    }

    @MainActor struct Harness {
        let player = FakePlayer()
        let renderer = FakeRenderer()
        let builder = FakeBuilder()
        let pipeline: ViewerPipeline
        var project: EditingProject
        let timelineID: UUID
        let clipID: UUID

        init(coalescing: Duration = .zero, planDelay: Duration = .milliseconds(20), clock: any Clock<Duration> = ContinuousClock()) {
            var project = EditingProject.empty
            let media = MediaClip(
                name: "m", kind: .video, url: URL(fileURLWithPath: "/tmp/none.mov"), duration: CMTime(value: 4, timescale: 1),
                frameRate: 24, colorSpace: .rec709, codecName: "H.264"
            )
            clipID = project.importClip(media, intoTimeline: project.rootTimelineID)!.clipID
            timelineID = project.rootTimelineID
            self.project = project
            pipeline = ViewerPipeline(
                player: player, renderer: renderer, coalescing: coalescing, planDelay: planDelay, clock: clock,
                build: builder.build
            )
        }

        func source(_ project: EditingProject? = nil) -> ViewerSource {
            let project = project ?? self.project
            return ViewerSource(project: project, renderProject: project, timelineID: timelineID)
        }

        /// Moves the clip, a change of structure.
        mutating func move(to seconds: Double) {
            project.editClip(clipID, in: timelineID) { $0.startOffset = CMTime(seconds: seconds, preferredTimescale: 600) }
        }

        /// Changes the clip's anchor point, a change of values alone.
        mutating func nudge(_ x: Double) {
            project.editClip(clipID, in: timelineID) { $0.anchorPoint = AnimatedValue(Vector2(x: x, y: 0)) }
        }

        var key: StructureKey { StructureKey(project: project) }
    }

    /// Waits until `condition` holds, however long the machine takes.
    private func eventually(_ what: String = "the condition", sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool) async throws {
        try await waitUntil(what, every: .milliseconds(1), sourceLocation: sourceLocation, condition)
    }

    /// Lets the pipeline handle every event sent, then do whatever it
    /// would do next.
    private func settle(_ h: Harness) async throws {
        try await eventually("events handled") { h.pipeline.eventsHandled == h.pipeline.eventsSent }
        try await Task.sleep(for: .milliseconds(40))
    }

    @Test func aBurstOfStructuralEditsBuildsTheFirstAndTheLast() async throws {
        var h = Harness()
        h.pipeline.send(.appeared(h.source(), at: .zero))
        try await eventually { h.builder.gate.waiters == 1 }
        h.builder.gate.open()
        try await eventually { h.player.swapped.count == 1 }
        let before = h.pipeline.buildsStarted

        h.builder.gate.isOpen = false
        for step in 1...10 {
            h.move(to: Double(step) / 10)
            h.pipeline.show(h.source())
        }
        // The first edit's build has started; the rest arrive while it runs.
        try await eventually { h.builder.gate.waiters == 1 && h.pipeline.eventsHandled == h.pipeline.eventsSent }
        h.builder.gate.open()
        try await eventually { h.player.swapped.count == 2 }
        try await settle(h)
        #expect(h.pipeline.buildsStarted - before <= 2)
        #expect(h.player.swapped.last == h.key)
        #expect(h.player.swapped.count == 2)
        #expect(h.pipeline.phase == .ready)
    }

    @Test func aBurstWithinTheCoalescingPauseBuildsOnce() async throws {
        var h = Harness(coalescing: .milliseconds(60))
        h.builder.gate.open()
        h.pipeline.send(.appeared(h.source(), at: .zero))
        try await eventually { h.player.swapped.count == 1 }
        for step in 1...10 {
            h.move(to: Double(step) / 10)
            h.pipeline.show(h.source())
        }
        try await eventually { h.player.swapped.count == 2 }
        try await settle(h)
        #expect(h.pipeline.buildsStarted == 2)
        #expect(h.player.swapped.last == h.key)
    }

    @Test func aStaleResultIsDropped() async throws {
        var h = Harness()
        h.pipeline.send(.appeared(h.source(), at: .zero))
        try await eventually { h.builder.gate.waiters == 1 }
        let first = h.key
        h.move(to: 1)
        h.pipeline.show(h.source())
        try await settle(h)
        // The first build goes on: it isn't cancelled by the edit.
        #expect(h.builder.gate.waiters == 1)
        h.builder.gate.releaseOne()
        try await eventually { h.builder.started.count == 2 }
        #expect(h.player.swapsStarted == 0)
        h.builder.gate.open()
        try await eventually { h.player.swapped.count == 1 }
        try await settle(h)
        #expect(h.player.swapped == [h.key])
        #expect(!h.player.swapped.contains(first))
    }

    @Test func valueEditsDrawWithoutSwapping() async throws {
        // The plan delay is waited on a clock that moves only when told, so
        // the edits are a burst however slowly the machine runs them.
        let clock = ManualClock()
        var h = Harness(planDelay: .milliseconds(500), clock: clock)
        h.builder.gate.open()
        h.pipeline.send(.appeared(h.source(), at: .zero))
        try await eventually { h.player.swapped.count == 1 }
        let builds = h.pipeline.buildsStarted
        for step in 1...20 {
            h.nudge(Double(step))
            h.pipeline.show(h.source())
        }
        try await eventually { h.player.shownValues == 20 }
        try await settle(h)
        // The edits are drawn as they come, and none builds.
        #expect(h.pipeline.buildsStarted == builds)
        clock.advance(by: .milliseconds(499))
        try await settle(h)
        #expect(h.pipeline.buildsStarted == builds)
        // The renderer's plan is made again once they pause; nothing swaps.
        clock.advance(by: .milliseconds(1))
        try await eventually { h.pipeline.buildsStarted == builds + 1 && h.renderer.updates == 2 }
        try await settle(h)
        #expect(h.pipeline.buildsStarted == builds + 1)
        #expect(h.player.swapsStarted == 1)
        #expect(h.renderer.updates == 2)
    }

    @Test func aRenderFinishingDuringABuildIsBuiltNext() async throws {
        let h = Harness()
        h.pipeline.send(.appeared(h.source(), at: .zero))
        try await eventually { h.builder.gate.waiters == 1 }
        h.pipeline.send(.renderFinished)
        try await settle(h)
        h.builder.gate.open()
        // The first is current and shown; the render's build follows.
        try await eventually { h.player.swapped.count == 2 }
        try await settle(h)
        #expect(h.pipeline.buildsStarted == 2)
        #expect(h.player.swapped.count == 2)
    }

    @Test func aRenderFinishingWhilePlayingWaitsForAPause() async throws {
        let h = Harness()
        h.builder.gate.open()
        h.pipeline.send(.appeared(h.source(), at: .zero))
        try await eventually { h.player.swapped.count == 1 }
        h.player.isPlaying = true
        h.pipeline.send(.playbackStateChanged(isPlaying: true))
        h.pipeline.send(.renderFinished)
        try await settle(h)
        #expect(h.pipeline.buildsStarted == 1)
        h.player.isPlaying = false
        h.pipeline.send(.playbackStateChanged(isPlaying: false))
        try await eventually { h.player.swapped.count == 2 }
    }

    @Test func nothingSwapsDuringAGestureAndTheRendererWaitsForWhatFollows() async throws {
        var h = Harness()
        h.builder.gate.open()
        h.pipeline.send(.appeared(h.source(), at: .zero))
        try await eventually { h.player.swapped.count == 1 }

        h.pipeline.send(.gestureBegan)
        try await eventually { h.renderer.isInteracting }
        // A stretch from a render gives way to its clips at the start.
        #expect(h.player.unrendered == 1)
        h.builder.gate.isOpen = false
        h.move(to: 2)
        h.pipeline.show(h.source())
        try await eventually { h.builder.gate.waiters == 1 }
        // The gesture ends with the build still under way.
        h.pipeline.send(.gestureEnded)
        try await settle(h)
        #expect(h.renderer.isInteracting)
        h.player.readiness.isOpen = false
        h.builder.gate.open()
        try await eventually { h.player.swapsStarted == 2 }
        // Still waiting for the new item's frame: the renderer waits too.
        #expect(h.renderer.isInteracting)
        h.player.readiness.open()
        try await eventually { h.player.swapped.count == 2 }
        try await eventually { !h.renderer.isInteracting }
        #expect(h.player.swapped.last == h.key)
    }

    @Test func aBuildFinishedDuringAGestureSwapsWhenItEnds() async throws {
        var h = Harness()
        h.builder.gate.open()
        h.pipeline.send(.appeared(h.source(), at: .zero))
        try await eventually { h.player.swapped.count == 1 }
        h.pipeline.send(.gestureBegan)
        h.move(to: 2)
        h.pipeline.show(h.source())
        try await eventually { h.builder.built.count == 2 }
        try await settle(h)
        #expect(h.player.swapsStarted == 1)
        h.pipeline.send(.gestureEnded)
        try await eventually { h.player.swapped.count == 2 }
    }

    @Test func aTimelineChangedDuringABuildBuildsOnlyTheNewOne() async throws {
        var h = Harness()
        h.pipeline.send(.appeared(h.source(), at: .zero))
        try await eventually { h.builder.gate.waiters == 1 }

        let other = h.project.addTimeline(name: "B", frameSize: CGSize(width: 1920, height: 1080), frameRate: 24, colorSpace: .rec709)
        _ = h.project.importClip(
            MediaClip(
                name: "n", kind: .video, url: URL(fileURLWithPath: "/tmp/other.mov"), duration: CMTime(value: 2, timescale: 1),
                frameRate: 24, colorSpace: .rec709, codecName: "H.264"
            ),
            intoTimeline: other
        )
        let otherSource = ViewerSource(project: h.project, renderProject: h.project, timelineID: other)
        h.pipeline.send(.timelineChanged(otherSource, at: .zero))
        try await eventually { h.builder.started.count == 2 }
        h.builder.gate.open()
        try await eventually { h.player.swapped.count == 1 }
        try await settle(h)
        // The first timeline's build was stopped and never shown.
        #expect(h.builder.built.map(\.timelineID) == [other])
        #expect(h.player.swapped == [StructureKey(project: h.project)])
    }

    @Test func aSwapWaitsForTheNewItemsFrame() async throws {
        var h = Harness()
        h.builder.gate.open()
        h.player.readiness.isOpen = false
        h.pipeline.send(.appeared(h.source(), at: .zero))
        try await eventually { h.player.swapsStarted == 1 }
        try await settle(h)
        #expect(h.player.swapped.isEmpty)
        #expect(h.pipeline.phase != .ready)
        // An edit meanwhile is built, and swapped once this one is done.
        h.move(to: 1)
        h.pipeline.show(h.source())
        try await eventually { h.builder.built.count == 2 }
        try await settle(h)
        #expect(h.player.swapsStarted == 1)
        h.player.readiness.open()
        try await eventually { h.player.swapped.count == 2 }
        #expect(h.player.swapped.last == h.key)
        #expect(h.pipeline.phase == .ready)
    }

    @Test func anEmptiedTimelineLetsTheItemGoWithoutBuilding() async throws {
        var h = Harness()
        h.builder.gate.open()
        h.pipeline.send(.appeared(h.source(), at: .zero))
        try await eventually { h.player.swapped.count == 1 }
        h.project.deleteClip(h.clipID, in: h.timelineID, layer: h.project.timeline(id: h.timelineID)!.layers[0].id)
        h.pipeline.show(h.source())
        try await eventually { h.player.cleared == 1 }
        try await settle(h)
        #expect(h.pipeline.buildsStarted == 1)
        #expect(h.pipeline.phase == .idle)
    }

    /// A rename or a volume changes nothing the picture shows: nothing is
    /// drawn, planned or built.
    @Test func anEditThePictureDoesntShowIsIgnored() async throws {
        var h = Harness()
        h.builder.gate.open()
        h.pipeline.send(.appeared(h.source(), at: .zero))
        try await eventually { h.player.swapped.count == 1 }
        let layer = h.project.timeline(id: h.timelineID)!.layers[0].id
        h.project.renameLayer(layer, in: h.timelineID, to: "Renamed")
        h.pipeline.show(h.source())
        try await settle(h)
        #expect(h.player.shownValues == 0)
        #expect(h.pipeline.buildsStarted == 1)
    }

    @Test func aHeldStepOfStructureIsLetGo() async throws {
        var h = Harness()
        h.builder.gate.open()
        h.pipeline.send(.appeared(h.source(), at: .zero))
        try await eventually { h.player.swapped.count == 1 }
        var held = h.project
        held.editClip(h.clipID, in: h.timelineID) { $0.anchorPoint = AnimatedValue(Vector2(x: 3, y: 0)) }
        #expect(h.pipeline.showHeld(h.source(held), composition: CompositionKey(project: held)))
        h.move(to: 3)
        #expect(!h.pipeline.showHeld(h.source()))
        #expect(!h.pipeline.showHeld(h.source(), composition: CompositionKey(project: h.project)))
        try await eventually { h.player.shownValues == 1 }
        try await settle(h)
        // A held step is drawn, never planned or built.
        #expect(h.pipeline.buildsStarted == 1)
    }

    // MARK: Going back to a timeline

    /// Embeds a new timeline B, of one clip, in the harness's timeline A,
    /// and returns B's ID and the source showing it.
    private func embedTimeline(in h: inout Harness) -> (id: UUID, source: ViewerSource) {
        let nested = h.project.addTimeline(name: "B", frameSize: CGSize(width: 1920, height: 1080), frameRate: 24, colorSpace: .rec709)
        _ = h.project.importClip(
            MediaClip(
                name: "n", kind: .video, url: URL(fileURLWithPath: "/tmp/nested.mov"), duration: CMTime(value: 2, timescale: 1),
                frameRate: 24, colorSpace: .rec709, codecName: "H.264"
            ),
            intoTimeline: nested
        )
        h.project.embedTimeline(nested, intoTimeline: h.timelineID)
        return (nested, ViewerSource(project: h.project, renderProject: h.project, timelineID: nested))
    }

    /// Going back out of a nested timeline, nothing edited, shows the
    /// picture the timeline was left with before anything else, and swaps
    /// in the build it had without building it again.
    @Test func goingBackShowsTheKeptPictureAndBuildAtOnce() async throws {
        var h = Harness()
        let nested = embedTimeline(in: &h)
        h.builder.gate.open()
        let parkedAt = CMTime(seconds: 1.5, preferredTimescale: 600)
        h.pipeline.send(.appeared(h.source(), at: parkedAt))
        try await eventually { h.player.swapped.count == 1 }
        try await settle(h)
        h.player.screen = Self.frame(at: 1.5)

        h.pipeline.send(.timelineChanged(nested.source, at: .zero))
        try await eventually { h.player.swapped.count == 2 }
        h.player.screen = Self.frame(at: 0)
        h.player.readiness.isOpen = false
        h.pipeline.send(.timelineChanged(h.source(), at: parkedAt))
        try await eventually { h.player.swapsStarted == 3 }
        try await settle(h)

        let builds = h.builder.started.count
        #expect(builds == 2)
        #expect(h.pipeline.parkedBuildsUsed == 1)
        let kept = h.player.keptShown.map(\.time.seconds)
        #expect(kept == [1.5])
        // On screen before the swap started, whose frame isn't ready yet.
        let swapsByThen = h.player.keptShown.first?.swapsStarted
        #expect(swapsByThen == 2)
        h.player.readiness.open()
        try await eventually { h.player.swapped.count == 3 }
    }

    /// What the Pattern Designer opens on black by: the picture on screen is
    /// the timeline before's until the new one's is swapped in.
    @Test func thePictureIsTheTimelineBeforesUntilTheNewOnesIsIn() async throws {
        var h = Harness()
        let nested = embedTimeline(in: &h)
        h.builder.gate.open()
        h.pipeline.send(.appeared(h.source(), at: .zero))
        try await eventually { h.pipeline.pictureTimelineID == h.project.rootTimelineID }
        h.player.readiness.isOpen = false
        h.pipeline.send(.timelineChanged(nested.source, at: .zero))
        try await eventually { h.player.swapsStarted == 2 }
        #expect(h.pipeline.pictureTimelineID == h.project.rootTimelineID)
        h.player.readiness.open()
        try await eventually { h.pipeline.pictureTimelineID == nested.id }
    }

    /// Goes into the nested timeline, edits its clip with `edit`, and
    /// comes back out, with `h.player.screen` at 0 as it was left.
    private func goInAndBack(_ h: inout Harness, editing edit: (inout TimelineClip) -> Void) async throws {
        var nested = embedTimeline(in: &h)
        h.builder.gate.open()
        h.pipeline.send(.appeared(h.source(), at: .zero))
        try await eventually { h.player.swapped.count == 1 }
        try await settle(h)
        h.player.screen = Self.frame(at: 0)

        h.pipeline.send(.timelineChanged(nested.source, at: .zero))
        try await eventually { h.player.swapped.count == 2 }
        let clip = h.project.timeline(id: nested.id)!.layers[0].clips[0].id
        h.project.editClip(clip, in: nested.id, edit)
        nested.source = ViewerSource(project: h.project, renderProject: h.project, timelineID: nested.id)
        h.pipeline.show(nested.source)
        try await settle(h)

        h.pipeline.send(.timelineChanged(h.source(), at: .zero))
        try await eventually { h.player.swapped.count == 3 }
        try await settle(h)
    }

    /// An edit of the nested timeline's values while in it changes the
    /// picture of the timeline it is in, not its structure: going back
    /// swaps the kept build in, which draws the values from the clips, but
    /// doesn't show the picture kept, and makes the renderer's plan again.
    @Test func goingBackAfterAValueEditInsideShowsNoKeptPicture() async throws {
        var h = Harness()
        try await goInAndBack(&h) { $0.anchorPoint = AnimatedValue(Vector2(x: 5, y: 0)) }
        #expect(h.pipeline.parkedBuildsUsed == 1)
        #expect(h.player.keptShown.isEmpty)
        // A's plan made again, last, and not swapped. (B's plan for the
        // edit may or may not have been made before going back.)
        try await eventually { h.builder.built.count >= 3 && h.builder.built.last?.timelineID == h.timelineID }
        try await settle(h)
        #expect(h.player.swapped.count == 3)
    }

    /// An edit of the nested timeline's structure changes the structure of
    /// the timeline it is in: going back builds that one again.
    @Test func goingBackAfterAStructuralEditInsideBuildsAgain() async throws {
        var h = Harness()
        try await goInAndBack(&h) { $0.startOffset = CMTime(value: 1, timescale: 2) }
        let builds = h.builder.started.count
        // A, B, B again for the edit, then A.
        #expect(builds == 4)
        #expect(h.pipeline.parkedBuildsUsed == 0)
        #expect(h.player.keptShown.isEmpty)
    }

    /// Critically short of memory, no timeline left is kept: going back
    /// builds it again (F243).
    @Test func shortOfMemoryATimelineLeftIsBuiltAgain() async throws {
        for relief in [MemoryWatch.Relief.trim(to: 0.5), .empty] {
            var h = Harness()
            let nested = embedTimeline(in: &h)
            h.builder.gate.open()
            h.pipeline.send(.appeared(h.source(), at: .zero))
            try await eventually { h.player.swapped.count == 1 }
            try await settle(h)
            h.pipeline.send(.timelineChanged(nested.source, at: .zero))
            try await eventually { h.player.swapped.count == 2 }
            // The last one left stays through a warning.
            h.pipeline.letGoOfParked(relief)
            h.pipeline.send(.timelineChanged(h.source(), at: .zero))
            try await eventually { h.player.swapped.count == 3 }
            #expect(h.pipeline.parkedBuildsUsed == (relief == .empty ? 0 : 1))
        }
    }

    /// Renders finished while away aren't in the kept build: it is shown
    /// at once, then built again with them once swapped in.
    @Test func rendersFinishedWhileAwayAreBuiltInAfterGoingBack() async throws {
        var h = Harness()
        let nested = embedTimeline(in: &h)
        h.builder.gate.open()
        h.pipeline.send(.appeared(h.source(), at: .zero))
        try await eventually { h.player.swapped.count == 1 }
        try await settle(h)

        h.pipeline.send(.timelineChanged(nested.source, at: .zero))
        try await eventually { h.player.swapped.count == 2 }
        h.pipeline.send(.renderFinished)
        try await eventually { h.builder.built.count == 3 }
        try await eventually { h.player.swapped.count == 3 }
        try await settle(h)

        h.pipeline.send(.timelineChanged(h.source(), at: .zero))
        try await eventually { h.player.swapped.count == 5 }
        #expect(h.pipeline.parkedBuildsUsed == 1)
        let last = h.builder.built.last?.timelineID
        #expect(last == h.timelineID)
    }
}
