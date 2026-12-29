import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Working on several clips together: copy, paste, duplicate, delete and
/// putting them in a timeline of their own.
@Suite struct ClipGroupTests {
    private func t(_ frame: Int64) -> CMTime { CMTime(value: frame, timescale: 24) }

    private func video(_ name: String) -> MediaClip {
        MediaClip(name: name, kind: .video, url: nil, duration: t(240), frameRate: 24, colorSpace: .rec709, codecName: "Test")
    }

    /// Layer `top`, made second, with clips at frames 0 and 24; layer
    /// `bottom`, made first, with one clip at frame 12 (24 frames each).
    private struct Fixture {
        var project: EditingProject
        var topLayer: UUID
        var bottomLayer: UUID
        var topClips: [UUID]
        var bottomClip: UUID
        var timeline: UUID { project.rootTimelineID }
    }

    private func fixture() throws -> Fixture {
        var project = EditingProject.empty
        let a = video("A"), b = video("B")
        project.clips = [a, b]
        let bottomAdded = project.addPieces([MediaPiece(assetID: b.id, start: t(0), end: t(24))], intoTimeline: project.rootTimelineID)
        let bottom = try #require(bottomAdded)
        let topAdded = project.addPieces(
            [MediaPiece(assetID: a.id, start: t(0), end: t(24)), MediaPiece(assetID: a.id, start: t(24), end: t(48))],
            intoTimeline: project.rootTimelineID
        )
        let top = try #require(topAdded)
        project.moveClip(bottom.clipIDs[0], in: project.rootTimelineID, layer: bottom.layerID, to: t(12))
        return Fixture(project: project, topLayer: top.layerID, bottomLayer: bottom.layerID, topClips: top.clipIDs, bottomClip: bottom.clipIDs[0])
    }

    private func starts(_ project: EditingProject, _ layerID: UUID) -> [CMTime] {
        project.timelines[0].layer(id: layerID)?.clips.map(\.startOffset) ?? []
    }

    @Test func aGroupKeepsItsClipsPlacesInTimeAndAcrossLayers() throws {
        let f = try fixture()
        let ids = Set(f.topClips + [f.bottomClip])
        let group = try #require(f.project.clipGroup(ids, in: f.timeline))
        #expect(group.start == t(0))
        #expect(group.end == t(48))
        #expect(group.bundles.map(\.clip.startOffset) == [t(0), t(12), t(24)])
    }

    @Test func pastingAGroupLaysItOutFromTheStartOntoOneLayerPerSourceLayer() throws {
        var f = try fixture()
        let ids = Set(f.topClips + [f.bottomClip])
        let group = try #require(f.project.clipGroup(ids, in: f.timeline))
        let other = f.project.addTimeline(name: "Other", frameSize: CGSize(width: 1920, height: 1080), frameRate: 24, colorSpace: .rec709)
        let placed = f.project.paste(group, in: other, at: t(100))
        #expect(placed.count == 3)
        let layers = try #require(f.project.timeline(id: other)).layers
        #expect(layers.count == 2)
        let starts = layers.map { $0.clips.map(\.startOffset) }.sorted { $0.count > $1.count }
        #expect(starts == [[t(100), t(124)], [t(112)]])
    }

    @Test func duplicatingAGroupPutsCopiesRightAfterIt() throws {
        var f = try fixture()
        let ids = Set(f.topClips + [f.bottomClip])
        let copies = f.project.duplicateClips(ids, in: f.timeline)
        #expect(copies.count == 3)
        #expect(starts(f.project, f.topLayer) == [t(0), t(24), t(48), t(72)])
        #expect(starts(f.project, f.bottomLayer) == [t(12), t(60)])
    }

    @Test func optionDraggingAGroupCopiesItThereAndLeavesTheClips() throws {
        var f = try fixture()
        let ids: Set<UUID> = [f.topClips[1], f.bottomClip]
        let copies = f.project.copyClips(ids, in: f.timeline, by: t(100))
        #expect(copies.count == 2)
        #expect(Set(copies.map(\.clipID)).isDisjoint(with: ids))
        #expect(starts(f.project, f.topLayer) == [t(0), t(24), t(124)])
        #expect(starts(f.project, f.bottomLayer) == [t(12), t(112)])
        // A drag that went nowhere copies nothing.
        #expect(f.project.copyClips(ids, in: f.timeline, by: .zero).isEmpty)
    }

    @Test func optionDraggingAGroupAcrossLayersCopiesOntoTheLayersItReaches() throws {
        var (f, above, _, _) = try layered()
        let ids: Set<UUID> = [f.topClips[1], f.bottomClip]
        let shift = try #require(f.project.timelines[0].layerShift(of: ids, with: f.topLayer, by: -1))
        let copies = f.project.copyClips(ids, in: f.timeline, by: .zero, across: shift)
        #expect(copies.count == 2)
        #expect(starts(f.project, above) == [t(24)])
        #expect(f.project.timelines[0].layer(id: f.topLayer)?.clips.count == 3)
        // The originals stay where they were.
        #expect(starts(f.project, f.bottomLayer) == [t(12)])
    }

    @Test func deletingAGroupRemovesTheClipsAndKeepsTheLayers() throws {
        var f = try fixture()
        f.project.deleteClips([f.topClips[0], f.bottomClip], in: f.timeline)
        #expect(f.project.timelines[0].layer(id: f.topLayer)?.clips.map(\.id) == [f.topClips[1]])
        #expect(f.project.timelines[0].layer(id: f.bottomLayer)?.clips.isEmpty == true)
    }

    @Test func nestingMovesTheClipsIntoATimelineOfTheirOwnAndPutsItInTheirPlace() throws {
        var f = try fixture()
        let ids = Set([f.topClips[1], f.bottomClip])
        let nestedResult = f.project.nestClips(ids, in: f.timeline, named: "Group")
        let nested = try #require(nestedResult)

        // The new timeline has both clips, from zero, on their own layers.
        let inner = try #require(f.project.timeline(id: nested.timelineID))
        #expect(inner.name == "Group")
        #expect(inner.layers.count == 2)
        #expect(Set(inner.layers.flatMap(\.clips).map(\.id)) == ids)
        #expect(inner.layers.flatMap(\.clips).map(\.startOffset).sorted(by: { $0 < $1 }) == [t(0), t(12)])

        // Out of the original layers, one clip standing in for them from
        // where the earliest started (frame 12).
        #expect(f.project.timelines[0].layer(id: f.topLayer)?.clips.map(\.id) == [f.topClips[0]])
        #expect(f.project.timelines[0].layer(id: f.bottomLayer)?.clips.map(\.id) == [nested.clipID])
        let outer = try #require(f.project.timelines[0].layer(id: nested.layerID))
        #expect(outer.clips.count == 1)
        #expect(outer.clips[0].source == .timeline(nested.timelineID))
        #expect(outer.clips[0].startOffset == t(12))
        #expect(outer.clips[0].placedDuration == inner.duration)
        // On the lowest of their layers.
        #expect(nested.layerID == f.bottomLayer)
        #expect(f.project.timelines[0].layers.count == 2)
    }

    /// A timeline of video layers, top first, each with 24-frame clips at
    /// these frames; the clips by layer.
    private func stack(_ starts: [[Int64]]) -> (project: EditingProject, clips: [[UUID]]) {
        var project = EditingProject.empty
        let source = video("V")
        project.clips = [source]
        project.timelines[0].layers = starts.map { starts in
            TimelineLayer(customName: nil, kind: .video, clips: starts.map {
                TimelineClip(source: .media(source.id), startOffset: t($0), trimStart: t(0), trimEnd: t(24))
            })
        }
        return (project, project.timelines[0].layers.map { $0.clips.map(\.id) })
    }

    @Test func aNestedTimelineGoesOnTheLowestOfItsLayersWithRoom() throws {
        // The top and middle layers' clips span frames 0 to 48, where the
        // bottom of the three has one more, left behind.
        var (project, clips) = stack([[0], [24], [0, 24]])
        let nesting = project.nestClips([clips[0][0], clips[1][0], clips[2][0]], in: project.rootTimelineID, named: "N")
        let nested = try #require(nesting)
        #expect(project.timelines[0].layers.map { $0.clips.map(\.id) } == [[], [nested.clipID], [clips[2][1]]])
        #expect(project.timelines[0].layers[1].id == nested.layerID)
    }

    @Test func aNestedTimelineWithNoRoomOnItsLayersGetsOneOverThem() throws {
        var (project, clips) = stack([[0], [0, 24], [24, 0]])
        let nesting = project.nestClips([clips[1][0], clips[2][0]], in: project.rootTimelineID, named: "N")
        let nested = try #require(nesting)
        #expect(project.timelines[0].layers.map { $0.clips.map(\.id) } == [clips[0], [nested.clipID], [clips[1][1]], [clips[2][1]]])
    }

    @Test func blankLayersBetweenNestedClipsAreKept() throws {
        // The second is empty, and the fourth's clip is left behind.
        var (project, clips) = stack([[48], [0], [], [0], [60], [0], [48]])
        let nesting = project.nestClips([clips[1][0], clips[3][0], clips[5][0]], in: project.rootTimelineID, named: "N")
        let nested = try #require(nesting)
        let inner = try #require(project.timeline(id: nested.timelineID))
        #expect(inner.layers.map { $0.clips.map(\.id) } == [clips[1], [], clips[3], [], clips[5]])
        #expect(project.timelines[0].layers.map { $0.clips.map(\.id) } == [clips[0], [], [], [], clips[4], [nested.clipID], clips[6]])
    }

    @Test func movingAGroupMovesEachClipOnItsOwnLayer() throws {
        var f = try fixture()
        let moved = f.project.moveClips([f.topClips[1], f.bottomClip], in: f.timeline, by: t(6))
        #expect(moved)
        #expect(starts(f.project, f.topLayer) == [t(0), t(30)])
        #expect(starts(f.project, f.bottomLayer) == [t(18)])
    }

    @Test func aGroupStopsAtZeroAndMovesByWholeFrames() throws {
        var f = try fixture()
        let ids: Set<UUID> = [f.topClips[1], f.bottomClip]
        #expect(f.project.groupMoveDelta(ids, in: f.timeline, toward: t(-100)) == t(-12))
        #expect(f.project.groupMoveDelta(ids, in: f.timeline, toward: CMTime(value: 1, timescale: 100)) == .zero)
        let moved = f.project.moveClips(ids, in: f.timeline, by: CMTime(value: 1, timescale: 100))
        #expect(!moved)
    }

    /// The fixture with an empty video layer above its two, and a sound
    /// layer holding a song-length clip below.
    private func layered() throws -> (f: Fixture, above: UUID, sound: UUID, soundClip: UUID) {
        var f = try fixture()
        let above = TimelineLayer(customName: nil, kind: .video, clips: [])
        let tone = MediaClip(name: "Tone", kind: .audio, url: nil, duration: t(240), frameRate: 0, colorSpace: .rec709, codecName: "Test")
        f.project.clips.append(tone)
        let clip = TimelineClip(source: .media(tone.id), startOffset: t(0), trimStart: t(0), trimEnd: t(48))
        let sound = TimelineLayer(customName: nil, kind: .sound, clips: [clip])
        f.project.timelines[0].layers.insert(above, at: 0)
        f.project.timelines[0].layers.append(sound)
        return (f, above.id, sound.id, clip.id)
    }

    @Test func aGroupMovesAcrossLayersTogetherLeavingSoundWhereItIs() throws {
        var (f, above, sound, soundClip) = try layered()
        let ids: Set<UUID> = [f.topClips[1], f.bottomClip, soundClip]
        let shift = try #require(f.project.timelines[0].layerShift(of: ids, from: f.bottomLayer, onto: f.topLayer))
        #expect(shift == LayerShift(kind: .video, by: -1))
        let moved = f.project.moveClips(ids, in: f.timeline, by: t(24), across: shift)
        #expect(moved)
        // Each went up one, and 24 frames later.
        #expect(f.project.timelines[0].layer(id: above)?.clips.map(\.id) == [f.topClips[1]])
        #expect(starts(f.project, above) == [t(48)])
        #expect(f.project.timelines[0].layer(id: f.topLayer)?.clips.map(\.id) == [f.topClips[0], f.bottomClip])
        #expect(starts(f.project, f.topLayer) == [t(0), t(36)])
        #expect(f.project.timelines[0].layer(id: f.bottomLayer)?.clips.isEmpty == true)
        #expect(starts(f.project, sound) == [t(24)])
    }

    /// With no time in the move, what is under the clips where they land
    /// is pushed later, and the layers they leave stay as they were.
    @Test func aGroupMovedStraightUpPushesWhatItLandsOn() throws {
        var (f, _, _, _) = try layered()
        let shift = LayerShift(kind: .video, by: -1)
        f.project.moveClips([f.bottomClip], in: f.timeline, by: .zero, across: shift)
        // At frame 12, over both: they go after it.
        #expect(f.project.timelines[0].layer(id: f.topLayer)?.clips.map(\.id) == [f.bottomClip] + f.topClips)
        #expect(starts(f.project, f.topLayer) == [t(12), t(36), t(60)])
    }

    @Test func aGroupStopsWhereTheFirstOfItRunsOutOfLayers() throws {
        let (f, above, sound, soundClip) = try layered()
        let timeline = f.project.timelines[0]
        let both: Set<UUID> = [f.topClips[0], f.bottomClip]
        // One layer of room above both, none below.
        #expect(timeline.layerShift(of: both, from: f.bottomLayer, onto: above)?.by == -1)
        #expect(timeline.layerShift(of: both, with: f.topLayer, by: 1) == nil)
        #expect(timeline.layerShift(of: [f.topClips[0]], with: f.topLayer, by: 5)?.by == 1)
        // Never onto another sort of layer.
        #expect(timeline.layerShift(of: both, from: f.bottomLayer, onto: sound) == nil)
        #expect(timeline.layerShift(of: [soundClip], with: sound, by: -1) == nil)
    }

    /// Past the last layer the group gets one more, those furthest that way
    /// going onto it; not when they are all there is on the last layer.
    @Test func aGroupGoesPastTheLastLayerOntoANewOne() throws {
        var f = try fixture()
        let both: Set<UUID> = [f.topClips[0], f.bottomClip]
        let timeline = f.project.timelines[0]
        #expect(timeline.layerShift(of: both, with: f.bottomLayer, past: .bottom) == nil)
        let shift = try #require(timeline.layerShift(of: both, with: f.bottomLayer, past: .top))
        #expect(shift == LayerShift(kind: .video, by: -1, newLayerAt: .top))
        let moved = f.project.moveClips(both, in: f.timeline, by: .zero, across: shift)
        #expect(moved)
        let layers = f.project.timelines[0].layers
        #expect(layers.count == 3 && layers[1].id == f.topLayer && layers[2].id == f.bottomLayer)
        #expect(layers[0].clips.map(\.id) == [f.topClips[0]])
        #expect(layers[1].clips.map(\.id) == [f.bottomClip, f.topClips[1]])
        #expect(layers[2].clips.isEmpty)
    }

    /// Copies leave theirs where they are, so even clips alone on the last
    /// layer can be copied past it.
    @Test func aGroupIsCopiedPastTheLastLayer() throws {
        var f = try fixture()
        let shift = try #require(f.project.timelines[0].layerShift(of: [f.bottomClip], with: f.bottomLayer, past: .bottom, copying: true))
        let copies = f.project.copyClips([f.bottomClip], in: f.timeline, by: .zero, across: shift)
        #expect(copies.count == 1)
        let layers = f.project.timelines[0].layers
        #expect(layers.count == 3 && layers[2].id == copies.first?.layerID)
        #expect(layers[1].clips.map(\.id) == [f.bottomClip])
    }

    @Test func clipsInAMovedGroupsWayArePushedLater() throws {
        var f = try fixture()
        // The first top clip moves onto the second, which isn't picked.
        f.project.moveClips([f.topClips[0], f.bottomClip], in: f.timeline, by: t(12))
        #expect(f.project.timelines[0].layer(id: f.topLayer)?.clips.map(\.id) == f.topClips)
        #expect(starts(f.project, f.topLayer) == [t(12), t(36)])
    }

    @Test func shiftClickPicksTheClipsBetweenAcrossLayers() throws {
        let f = try fixture()
        let timeline = f.project.timelines[0]
        // From the second top clip down to the bottom clip: frames 12-48 on
        // both layers, which takes in every clip.
        #expect(timeline.clipRange(from: f.topClips[1], to: f.bottomClip) == Set(f.topClips + [f.bottomClip]))
        // Along one layer, only that layer.
        #expect(timeline.clipRange(from: f.topClips[0], to: f.topClips[1]) == Set(f.topClips))
    }
}
