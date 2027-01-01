import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The menus offer an item of the timeline's only when it would do something.
@MainActor @Suite struct TimelineMenuStateTests {
    private func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }

    /// A root timeline holding one ten-second clip at `start`.
    private func timeline(clipAt start: Double = 0) throws -> (Timeline, UUID) {
        var project = EditingProject.empty
        let media = MediaClip(name: "Clip", kind: .video, url: nil, duration: seconds(10), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
        let imported = project.importClip(media, intoTimeline: project.rootTimelineID)
        let ids = try #require(imported)
        project.moveClip(ids.clipID, in: project.rootTimelineID, layer: ids.layerID, to: seconds(start))
        return (try #require(project.timeline(id: project.rootTimelineID)), ids.clipID)
    }

    private func state(
        _ timeline: Timeline, clips: Set<UUID> = [], at time: Double? = 0,
        zoom: Double = 0, fitted: Bool = true, locked: Set<UUID> = [], loop: LoopRegion? = nil, freezable: Set<UUID> = []
    ) -> TimelineMenuState {
        TimelineMenuState.make(
            timeline: timeline, selection: .init(clips: clips, canDelete: false),
            parkedAt: time.map { seconds($0) }, zoomFraction: zoom, isFitted: fitted, locked: locked, loop: loop,
            freezable: freezable
        )
    }

    /// M is offered where what is selected is at the playhead, and says
    /// when it takes a marker away; the jumps where there is one that way.
    @Test func theMarkerItemsFollowTheSelectionAndThePlayhead() throws {
        var (timeline, clip) = try timeline(clipAt: 2)
        func state(at time: Double, _ owner: MarkerOwner, locked: Set<UUID> = []) -> TimelineMenuState {
            TimelineMenuState.make(
                timeline: timeline, selection: .init(clips: [], canDelete: false, markerOwners: [owner]),
                parkedAt: seconds(time), zoomFraction: 0, isFitted: true, locked: locked
            )
        }
        #expect(state(at: 1, .timeline).canMark && !state(at: 1, .clip(clip)).canMark)
        #expect(state(at: 3, .clip(clip)).canMark && !state(at: 3, .clip(clip), locked: [clip]).canMark)
        #expect(!state(at: 3, .timeline).hasNextMarker && !state(at: 3, .timeline).hasMarkerHere)

        timeline.markers = [TimelineMarker(time: seconds(3))]
        let on = state(at: 3, .timeline)
        #expect(on.hasMarkerHere && on.removesMarker && !on.hasNextMarker && !on.hasPreviousMarker)
        #expect(state(at: 3, .clip(clip)).hasMarkerHere && !state(at: 3, .clip(clip)).removesMarker)
        #expect(state(at: 1, .timeline).hasNextMarker && state(at: 5, .timeline).hasPreviousMarker)
    }

    /// Loop Playback is checked while the region is on, and offered with
    /// one or with room to make one; the Set items where they would change
    /// or make one; Remove with one.
    @Test func theLoopItemsFollowTheRegionAndThePlayhead() throws {
        let (timeline, _) = try timeline()
        let none = state(timeline, at: 5)
        #expect(none.canToggleLoop && !none.isLooping && !none.hasLoop)
        #expect(none.canSetLoopStart && none.canSetLoopEnd)
        // At the start, a region from the start to the playhead is nothing.
        #expect(!state(timeline, at: 0).canSetLoopEnd)

        let region = LoopRegion(start: seconds(2), end: seconds(6))
        let on = state(timeline, at: 2, loop: region)
        #expect(on.isLooping && on.hasLoop && on.canToggleLoop)
        // The start is at the playhead already.
        #expect(!on.canSetLoopStart && on.canSetLoopEnd)
        var off = region
        off.isOn = false
        #expect(!state(timeline, at: 2, loop: off).isLooping)

        // An empty timeline has nothing to loop.
        let empty = EditingProject.empty.timelines[0]
        #expect(!state(empty, at: 0).canToggleLoop)
    }

    @Test func aClipOpenInTheMotionDesignerIsOfferedNothing() throws {
        let (timeline, clip) = try timeline(clipAt: 2)
        let shown = state(timeline, clips: [clip], at: 5, locked: [clip])
        #expect(!shown.canNudgeEarlier && !shown.canNudgeLater)
        #expect(shown.enabledToggle == nil)
        #expect(!shown.canSplit && !shown.canSplitAll)
        // With nothing selected, a split at the playhead would cut it too.
        let unselected = state(timeline, at: 5, locked: [clip])
        #expect(!unselected.canSplit && !unselected.canSplitAll)
        // Away from it, the playhead items are as ever.
        let before = state(timeline, at: 1, locked: [clip])
        #expect(before.canGoBack && before.hasNextEdit)
        // With no time to go by, a split needs a clip that isn't locked.
        #expect(!state(timeline, at: nil, locked: [clip]).canSplit)
        // Unlocked, all of it comes back.
        let free = state(timeline, clips: [clip], at: 5)
        #expect(free.canSplit && free.enabledToggle != nil)
    }

    @Test func nothingSelectedOffersNoSelectionItems() throws {
        let (timeline, _) = try timeline()
        let shown = state(timeline, at: 5)
        #expect(!shown.canNudgeEarlier && !shown.canNudgeLater)
        #expect(shown.enabledToggle == nil)
        // A split with nothing selected cuts every clip there.
        #expect(shown.canSplit && shown.canSplitAll)
    }

    @Test func aSelectedClipOffersWhatActsOnIt() throws {
        let (timeline, clip) = try timeline(clipAt: 2)
        let shown = state(timeline, clips: [clip], at: 5)
        #expect(shown.canNudgeEarlier && shown.canNudgeLater)
        #expect(shown.enabledToggle == .turnOff(count: 1))
        #expect(shown.enabledToggle?.title == "Turn Clip Off")
    }

    @Test func aClipAtTheStartCantBeNudgedEarlier() throws {
        let (timeline, clip) = try timeline(clipAt: 0)
        let shown = state(timeline, clips: [clip])
        #expect(!shown.canNudgeEarlier)
        #expect(shown.canNudgeLater)
    }

    @Test func thePlayheadDecidesSteppingJumpingAndSplitting() throws {
        let (timeline, clip) = try timeline(clipAt: 2)
        let atStart = state(timeline, at: 0)
        #expect(!atStart.canGoBack && atStart.canGoForward)
        #expect(!atStart.hasPreviousEdit && atStart.hasNextEdit)
        #expect(!atStart.canSplit && !atStart.canSplitAll)
        let atEnd = state(timeline, clips: [clip], at: timeline.duration.seconds)
        #expect(atEnd.canGoBack && !atEnd.canGoForward)
        #expect(atEnd.hasPreviousEdit && !atEnd.hasNextEdit)
        // A selected clip the playhead isn't in isn't split.
        #expect(!atEnd.canSplit)
    }

    @Test func withNoTimeEveryPlayheadItemIsOffered() throws {
        let (timeline, _) = try timeline()
        let shown = state(timeline, at: nil)
        #expect(shown.canGoBack && shown.canGoForward && shown.hasPreviousEdit && shown.hasNextEdit && shown.canSplit)
    }

    @Test func zoomStopsAtItsLimits() throws {
        let (timeline, _) = try timeline()
        let fitted = state(timeline, zoom: 0, fitted: true)
        #expect(fitted.canZoomIn && !fitted.canZoomOut)
        let closest = state(timeline, zoom: 1, fitted: false)
        #expect(!closest.canZoomIn && closest.canZoomOut)
    }

    /// A pattern of one frame has no time to zoom to or nudge along.
    @Test func onePictureHasNoTimeToZoomOrNudge() throws {
        var project = EditingProject.empty
        let made = project.addNewPattern(like: project.rootTimelineID)
        let id = try #require(made)
        let added = project.addShapeLayer(.ellipse, to: id)
        let clip = try #require(added).clipID
        let shown = state(try #require(project.timeline(id: id)), clips: [clip], zoom: 0.5, fitted: false)
        #expect(!shown.canZoomIn && !shown.canZoomOut && !shown.canNudgeEarlier && !shown.canNudgeLater)
    }

    /// Sections picked are nudged as clips are, no earlier than the start.
    @Test func aPickedSectionIsNudgedWhereThereIsRoom() throws {
        var (timeline, _) = try timeline(clipAt: 2)
        let first = TimelineSection(name: "Intro", start: .zero, end: seconds(4))
        let last = TimelineSection(name: "Verse", start: seconds(6), end: seconds(8))
        timeline.sections = [first, last]
        func state(_ sections: Set<UUID>) -> TimelineMenuState {
            TimelineMenuState.make(
                timeline: timeline, selection: .init(clips: [], sections: sections, canDelete: true),
                parkedAt: .zero, zoomFraction: 0, isFitted: true, locked: []
            )
        }
        #expect(!state([]).canNudgeEarlier && !state([]).canNudgeLater)
        #expect(!state([first.id]).canNudgeEarlier && state([first.id]).canNudgeLater)
        #expect(state([last.id]).canNudgeEarlier && state([last.id]).canNudgeLater)
    }

    /// Add Freeze Frame: a clip of video at the playhead, from its first
    /// frame up to its end; the selected one when clips are selected; not
    /// one open in the motion designer.
    @Test func freezeFrameNeedsVideoAtThePlayhead() throws {
        let (timeline, clip) = try timeline(clipAt: 2)
        #expect(state(timeline, at: 2, freezable: [clip]).canFreezeFrame)
        #expect(state(timeline, at: 11.9, freezable: [clip]).canFreezeFrame)
        #expect(!state(timeline, at: 1, freezable: [clip]).canFreezeFrame)
        #expect(!state(timeline, at: 12, freezable: [clip]).canFreezeFrame)
        #expect(!state(timeline, at: 5).canFreezeFrame)
        // All that shows is kept, whatever is selected or open in a designer.
        #expect(state(timeline, clips: [UUID()], at: 5, freezable: [clip]).canFreezeFrame)
        #expect(state(timeline, at: 5, locked: [clip], freezable: [clip]).canFreezeFrame)
        #expect(state(timeline, at: nil, freezable: [clip]).canFreezeFrame)
    }
}
