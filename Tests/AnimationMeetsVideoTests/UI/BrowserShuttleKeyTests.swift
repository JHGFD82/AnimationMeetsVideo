import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// J, K and L while the browser skims a clip, with real key events (see
/// `EventHarness`; run with `UI_EVENTS=1`): the timeline hears them first,
/// and gives them to the clip skimmed.
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct BrowserShuttleKeyTests {
    private struct Surface: View {
        let state: ProjectState
        let playback: PlaybackModel
        let skim: BrowserSkim
        @State private var renderer = RenderScheduler()
        @State private var imports = MediaImports()
        @State private var beatMatch = BeatMatchController()
        @State private var motionDesign = MotionDesignController()
        @State private var sceneSplitter = SceneSplitter()
        @State private var usesFinder = UsesFinder()

        var body: some View {
            @Bindable var state = state
            TimelineEditorSurface(
                project: $state.value, timelineID: state.value.rootTimelineID, selection: .constant(nil),
                playback: playback, analysis: AssetAnalysis()
            )
            .environment(state)
            .environment(renderer).environment(imports).environment(beatMatch).environment(motionDesign)
            .environment(skim).environment(sceneSplitter).environment(usesFinder)
        }
    }

    @Test func theyPlayTheClipSkimmed() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "amv-shuttle-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await writeCompressedMovie(to: url, segments: [(0, 48), (255, 192)])
        let length = CMTime(value: 10, timescale: 1)
        let clip = MediaClip(
            name: "Skimmed", kind: .video, url: url, duration: length, frameRate: 24, colorSpace: .rec709, codecName: "H.264"
        )
        let skim = BrowserSkim(), playback = PlaybackModel()
        defer { skim.end() }
        let harness = EventHarness(Surface(state: ProjectState(.empty), playback: playback, skim: skim), size: CGSize(width: 1200, height: 800))
        try await harness.settle(300)

        skim.skim(.init(item: "clip", clip: clip, start: .zero, duration: length), at: 5)
        try await waitUntil("the clip to open") { skim.player.currentItem?.canPlayReverse == true }
        harness.key(code: 37, characters: "l")
        try await waitUntil("L to play the clip") { skim.isPlaying && skim.player.rate == 1 }
        harness.key(code: 37, characters: "l")
        try await waitUntil("L again to play it faster") { skim.player.rate == 2 }
        harness.key(code: 38, characters: "j")
        try await waitUntil("J to turn it around") { skim.player.rate == -1 }
        harness.key(code: 40, characters: "k")
        try await waitUntil("K to stop it") { !skim.isPlaying }
        #expect(!playback.isPlaying)
        #expect(skim.isActive)
    }
}
}
