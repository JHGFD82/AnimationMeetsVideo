import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// Presses and drags in the empty part of the tracks, with real events in
/// the timeline (run with `UI_EVENTS=1`).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct TimelineLassoInteractionTests {
    /// Keeps what the timeline asks for.
    private final class Host: TimelineHost {
        let project: EditingProject
        var scrubbed: [Double] = []
        var cleared = 0

        init(_ project: EditingProject) { self.project = project }

        func dispatch(_ action: TimelineAction) {
            switch action {
            case .scrub(let time): scrubbed.append(time.seconds)
            case .selectLayer: cleared += 1
            default: break
            }
        }
        func dropScenes(_ payloads: [MediaDragPayload], onLayer: UUID?, at: CMTime, newLayer: NewLayerPlace?) -> Bool { false }
        func dropFiles(_ urls: [URL], onLayer: UUID?, at: CMTime, newLayer: NewLayerPlace?) {}
        func sceneTracks() -> [UUID: ChangeScoreTrack] { [:] }
        func readProject() -> EditingProject { project }
    }

    private let host: Host
    private let harness: EventHarness
    private let picked = ScriptWindowState()
    private let clips: Set<UUID>
    /// In the empty sound area, right of the clips above it, and on the
    /// start of the first.
    private let empty = CGPoint(x: 1100, y: 270), onClips = CGPoint(x: 170, y: 140)

    /// Two shapes of a second each, one after the other on the top layer:
    /// only its row fits here, and a lasso leaves out what is scrolled away.
    init() async throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let made = [project.addShapeLayer(.star, to: main), project.addShapeLayer(.rectangle, to: main)]
        let below = try #require(made[0]), top = try #require(made[1])
        clips = [below.clipID, top.clipID]
        for id in clips { project.editClip(id, in: main) { $0.trimEnd = CMTime(value: 1, timescale: 1) } }
        project.moveClip(below.clipID, in: main, layer: below.layerID, onto: top.layerID, to: CMTime(value: 2, timescale: 1))
        host = Host(project)
        let playback = PlaybackModel()
        harness = EventHarness(AnimationMeetsVideo.TimelineView(
            project: project, timeline: project.timelines[0], timelineID: main, selection: nil,
            beatTracks: [:], beatClicks: playback.beatClicks, playback: playback, playhead: PlayheadState(), host: host,
            showsEffectsLibrary: .constant(false), showsSidePanel: .constant(false), showsEffects: false,
            showsMeter: .constant(false), effectsState: EffectsPanelState()
        ).environment(\.scriptWindow, picked), size: CGSize(width: 1200, height: 500))
        try await harness.settle(600)
        harness.keepPicture("timeline-lasso")
    }

    @Test func aLassoPicksWhatItCovers() async throws {
        try await harness.press(at: empty, dragTo: onClips)
        try await waitUntil("the clips to be picked as it covers them; \(harness.delivered)", limit: .seconds(10)) { picked.groupSelection == clips }
        harness.keepPicture("timeline-lasso-dragged")
        harness.mouse(.leftMouseUp, at: onClips)
        try await harness.settle(500)
        #expect(picked.groupSelection == clips)
        #expect(host.scrubbed.isEmpty, "A lasso leaves the playhead where it is.")
    }

    @Test func escapePutsTheSelectionBackAndEndsTheLasso() async throws {
        try await harness.press(at: empty, dragTo: onClips)
        try await waitUntil("the clips to be picked; \(harness.delivered)", limit: .seconds(10)) { picked.groupSelection == clips }
        harness.escape()
        try await waitUntil("the clips to be let go", limit: .seconds(10)) { picked.groupSelection.isEmpty }
        // The rest of the drag picks nothing.
        harness.mouse(.leftMouseDragged, at: CGPoint(x: onClips.x + 20, y: onClips.y))
        harness.mouse(.leftMouseUp, at: CGPoint(x: onClips.x + 20, y: onClips.y))
        try await harness.settle(200)
        #expect(picked.groupSelection.isEmpty)
        #expect(host.scrubbed.isEmpty)
    }

    @Test func aClickMovesThePlayheadAndClearsTheSelection() async throws {
        try await harness.press(at: empty, dragTo: onClips)
        harness.mouse(.leftMouseUp, at: onClips)
        try await waitUntil("the clips to be picked; \(harness.delivered)", limit: .seconds(10)) { picked.groupSelection == clips }
        try await harness.click(at: empty)
        try await waitUntil("the click to be heard; \(harness.delivered)", limit: .seconds(10)) { !host.scrubbed.isEmpty }
        #expect(picked.groupSelection.isEmpty)
        #expect(host.cleared > 0)
    }
}
}
