import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// Where in the timeline a click lets go of what is selected
/// (`TimelineGeometryStore.emptySpace`).
@Suite struct TimelineEmptySpaceTests {
    private static func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }

    private static func clip(_ start: Double, _ length: Double) -> TimelineClip {
        TimelineClip(source: .media(UUID()), startOffset: seconds(start), trimStart: .zero, trimEnd: seconds(length))
    }

    /// Names 150 wide; a sections' lane from 40 to 60 with a section from 2 s
    /// to 4 s; a title bar from 60 to 80; then the video area to 400 with two
    /// layers, each a row of 50 over a lane of 30. Clips from 1 s to 3 s on
    /// the first and from 5 s on the second. 100 points a second, scrolled
    /// by 100.
    private let store = TimelineGeometryStore()
    private var timeline = EditingProject.empty.timelines[0]
    private let viewport = TimelineViewport(
        durationSeconds: 100, frameRate: 24, width: 850, requestedPixelsPerSecond: 100, requestedScrollX: 100
    )

    init() {
        let first = TimelineLayer(kind: .video, clips: [Self.clip(1, 2)])
        let second = TimelineLayer(kind: .video, clips: [Self.clip(5, 2)])
        timeline.layers = [first, second]
        timeline.sections = [TimelineSection(name: "One", start: Self.seconds(2), end: Self.seconds(4))]
        store.areasFrame = CGRect(x: 0, y: 60, width: 1000, height: 340)
        store.namesColumnWidth = 150
        store.sectionLane = CGRect(x: 150, y: 40, width: 850, height: 20)
        store.areas[.video] = CGRect(x: 0, y: 80, width: 1000, height: 320)
        store.layers[.video] = CGRect(x: 0, y: 80, width: 1000, height: 160)
        store.layerRows[first.id] = CGRect(x: 50, y: 80, width: 10_500, height: 50)
        store.layerRows[second.id] = CGRect(x: 50, y: 160, width: 10_500, height: 50)
    }

    private func space(_ x: CGFloat, _ y: CGFloat) -> TimelineGeometryStore.EmptySpace? {
        store.emptySpace(at: CGPoint(x: x, y: y), of: timeline, viewport: viewport)
    }

    @Test func betweenClipsAndUnderTheLayersIsTheTracks() {
        // The first layer's clip is from 150 to 350.
        #expect(space(250, 100) == nil)
        #expect(space(500, 100) == .tracks)
        #expect(space(500, 180) == .tracks)
        #expect(space(600, 180) == nil)
        #expect(space(250, 300) == .tracks)
    }

    @Test func aLaneIsEmptyWhereItsLayerHasNoClip() {
        #expect(space(250, 145) == nil)
        #expect(space(500, 145) == .besideTracks)
        // The last layer's too, which isn't yet the space under them.
        #expect(space(600, 225) == nil)
        #expect(space(250, 225) == .besideTracks)
        // Half a keyframe past the clip's end is still its own.
        #expect(space(354, 145) == nil)
    }

    @Test func titleBarsAndBetweenSectionsAreBesideTheTracks() {
        #expect(space(500, 70) == .besideTracks)
        // The section is from 250 to 450.
        #expect(space(300, 50) == nil)
        #expect(space(600, 50) == .besideTracks)
    }

    @Test func theNamesAndEverythingOutsideAreNot() {
        #expect(space(100, 100) == nil)
        #expect(space(500, 20) == nil)
        #expect(space(500, 450) == nil)
    }
}
