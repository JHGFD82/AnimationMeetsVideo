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

    /// The Keyframe Designer is one card at a time, which listens for the
    /// same keys while it is open, gives way to another clip's, and closes
    /// with its clip.
    @Test func theDesignersCardIsOneAtATimeAndGoesWithItsClip() {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let first = project.addShapeLayer(.rectangle, to: timelineID)
        let second = project.addShapeLayer(.ellipse, to: timelineID)
        let hud = KeyframeGraphHUDs()
        hud.update(project: project)
        guard let first, let second else { Issue.record("no shapes"); return }

        hud.showDesigner(KeyframeDesignerKey(timelineID: timelineID, clipID: first.clipID), target: nil)
        let card = hud.designerCard
        #expect(card != nil)
        #expect(hud.isListeningForKeys)

        hud.showDesigner(KeyframeDesignerKey(timelineID: timelineID, clipID: second.clipID), target: nil)
        #expect(hud.designerCard != nil)
        #expect(hud.designerCard !== card)

        project.deleteClips([second.clipID], in: timelineID)
        hud.update(project: project)
        #expect(hud.designerCard == nil)
        #expect(!hud.isListeningForKeys)
    }
}
