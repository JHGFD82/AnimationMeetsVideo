import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// What a timeline's actions do to the project and the selection, without
/// the editor.
@Suite struct TimelineActionEditsTests {
    private var project = EditingProject.empty
    private let main: UUID
    private let top: (layerID: UUID, clipID: UUID), below: (layerID: UUID, clipID: UUID)

    /// Two shapes, one over the other.
    init() throws {
        main = project.rootTimelineID
        let made = [project.addShapeLayer(.star, to: main), project.addShapeLayer(.rectangle, to: main)]
        (below, top) = (try #require(made[0]), try #require(made[1]))
    }

    private func selected(_ clip: (layerID: UUID, clipID: UUID)) -> TimelineSelection {
        TimelineSelection(timelineID: main, layerID: clip.layerID, timelineClipID: clip.clipID)
    }

    @Test func theSelectionFollowsAClipToItsNewLayer() throws {
        var edited = project
        let past = CMTime(value: 100, timescale: 1)
        let action = TimelineAction.moveClip(layer: below.layerID, clip: below.clipID, toLayer: top.layerID, start: past)
        let edit = try #require(action.edit(in: main, sceneTracks: [:]))
        #expect(edit.placesClips)
        edit.apply(&edited)
        #expect(edited.clipAndLayer(below.clipID, in: main)?.layer.id == top.layerID)
        #expect(action.selection(after: selected(below), on: main, in: edited)?.layerID == top.layerID)
        // Another clip's selection stays, and so does its own when the
        // edit was refused.
        #expect(action.selection(after: selected(top), on: main, in: edited) == selected(top))
        #expect(action.selection(after: selected(below), on: main, in: project) == selected(below))
        #expect(action.selection(after: nil, on: main, in: edited) == nil)
    }

    @Test func theSelectionFollowsAClipToALayerMadeForIt() throws {
        var edited = project
        let action = TimelineAction.moveClipToNewLayer(
            layer: below.layerID, clip: below.clipID, at: NewLayerPlace(kind: .video), start: .zero
        )
        try #require(action.edit(in: main, sceneTracks: [:])).apply(&edited)
        let layer = try #require(edited.clipAndLayer(below.clipID, in: main)).layer.id
        #expect(![top.layerID, below.layerID].contains(layer))
        #expect(action.selection(after: selected(below), on: main, in: edited)?.layerID == layer)
    }

    @Test func deletingLetsGoOfWhatIsDeleted() throws {
        var edited = project
        let layer = TimelineAction.deleteLayer(top.layerID)
        try #require(layer.edit(in: main, sceneTracks: [:])).apply(&edited)
        #expect(edited.timeline(id: main)?.layer(id: top.layerID) == nil)
        #expect(layer.selection(after: selected(top), on: main, in: edited) == nil)
        #expect(layer.selection(after: selected(below), on: main, in: edited) == selected(below))
        let clip = TimelineAction.deleteClip(layer: below.layerID, clip: below.clipID)
        #expect(clip.selection(after: selected(below), on: main, in: edited) == nil)
    }

    @Test func whatIsAskedOfTheViewerEditsNothingAndKeepsTheSelection() {
        for action in [TimelineAction.scrub(.zero), .trimPreview(nil, .both), .cutPreview(outgoing: nil, incoming: nil), .setShowsEffects(true)] {
            #expect(action.edit(in: main, sceneTracks: [:]).map { _ in true } == nil)
            #expect(action.selection(after: selected(top), on: main, in: project) == selected(top))
        }
    }
}
