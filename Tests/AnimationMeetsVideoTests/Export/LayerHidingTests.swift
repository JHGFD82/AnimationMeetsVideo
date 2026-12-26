import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// A hidden layer stays in its timeline, but its clips play as gaps
/// (docs/timeline.md, "Hiding a layer").
@Suite struct LayerHidingTests {
    @Test func aHiddenLayersClipsAreLeftOutAndTheTimelineKeepsItsLength() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        try await fixture.addClip(luma: 40, frames: 48)
        let top = try await fixture.addClip(luma: 200, frames: 96)
        fixture.project.setLayerHidden(true, top.layerID, in: fixture.timelineID)

        let composed = try await fixture.build(forPreview: true)
        let gray = try await grayLevel(of: composed, at: CMTime(value: 12, timescale: 24))
        #expect(abs(gray - 40) <= 8)
        #expect(composed.composition.duration >= CMTime(value: 95, timescale: 24))

        // Shown again, it plays, its clips as they were.
        fixture.project.setLayerHidden(false, top.layerID, in: fixture.timelineID)
        let shown = try await fixture.build(forPreview: true)
        let again = try await grayLevel(of: shown, at: CMTime(value: 12, timescale: 24))
        #expect(abs(again - 200) <= 8)
    }

    @Test func onlyVideoLayersHideAndTheirClipsKeepTheirOwnSwitch() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        let media = MediaClip(name: "A.mov", kind: .video, url: URL(fileURLWithPath: "/dev/null"), duration: CMTime(value: 2, timescale: 1),
                              frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
        let imported = project.importClip(media, intoTimeline: t)
        let placed = try #require(imported)
        let sound = TimelineLayer(customName: nil, kind: .sound, clips: [])
        project.timelines[0].layers.append(sound)

        project.setLayerHidden(true, placed.layerID, in: t)
        project.setLayerHidden(true, sound.id, in: t)
        let video = try #require(project.timeline(id: t)?.layer(id: placed.layerID))
        #expect(video.isHidden)
        #expect(project.timeline(id: t)?.layer(id: sound.id)?.isHidden == false)
        // Its clip is still on, and doesn't play while the layer is hidden.
        #expect(video.clips[0].enabled)
        #expect(!video.plays(video.clips[0]))
        let played = try #require(project.timeline(id: t)?.withoutDisabledClips().layer(id: placed.layerID))
        #expect(played.clips.isEmpty)
    }

    @Test func hidingIsNamedForUndo() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        let media = MediaClip(name: "A.mov", kind: .video, url: URL(fileURLWithPath: "/dev/null"), duration: CMTime(value: 2, timescale: 1),
                              frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
        let imported = project.importClip(media, intoTimeline: t)
        let placed = try #require(imported)
        var hidden = project
        hidden.setLayerHidden(true, placed.layerID, in: t)
        #expect(ProjectChange.step(from: project, to: hidden)?.name == "Hide \u{201C}Video 1\u{201D}")
        #expect(ProjectChange.step(from: hidden, to: project)?.name == "Show \u{201C}Video 1\u{201D}")
    }

    @Test func aHiddenAdjustmentLayerAdjustsNothingAndAHiddenReachStillStopsIt() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        let media = MediaClip(name: "A.mov", kind: .video, url: URL(fileURLWithPath: "/dev/null"), duration: CMTime(value: 2, timescale: 1),
                              frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
        let imported = project.importClip(media, intoTimeline: t)
        let lower = try #require(imported)
        let added = project.addAdjustmentLayer(to: t)
        let adjustment = try #require(added)
        project.setLayerHidden(true, adjustment.layerID, in: t)
        let played = try #require(project.timeline(id: t)?.withoutDisabledClips())
        #expect(played.layer(id: adjustment.layerID)?.clips.isEmpty == true)
        // The layer a reach stops at stays, hidden, so it still stops there.
        project.setLayerHidden(false, adjustment.layerID, in: t)
        project.setReach(ofClip: adjustment.clipID, in: t, toLayer: lower.layerID)
        project.setLayerHidden(true, lower.layerID, in: t)
        let timeline = try #require(project.timeline(id: t)?.withoutDisabledClips())
        let layer = try #require(timeline.layer(id: adjustment.layerID))
        #expect(project.reachedLayers(of: layer.clips[0], on: layer, in: timeline).map(\.id).contains(lower.layerID))
    }
}
