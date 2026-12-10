import AppKit
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// [ and ] with the viewer's brush, sent as real key presses (see
/// `EventHarness`; run with `UI_EVENTS=1`): they change the brush's size
/// only while the brush is picked and the viewer is the active panel, and
/// otherwise reach the timeline, which sets the loop's ends with them. The
/// timeline is stood in for by a key monitor of its own kind, which hears
/// keys as the timeline's does (`TimelineView.handleKey`).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct SubjectBrushKeyTests {
    private static let well = CGSize(width: 640, height: 400)

    @MainActor
    private final class Rig {
        let state = ProjectState(EditingProject.empty)
        let playback = PlaybackModel()
        let playhead = PlayheadState()
        let effects = EffectsPanelState()
        let canvas = ViewerCanvasState()
        let framing = ViewerFraming()
        let panel = ActivePanel()
        /// The brackets the stand-in timeline heard.
        var loopKeys: [String] = []

        var view: some View { Host(rig: self).environment(state).environment(panel) }
    }

    private struct Host: View {
        let rig: Rig

        var body: some View {
            let project = rig.state.value
            ZStack {
                ViewerCanvas(
                    framing: rig.framing, frameSize: CGSize(width: 1920, height: 1080), playback: rig.playback,
                    handles: ViewerHandlesSource(
                        project: Binding(get: { project }, set: { rig.state.value = $0 }), timelineID: project.rootTimelineID,
                        selection: nil, effectsState: rig.effects, playhead: rig.playhead, state: rig.canvas
                    )
                )
                Color.clear.background(KeyPressMonitor { event in
                    guard let key = event.charactersIgnoringModifiers, key == "[" || key == "]" else { return false }
                    rig.loopKeys.append(key)
                    return true
                })
            }
        }
    }

    /// Runs `body` with the brush's size set to 40, putting back the size
    /// the defaults held.
    private func withSize40(_ body: () async throws -> Void) async rethrows {
        let kept = UserDefaults.standard.object(forKey: Preferences.subjectBrushSize)
        SubjectBrush.size = 40
        defer { UserDefaults.standard.set(kept, forKey: Preferences.subjectBrushSize) }
        try await body()
    }

    private func press(_ key: String, _ harness: EventHarness) async throws {
        harness.key(code: key == "[" ? 33 : 30, characters: key)
        try await harness.settle()
    }

    @Test func theyChangeTheSizeInTheActiveViewerWithTheBrush() async throws {
        try await withSize40 {
            let rig = Rig()
            rig.canvas.pick(.brush)
            rig.panel.current = .viewer
            let harness = EventHarness(rig.view, size: Self.well)
            try await harness.settle(200)
            try await press("]", harness)
            #expect(SubjectBrush.size == 50)
            try await press("[", harness)
            try await press("[", harness)
            #expect(SubjectBrush.size == 32)
            #expect(rig.loopKeys.isEmpty, "the timeline heard \(rig.loopKeys)")
        }
    }

    @Test func theyWorkTheLoopWithTheTimelineActive() async throws {
        try await withSize40 {
            let rig = Rig()
            rig.canvas.pick(.brush)
            rig.panel.current = .timeline
            let harness = EventHarness(rig.view, size: Self.well)
            try await harness.settle(200)
            try await press("]", harness)
            try await press("[", harness)
            #expect(rig.loopKeys == ["]", "["])
            #expect(SubjectBrush.size == 40)
            // The viewer made active again, they are the brush's.
            rig.panel.current = .viewer
            try await harness.settle(200)
            try await press("]", harness)
            #expect(SubjectBrush.size == 50)
            #expect(rig.loopKeys == ["]", "["])
        }
    }

    @Test func theyWorkTheLoopWithoutTheBrush() async throws {
        try await withSize40 {
            let rig = Rig()
            rig.panel.current = .viewer
            let harness = EventHarness(rig.view, size: Self.well)
            try await harness.settle(200)
            try await press("]", harness)
            #expect(rig.loopKeys == ["]"])
            #expect(SubjectBrush.size == 40)
        }
    }
}
}
