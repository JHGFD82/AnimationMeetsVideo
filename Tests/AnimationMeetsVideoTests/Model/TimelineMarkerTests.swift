import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Markers on a timeline, its sections and its clips (docs/timeline.md,
/// "Markers").
@Suite struct TimelineMarkerTests {
    /// The time of frame `frame` at 24 frames a second.
    private func at(_ frame: Int64) -> CMTime { CMTime(value: frame, timescale: 24) }

    /// Four seconds of video from the start, and a section over frames 24
    /// to 72.
    private func project() throws -> (project: EditingProject, timelineID: UUID, layerID: UUID, clipID: UUID, sectionID: UUID) {
        var project = EditingProject.empty
        let media = MediaClip(
            name: "Clip", kind: .video, url: nil, duration: at(96), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        let placed = project.importClip(media, intoTimeline: project.rootTimelineID)
        let ids = try #require(placed)
        let section = project.addSection(named: "Chorus", in: project.rootTimelineID, from: at(24), to: at(72))
        return (project, project.rootTimelineID, ids.layerID, ids.clipID, try #require(section))
    }

    private func times(_ project: EditingProject, on owner: MarkerOwner) -> [CMTime] {
        project.timelines[0].placedMarkers().filter { $0.id.owner == owner }.map(\.time)
    }

    @Test func markingTwiceAtAFrameTakesTheMarkerAway() throws {
        var (project, t, _, clip, section) = try project()
        for owner in [MarkerOwner.timeline, .section(section), .clip(clip)] {
            #expect(project.toggleMarkers(on: [owner], at: at(30), in: t) == .added(1))
            #expect(times(project, on: owner) == [at(30)])
            #expect(project.toggleMarkers(on: [owner], at: at(30), in: t) == .removed(1))
            #expect(times(project, on: owner).isEmpty)
        }
    }

    /// Several marked at once: those without a marker get one, and only
    /// when all have one are they taken away.
    @Test func markingSeveralFillsInBeforeItTakesAway() throws {
        var (project, t, _, clip, section) = try project()
        project.toggleMarkers(on: [.clip(clip)], at: at(30), in: t)
        let both = [MarkerOwner.clip(clip), .section(section)]
        #expect(project.toggleMarkers(on: both, at: at(30), in: t) == .added(1))
        #expect(project.toggleMarkers(on: both, at: at(30), in: t) == .removed(2))
        // Off the section, only the clip is marked; off both, nothing.
        #expect(project.toggleMarkers(on: both, at: at(10), in: t) == .added(1))
        #expect(project.toggleMarkers(on: both, at: at(200), in: t) == nil)
    }

    /// A clip's marker is on its footage: it moves with the clip, hides
    /// under a trim, and both halves of a split show their own side's.
    @Test func aClipsMarkerStaysOnItsFootage() throws {
        var (project, t, layer, clip, _) = try project()
        project.toggleMarkers(on: [.clip(clip)], at: at(20), in: t)
        project.toggleMarkers(on: [.clip(clip)], at: at(60), in: t)
        project.moveClip(clip, in: t, layer: layer, to: at(100))
        #expect(times(project, on: .clip(clip)) == [at(120), at(160)])

        project.split(clip, in: t, layer: layer, atTimelineTime: at(140))
        let clips = try #require(project.timeline(id: t)?.layer(id: layer)?.clips)
        #expect(clips.count == 2)
        #expect(clips.map { times(project, on: .clip($0.id)) } == [[at(120)], [at(160)]])
    }

    @Test func aRetimedOrReversedClipIsMarkedAtThePlayheadsFrame() throws {
        for speed in [50.0, 137, -100, -73] {
            var (project, t, _, clip, _) = try project()
            project.editClip(clip, in: t) { $0.time.speed = AnimatedValue(speed) }
            for frame in Int64(1)..<40 {
                project.toggleMarkers(on: [.clip(clip)], at: at(frame), in: t)
                #expect(times(project, on: .clip(clip)) == [at(frame)], "\(speed)% at \(frame)")
                #expect(project.toggleMarkers(on: [.clip(clip)], at: at(frame), in: t) == .removed(1))
            }
        }
    }

    /// A section takes its markers along, but its start edge leaves them.
    @Test func aSectionsMarkersMoveWithItNotWithItsEdge() throws {
        var (project, t, _, _, section) = try project()
        project.toggleMarkers(on: [.section(section)], at: at(48), in: t)
        project.setSectionEdge(section, edge: .start, in: t, to: at(30))
        #expect(times(project, on: .section(section)) == [at(48)])
        project.moveSection(section, in: t, to: at(130))
        #expect(times(project, on: .section(section)) == [at(148)])
        let made = project.copySection(section, in: t, to: at(300))
        let copy = try #require(made)
        #expect(times(project, on: .section(copy)) == [at(318)])
    }

    @Test func aMarkerMovesOnlyWithinWhatItIsOn() throws {
        var (project, t, _, clip, section) = try project()
        project.toggleMarkers(on: [.clip(clip), .section(section), .timeline], at: at(48), in: t)
        for marker in project.timelines[0].placedMarkers() { project.moveMarker(marker.id, in: t, to: at(500)) }
        #expect(times(project, on: .clip(clip)) == [at(95)])
        #expect(times(project, on: .section(section)) == [at(71)])
        #expect(times(project, on: .timeline) == [at(500)])
        for marker in project.timelines[0].placedMarkers() { project.moveMarker(marker.id, in: t, to: at(-5)) }
        #expect(times(project, on: .section(section)) == [at(24)])
        #expect(times(project, on: .timeline) == [.zero])
    }

    @Test func markersAreSnapTargetsButNotForWhatCarriesThem() throws {
        var (project, t, _, clip, _) = try project()
        project.toggleMarkers(on: [.clip(clip), .timeline], at: at(36), in: t)
        project.toggleMarkers(on: [.clip(clip)], at: at(50), in: t)
        let targets = project.snapTargets(in: t, playhead: nil, markers: [])
        let near = at(1)
        #expect(targets.nearest(to: at(37), within: near) == at(36))
        // Moving the clip, its own marker is no target; trimming it is.
        #expect(targets.nearest(to: at(51), within: near, excluding: clip) == nil)
        #expect(targets.nearest(to: at(51), within: near, excluding: clip, ownMarkers: true) == at(50))
        // Its marker, 10 frames in, comes near the timeline's, with its
        // start out of reach of the section's, which would go first.
        let snapped = targets.snappedStart(at(27), duration: at(200), marks: [at(10)], within: near, excluding: clip)
        #expect(snapped?.start == at(26) && snapped?.target == at(36))
    }

    /// Marking draws and plays nothing new, so M mustn't rebuild the
    /// player's item, while it plays above all.
    @Test func markingKeepsTheComposition() throws {
        let (before, t, _, clip, section) = try project()
        var after = before
        after.toggleMarkers(on: [.clip(clip), .section(section), .timeline], at: at(30), in: t)
        #expect(after != before)
        #expect(CompositionKey(project: after) == CompositionKey(project: before))
    }

    @Test func aDuplicatedTimelineKeepsItsMarkers() throws {
        var (project, t, _, _, _) = try project()
        project.toggleMarkers(on: [.timeline], at: at(30), in: t)
        let made = project.duplicateTimeline(t)
        let id = try #require(made)
        #expect(project.timeline(id: id)?.markers.map(\.time) == [at(30)])
    }
}
