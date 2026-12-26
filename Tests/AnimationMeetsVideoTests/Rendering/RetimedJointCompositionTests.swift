import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// F165: a dissolve joining a retimed clip blends it with its footage past
/// the cut played on at its speed, in the composition the viewer and an
/// export draw from.
@Suite struct RetimedJointCompositionTests {
    @Test func aDissolveOutOfADoubleSpeedClipPlaysItsSpareFootageAtDoubleSpeed() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        // A's footage: a dark second it plays, then half a bright second
        // and a nearly black rest, past its out point.
        let url = fixture.directory.appending(path: "a-\(UUID().uuidString).mov")
        try await writeMovie(to: url, segments: [(50, 24), (200, 12), (20, 48)])
        let media = MediaClip(
            name: url.lastPathComponent, kind: .video, url: url, duration: CMTime(value: 84, timescale: 24),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        let imported = fixture.project.importClip(media, intoTimeline: fixture.timelineID)
        let a = try #require(imported)
        let t = fixture.timelineID
        // B, a gray clip from its very start: nothing before its in point,
        // so the joint plays wholly after the cut.
        let b = try await fixture.addClip(luma: 120, frames: 48)

        // A plays its first second at 200%: 0–0.5 s. B follows on A's layer.
        let tIndex = try #require(fixture.project.timelines.firstIndex { $0.id == t })
        let aLayer = try #require(fixture.project.timelines[tIndex].layers.firstIndex { $0.id == a.layerID })
        fixture.project.timelines[tIndex].layers[aLayer].clips[0].trimEnd = CMTime(value: 1, timescale: 1)
        fixture.project.timelines[tIndex].layers[aLayer].clips[0].time.speed = AnimatedValue(200)
        let bLayer = try #require(fixture.project.timelines[tIndex].layers.firstIndex { $0.id == b.layerID })
        let found = fixture.project.timelines[tIndex].layers[bLayer].clips.first(where: { $0.id == b.clipID })
        var clipB = try #require(found)
        clipB.startOffset = CMTime(value: 1, timescale: 2)
        fixture.project.timelines[tIndex].layers[bLayer].clips.removeAll { $0.id == b.clipID }
        if fixture.project.timelines[tIndex].layers[bLayer].clips.isEmpty, b.layerID != a.layerID {
            fixture.project.timelines[tIndex].layers.remove(at: bLayer)
        }
        let layer = try #require(fixture.project.timelines[tIndex].layers.firstIndex { $0.id == a.layerID })
        fixture.project.timelines[tIndex].layers[layer].clips.append(clipB)

        fixture.project.setTransition(.crossDissolve, at: .trailing, of: a.clipID, in: t, layer: a.layerID)
        let joint = try #require(fixture.project.joint(at: clipB.id, in: t, layer: a.layerID))
        #expect(joint.lead == .zero)
        #expect(joint.transition.duration == CMTime(value: 1, timescale: 1))

        let composed = try await fixture.build()
        // Just past the cut, A's spare footage is the bright half second,
        // mostly A: joined, not B fading in over nothing.
        let early = try await grayLevel(of: composed, at: CMTime(value: 3, timescale: 5))
        #expect(early > 130, "A's spare footage didn't play under the dissolve: \(early)")
        // 0.4 s past the cut is 0.8 s of A's source at 200%: the dark rest.
        // At 100% it would still be the bright half second (about 168).
        let later = try await grayLevel(of: composed, at: CMTime(value: 9, timescale: 10))
        #expect(later < 110, "A's spare footage didn't play at its speed: \(later)")
    }
}
