import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// How the panels that make new objects follow the timeline (`NewObjects`).
@MainActor
struct NewObjectsTests {
    @Test func aBarUnderFiftyPointsIsTooShort() {
        let objects = NewObjects()
        #expect(objects.leastSeconds == 0)
        objects.pixelsPerSecond = { 100 }
        #expect(objects.leastSeconds == 0.5)
        objects.pixelsPerSecond = { 10 }
        #expect(objects.leastSeconds == 5)
    }

    @Test func onlyANewLayerIsScrolledTo() {
        let objects = NewObjects(), layer = UUID()
        objects.show(.init(layerID: layer, clipID: UUID(), isOnNewLayer: false))
        #expect(objects.toShow == nil)
        objects.show(.init(layerID: layer, clipID: UUID(), isOnNewLayer: true))
        #expect(objects.toShow?.layerID == layer)
    }

    /// Dropped on a layer with room, media goes there; with none, on a new
    /// one, which the timeline scrolls to.
    @Test func mediaDroppedWhereItDoesntFitShowsItsNewLayer() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let still = MediaClip(
            name: "still.png", kind: .image, url: URL(fileURLWithPath: "/still.png"), duration: CMTime(value: 2, timescale: 1),
            frameRate: 0, colorSpace: .rec709, codecName: "PNG"
        )
        project.addMedia(still)
        let piece = MediaPiece(assetID: still.id, start: .zero, end: still.duration)
        let placed = project.addPieces([piece], intoTimeline: main)
        let layer = try #require(placed).layerID
        let objects = NewObjects()
        var selection: TimelineSelection?
        let drops = TimelineDrops(
            project: Binding(get: { project }, set: { project = $0 }), timelineID: main,
            selection: Binding(get: { selection }, set: { selection = $0 }), mutesSound: false, isShown: { true },
            packageURL: nil, imports: nil, newObjects: objects, onError: { _ in }
        )
        #expect(drops.place([piece], onLayer: layer, at: CMTime(value: 5, timescale: 1), newLayer: nil))
        #expect(selection?.layerID == layer && objects.toShow == nil)
        #expect(drops.place([piece], onLayer: nil, at: .zero, newLayer: nil))
        let top = try #require(project.timelines[0].layers.first)
        #expect(top.id != layer && selection?.layerID == top.id)
        #expect(objects.toShow?.layerID == top.id && objects.toShow?.isLit == true)
    }

    /// Clips added at the playhead are scrolled to on any layer, which is
    /// lit up only if it was made for them.
    @Test func aLayerClipsAreAddedOnIsLitOnlyIfNew() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        project.addShapeLayer(.rectangle, to: main)
        let before = try #require(project.timeline(id: main)), old = try #require(before.layers.first).id
        let objects = NewObjects()
        objects.show(layerAddedTo: old, newTo: before)
        #expect(objects.toShow?.layerID == old && objects.toShow?.isLit == false && objects.toShow?.glides == false)
        let made = UUID()
        objects.show(layerAddedTo: made, newTo: before)
        #expect(objects.toShow?.layerID == made && objects.toShow?.isLit == true && objects.toShow?.glides == false)
    }

    @Test func aRowIsOutOfViewOnceLessThanHalfOfItShows() {
        let window = AreaWindow(top: 100, height: 120)
        #expect(window.end(hiding: 0, height: 56) == .top)
        #expect(window.end(hiding: 60, height: 56) == .top)
        #expect(window.end(hiding: 80, height: 56) == nil)
        #expect(window.end(hiding: 180, height: 56) == nil)
        #expect(window.end(hiding: 200, height: 56) == .bottom)
        // Taller than the area, and filling it.
        #expect(window.end(hiding: 50, height: 400) == nil)
        #expect(AreaWindow(top: 0, height: 0).end(hiding: 0, height: 56) == nil)
    }

    @Test func anAreaScrollsNoFartherThanItTakes() {
        func offset(_ top: CGFloat, _ bottom: CGFloat, from offset: CGFloat) -> CGFloat {
            EdgeAutoScroll.offset(showing: top...bottom, in: 100, from: offset)
        }
        #expect(offset(40, 90, from: 20) == 20)
        #expect(offset(200, 250, from: 20) == 150)
        #expect(offset(10, 60, from: 20) == 10)
        // Taller than there is room for, its top is shown.
        #expect(offset(200, 350, from: 20) == 200)
        #expect(offset(200, 350, from: 260) == 200)
    }
}

extension EventSuites {
/// The timeline scrolling to a new object's layer. Run with `UI_EVENTS=1`.
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct NewObjectLayerEventTests {
    @MainActor @Observable
    final class Shown {
        var selection: TimelineSelection?
        @ObservationIgnored var objects: NewObjects?
    }

    /// Where the browser is, to reach what it is given.
    private struct Library: View {
        let shown: Shown
        @Environment(NewObjects.self) private var objects: NewObjects?

        var body: some View {
            Color.clear.onAppear { shown.objects = objects }
        }
    }

    private struct Host: View {
        @Bindable var state: ProjectState
        @Bindable var shown: Shown
        let history: ProjectHistory
        @State private var playback = PlaybackModel()
        @State private var renderer = RenderScheduler()
        @State private var imports = MediaImports()
        @State private var beatMatch = BeatMatchController()
        @State private var motionDesign = MotionDesignController()
        @State private var skim = BrowserSkim()
        @State private var sceneSplitter = SceneSplitter()
        @State private var usesFinder = UsesFinder()

        var body: some View {
            TimelineEditorSurface(
                stored: $state.value, timelineID: state.value.rootTimelineID, selectTimeline: { _ in }, selection: $shown.selection,
                playback: playback, analysis: AssetAnalysis()
            ) { Library(shown: shown) }
            .environment(state)
            .environment(\.projectHistory, history)
            .environment(renderer).environment(imports).environment(beatMatch).environment(motionDesign)
            .environment(skim).environment(sceneSplitter).environment(usesFinder)
        }
    }

    @Test func theTimelineScrollsToItsLayer() async throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        for _ in 0..<20 { project.addShapeLayer(.rectangle, to: main) }
        let state = ProjectState(project), shown = Shown()
        let history = ProjectHistory(project: project)
        history.current = { state.value }
        history.restore = { state.value = $0 }
        // Preferences of its own: a benchmark stopped partway leaves its
        // layout in the tests', whose video area was shorter than a layer.
        let defaults = try #require(UserDefaults(suiteName: "amv-new-object-layer"))
        defaults.removePersistentDomain(forName: "amv-new-object-layer")
        let harness = EventHarness(
            Host(state: state, shown: shown, history: history).defaultAppStorage(defaults), size: CGSize(width: 1300, height: 900)
        )
        try await harness.settle(500)
        let objects = try #require(shown.objects)
        // The timeline said how it is zoomed.
        #expect(objects.leastSeconds > 0)

        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let root = try #require(harness.window.contentView)
        func room(_ scroll: NSScrollView) -> CGFloat { (scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.height }
        // The area of twenty layers is what has the most to scroll.
        let area = try #require(all(root).compactMap { $0 as? NSScrollView }.max { room($0) < room($1) })
        #expect(room(area) > 100)
        area.contentView.scroll(to: CGPoint(x: 0, y: room(area)))
        area.reflectScrolledClipView(area.contentView)
        try await harness.settle(300)
        let down = area.contentView.bounds.minY
        #expect(down > 100)

        let added = state.value.addNewObject(.text, to: main, from: .zero, beside: nil, leastSeconds: objects.leastSeconds)
        let made = try #require(added)
        #expect(made.isOnNewLayer)
        objects.show(made)
        try await waitUntil("the area to scroll up to the top layer, from \(down)") { area.contentView.bounds.minY < 20 }

        // Down again, and a layer made for media: scrolled to, and lit up.
        area.contentView.scroll(to: CGPoint(x: 0, y: room(area)))
        area.reflectScrolledClipView(area.contentView)
        try await harness.settle(300)
        #expect(area.contentView.bounds.minY > 100)
        let before = state.value.timeline(id: main)
        let another = state.value.addShapeLayer(.star, to: main)
        objects.showMediaLayer(try #require(another).layerID, newTo: before)
        try await waitUntil("the area to scroll up to the media's layer") { area.contentView.bounds.minY < 20 }
        harness.keepPicture("timeline-media-layer-lit")

        // And down to one at the bottom, where clips are added.
        let bottom = try #require(state.value.timelines[0].layers.last).id
        objects.show(layerAddedTo: bottom)
        try await waitUntil("the area to scroll down to the bottom layer") { area.contentView.bounds.minY > down - 20 }
    }
}
}
