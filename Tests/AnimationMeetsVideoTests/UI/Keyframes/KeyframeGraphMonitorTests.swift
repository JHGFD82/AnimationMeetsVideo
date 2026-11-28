import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The graph panels' keys (Space, C, [, ], Delete, Escape) are heard by a
/// key monitor installed when a panel opens. It was never removed, so
/// every editor that had opened a graph left one running on each key
/// press for the rest of the session (code-review-notes.md, F130).
@MainActor
@Suite(.serialized) struct KeyframeGraphMonitorTests {
    @Test func theKeyMonitorGoesWithTheLastPanel() {
        var project = EditingProject.empty
        let tone = MediaClip(
            name: "Tone", kind: .audio, url: URL(filePath: "/amv-graph-monitor.wav"), duration: CMTime(value: 1, timescale: 1),
            frameRate: 0, colorSpace: .rec709, codecName: "PCM", hasAudio: true
        )
        let imported = project.importClip(tone, intoTimeline: project.rootTimelineID)
        let hud = KeyframeGraphHUDs()
        hud.update(project: project)
        let clipID = imported?.clipID ?? UUID()
        #expect(!hud.isListeningForKeys)

        hud.show(ParameterKey(timelineID: project.rootTimelineID, parameter: .clipVolume(clipID: clipID)))
        hud.show(ParameterKey(timelineID: project.rootTimelineID, parameter: .clipPan(clipID: clipID)))
        #expect(hud.isListeningForKeys)

        hud.closeAll()
        #expect(!hud.isListeningForKeys)
        // The next panel listens again.
        hud.show(ParameterKey(timelineID: project.rootTimelineID, parameter: .clipVolume(clipID: clipID)))
        #expect(hud.isListeningForKeys)
        hud.closeAll()
    }
}
