import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Where clips are in the window, for moves to and from them.
struct ClipPlaceTests {
    private let tracks = CGRect(x: 100, y: 200, width: 500, height: 120)

    @Test func aClipInViewIsLandedOnWhereItShows() {
        let inside = ClipPlace(frame: CGRect(x: 150, y: 220, width: 80, height: 40), tracks: tracks)
        #expect(inside.shown == inside.frame)
        #expect(inside.landing == inside.frame)
        let partly = ClipPlace(frame: CGRect(x: 50, y: 220, width: 80, height: 40), tracks: tracks)
        #expect(partly.landing == CGRect(x: 100, y: 220, width: 30, height: 40))
    }

    @Test func aClipOutOfViewIsLandedOnAtTheSideItIsOn() {
        let right = ClipPlace(frame: CGRect(x: 900, y: 220, width: 80, height: 40), tracks: tracks)
        #expect(right.shown == nil)
        #expect(right.landing == CGRect(x: 576, y: 220, width: 24, height: 40))
        let left = ClipPlace(frame: CGRect(x: -300, y: 220, width: 80, height: 40), tracks: tracks)
        #expect(left.landing == CGRect(x: 100, y: 220, width: 24, height: 40))
        let below = ClipPlace(frame: CGRect(x: 150, y: 500, width: 80, height: 40), tracks: tracks)
        #expect(below.landing == CGRect(x: 150, y: 280, width: 24, height: 40))
    }

    @Test func aClipIsFoundByItsRowAndTheZoom() {
        func seconds(_ value: Int64) -> CMTime { CMTime(value: value, timescale: 1) }
        let clip = TimelineClip(source: .media(UUID()), startOffset: seconds(2), trimStart: .zero, trimEnd: seconds(3))
        let layer = TimelineLayer(customName: nil, kind: .video, clips: [clip])
        var timeline = EditingProject.empty.timelines[0]
        timeline.layers = [layer]
        let store = TimelineGeometryStore()
        #expect(store.place(ofClip: clip.id, in: timeline, pixelsPerSecond: 10) == nil)
        store.areasFrame = CGRect(x: 0, y: 200, width: 600, height: 120)
        store.namesColumnWidth = 100
        store.areas[.video] = CGRect(x: 0, y: 200, width: 600, height: 120)
        // Scrolled 20 points along.
        store.layerRows[layer.id] = CGRect(x: 80, y: 210, width: 1000, height: 40)
        let place = store.place(ofClip: clip.id, in: timeline, pixelsPerSecond: 10)
        #expect(place == ClipPlace(frame: CGRect(x: 100, y: 210, width: 30, height: 40), tracks: tracks))
        #expect(store.place(ofClip: UUID(), in: timeline, pixelsPerSecond: 10) == nil)
    }

    /// A clip on its way is headed for before the timeline has it.
    @Test func aClipAboutToBeAddedIsPlacedOnItsLayerOrUnderTheOthers() {
        let store = TimelineGeometryStore()
        let layer = UUID()
        #expect(store.place(at: 50, onLayer: layer, of: .video) == nil)
        store.areasFrame = CGRect(x: 0, y: 200, width: 600, height: 120)
        store.namesColumnWidth = 100
        store.areas[.video] = CGRect(x: 0, y: 200, width: 600, height: 120)
        // Scrolled 20 points along, which `x` has counted already.
        store.layerRows[layer] = CGRect(x: 80, y: 260, width: 1000, height: 40)
        let on = store.place(at: 50, onLayer: layer, of: .video)
        #expect(on == ClipPlace(frame: CGRect(x: 150, y: 260, width: 96, height: 40), tracks: tracks))
        let under = store.place(at: 50, onLayer: nil, of: .video)
        #expect(under == ClipPlace(frame: CGRect(x: 150, y: 266, width: 96, height: 54), tracks: tracks))
        #expect(store.place(at: 50, onLayer: nil, of: .sound) == nil)
    }
}
