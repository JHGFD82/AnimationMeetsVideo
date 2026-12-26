import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// The outer edge of an area's layers, as a drag goes past it: how far,
/// when it gives way, and how it is drawn letting go (`LayerEdge.swift`).
@MainActor
@Suite struct LayerEdgeTests {
    /// An area 300 high under its title bar, with 120 points of layers.
    private func edges(layersTop: CGFloat = 100, layersHeight: CGFloat = 120, rowHeight: CGFloat = 60) -> LayerEdges {
        LayerEdges(
            kind: .video, area: CGRect(x: 0, y: 100, width: 800, height: 300),
            layers: CGRect(x: 0, y: layersTop, width: 800, height: layersHeight), roomAbove: 40, rowHeight: rowHeight
        )
    }

    private func passed(_ edges: LayerEdges, y: CGFloat) -> LayerEnd? { edges.passed(by: CGPoint(x: 400, y: y))?.end }

    @Test func aPointerIsPastTheLayersBelowThemAndAboveThem() {
        let edges = edges()
        #expect(passed(edges, y: 150) == nil)
        #expect(passed(edges, y: 230) == .bottom)
        #expect(passed(edges, y: 95) == .top)
        // Off the area, and further above it than counts.
        #expect(passed(edges, y: 401) == nil)
        #expect(passed(edges, y: 50) == nil)
        #expect(edges.passed(by: CGPoint(x: 900, y: 230)) == nil)
    }

    /// Scrolled down, the area's title bar isn't next to its first layer.
    @Test func theTopEdgeIsOnlyThereScrolledToTheTop() {
        #expect(passed(edges(layersTop: 40), y: 95) == nil)
    }

    @Test func anEdgeGivesWayAfterHalfARowOrHalfTheRoomThereIs() throws {
        let roomy = try #require(edges().passed(by: CGPoint(x: 400, y: 230)))
        #expect(roomy.distance == 10 && roomy.give == 24)
        // 22 points are left under these.
        let tight = try #require(edges(layersHeight: 278).passed(by: CGPoint(x: 400, y: 380)))
        #expect(tight.give == 11)
        // With no layers there is no edge to hold.
        let empty = try #require(edges(layersHeight: 0).passed(by: CGPoint(x: 400, y: 101)))
        #expect(empty.give == 0)
    }

    /// With an area as tall as its layers, the title bar under it is below
    /// them too, and the layers move up for what opens there. Moved up,
    /// they are measured from where they lay.
    @Test func aFullAreaGoesOnUnderItselfAndItsLayersMoveUp() throws {
        var full = edges(layersHeight: 300)
        #expect(passed(full, y: 410) == nil)
        let past = try #require(full.passed(by: CGPoint(x: 400, y: 410), roomBelow: 18))
        #expect(past.end == .bottom && past.distance == 10 && past.give == 8)
        #expect(full.passed(by: CGPoint(x: 400, y: 419), roomBelow: 18) == nil)
        // Not while more layers are scrolled out of sight below.
        #expect(edges(layersHeight: 400).passed(by: CGPoint(x: 400, y: 410), roomBelow: 18) == nil)

        let place = NewLayerPlace(kind: .video, end: .bottom)
        let open = LayerEdgePull(place: place, distance: past.distance, give: past.give, room: full.room, givesWay: true)
        #expect(open.lift(rowHeight: 60) == 60)
        #expect(LayerEdgePull(place: place, distance: 30, give: 24, room: 45, givesWay: true).lift(rowHeight: 60) == 15)
        #expect(LayerEdgePull(place: place, distance: 30, give: 24, room: 200, givesWay: true).lift(rowHeight: 60) == 0)

        full.layers.origin.y -= 60
        full.lifted = 60
        let still = try #require(full.passed(by: CGPoint(x: 400, y: 410), roomBelow: 18))
        #expect(still.distance == 10 && full.room == 0)
        // The clip is drawn on the new row, in from the area's end.
        #expect(full.newRowOffset(at: .bottom, from: CGRect(x: 0, y: 280, width: 800, height: 60), in: .video) == 60)
        #expect(full.newRowOffset(at: .bottom, from: CGRect(x: 0, y: 500, width: 800, height: 60), in: .sound) == -160)
    }

    @Test func anEdgeStretchesLessAndLessUntilItGives() {
        let place = NewLayerPlace(kind: .video, end: .bottom)
        let near = LayerEdgePull(place: place, distance: 6, give: 24, givesWay: true)
        let far = LayerEdgePull(place: place, distance: 23, give: 24, givesWay: true)
        #expect(near.stretch > 0 && near.stretch < 6)
        #expect(far.stretch > near.stretch && far.stretch < LayerEdgePull.reach)
        #expect(!near.isOpen && !far.isOpen)
        #expect(LayerEdgePull(place: place, distance: 24, give: 24, givesWay: true).isOpen)
        // One that would gain nothing holds however far it is pulled.
        #expect(!LayerEdgePull(place: place, distance: 200, give: 24, givesWay: false).isOpen)
    }

    @Test func lettingGoSpringsShutAndMakingTheLayerDoesNot() {
        let model = LayerEdgeModel()
        let place = NewLayerPlace(kind: .video)
        model.show(LayerEdgePull(place: place, distance: 5, give: 9, givesWay: true))
        #expect(model.motion == .follows)
        #expect(model.parting(of: .video, rowHeight: 58) > 0 && model.parting(of: .sound, rowHeight: 58) == 0)
        model.show(LayerEdgePull(place: place, distance: 12, give: 9, givesWay: true))
        #expect(model.motion == .opens && model.parting(of: .video, rowHeight: 58) == 58)
        model.show(nil)
        #expect(model.motion == .springsShut && model.parting(of: .video, rowHeight: 58) == 0)

        model.show(LayerEdgePull(open: place))
        model.show(nil)
        model.layerWasMade()
        #expect(model.motion == .follows && model.pull == nil)
    }

    /// The bounce is Core Animation's: a spring from where the edge was to
    /// where it belongs, and none when it isn't asked for.
    @Test func theEdgeSpringsShutInCoreAnimation() throws {
        let view = LayerEdgeBand.BandView(frame: CGRect(x: 0, y: 0, width: 400, height: 58))
        view.layoutSubtreeIfNeeded()
        view.show(extent: 10, isOpen: false, tone: .systemBlue, springs: false)
        #expect(view.edge.animation(forKey: LayerEdgeBand.BandView.springKey) == nil)
        #expect(view.edge.position.y == 9 && view.edge.opacity == 1)

        view.show(extent: 0, isOpen: false, tone: .systemBlue, springs: true)
        let spring = try #require(view.edge.animation(forKey: LayerEdgeBand.BandView.springKey) as? CASpringAnimation)
        #expect(spring.fromValue as? CGFloat == 9 && spring.toValue as? CGFloat == -1)
        // Underdamped: it goes past, and comes back.
        #expect(spring.damping < 2 * (spring.stiffness * spring.mass).squareRoot())
        #expect(view.edge.opacity == 0)
    }

    // MARK: From the keyboard

    /// Applies moves to its project at once, as the editor's host does.
    private final class Host: TimelineHost {
        var project: EditingProject
        init(_ project: EditingProject) { self.project = project }

        func dispatch(_ action: TimelineAction) {
            switch action {
            case .moveClip(let layer, let clip, let target, let start):
                project.moveClip(clip, in: project.rootTimelineID, layer: layer, onto: target, to: start)
            case .moveClipToNewLayer(let layer, let clip, let place, let start):
                project.moveClipToNewLayer(clip, in: project.rootTimelineID, layer: layer, kind: place.kind, end: place.end, at: start)
            case .editProject(let edit): edit(&project)
            default: break
            }
        }
        func dropScenes(_ payloads: [MediaDragPayload], onLayer: UUID?, at: CMTime, newLayer: NewLayerPlace?) -> Bool { false }
        func dropFiles(_ urls: [URL], onLayer: UUID?, at: CMTime, newLayer: NewLayerPlace?) {}
        func sceneTracks() -> [UUID: ChangeScoreTrack] { [:] }
        func readProject() -> EditingProject { project }
    }

    private func timelineView(_ host: Host) -> AnimationMeetsVideo.TimelineView {
        let playback = PlaybackModel()
        return AnimationMeetsVideo.TimelineView(
            project: host.project, timeline: host.project.timelines[0], timelineID: host.project.rootTimelineID, selection: nil,
            beatTracks: [:], beatClicks: playback.beatClicks, playback: playback, playhead: PlayheadState(), host: host,
            showsEffectsLibrary: .constant(false), showsSidePanel: .constant(true), showsEffects: false,
            showsMeter: .constant(false), effectsState: EffectsPanelState()
        )
    }

    /// ⌥↓ and ⌥↑ past the last layer make one, as a drag past it does, and
    /// stop when the clip is alone on it.
    @Test func movingPastTheLastLayerMakesOneOnce() {
        let host = Host(.twoLayers)
        let layers = host.project.timelines[0].layers.map(\.id)
        let clip = host.project.timelines[0].layers[1].clips[0].id
        let view = timelineView(host)

        view.moveAcrossLayers([clip], by: 1)
        #expect(host.project.timelines[0].layers.count == 3)
        #expect(Array(host.project.timelines[0].layers.map(\.id).prefix(2)) == layers)
        #expect(host.project.timelines[0].layers.last?.clips.map(\.id) == [clip])
        view.moveAcrossLayers([clip], by: 1)
        #expect(host.project.timelines[0].layers.count == 3)
    }
}

extension EditingProject {
    /// Two video layers, each with a clip over the first two seconds and
    /// another from the fourth to the sixth.
    static var twoLayers: EditingProject {
        func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }
        var project = EditingProject.empty
        let media = MediaClip(
            name: "Shot", kind: .video, url: nil, duration: seconds(10), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        project.addMedia(media)
        func layer() -> TimelineLayer {
            TimelineLayer(kind: .video, clips: [0, 4].map {
                TimelineClip(source: .media(media.id), startOffset: seconds($0), trimStart: .zero, trimEnd: seconds(2))
            })
        }
        project.timelines[0].layers = [layer(), layer()]
        return project
    }
}

extension EventSuites {
/// Clips dragged past the first and last layers of the timeline as the
/// editor has it (run with `UI_EVENTS=1`).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct LayerEdgeDragTests {
    private struct Surface: View {
        @Bindable var state: ProjectState
        @State private var selection: TimelineSelection?
        @State private var playback = PlaybackModel()
        @State private var analysis = AssetAnalysis()
        @State private var renderer = RenderScheduler()
        @State private var imports = MediaImports()
        @State private var beatMatch = BeatMatchController()
        @State private var motionDesign = MotionDesignController()
        @State private var skim = BrowserSkim()
        @State private var sceneSplitter = SceneSplitter()
        @State private var usesFinder = UsesFinder()

        var body: some View {
            TimelineEditorSurface(
                project: $state.value, timelineID: state.value.rootTimelineID, selection: $selection,
                playback: playback, analysis: analysis
            )
            .environment(state)
            .environment(renderer).environment(imports).environment(beatMatch).environment(motionDesign)
            .environment(skim).environment(sceneSplitter).environment(usesFinder)
        }
    }

    /// The timeline shown, and where the edges of its video layers are.
    @MainActor
    private final class Stage {
        let state: ProjectState
        let harness: EventHarness

        init(_ project: EditingProject = .twoLayers, timelineHeight: Double = 620) async throws {
            state = ProjectState(project)
            // Room below the layers, or by default an area one layer tall.
            let defaults = try #require(UserDefaults(suiteName: "amv-layer-edge"))
            defaults.set(timelineHeight, forKey: Preferences.timelineHeight)
            harness = EventHarness(
                Surface(state: state).defaultAppStorage(defaults), size: CGSize(width: 1200, height: 1000), hearsScrolledTaps: true
            )
            try await waitUntil("the timeline's edges to be laid out") { self.bands.count == 6 }
            try await harness.settle(600)
        }

        var layers: [TimelineLayer] { state.value.timelines[0].layers }

        /// Each area's top and bottom edges, down the window.
        private var bands: [LayerEdgeBand.BandView] {
            func all(in view: NSView) -> [LayerEdgeBand.BandView] {
                ((view as? LayerEdgeBand.BandView).map { [$0] } ?? []) + view.subviews.flatMap { all(in: $0) }
            }
            return harness.window.contentView.map { all(in: $0) }?.sorted { y($0) < y($1) } ?? []
        }

        /// The top of a view, down from the window's.
        private func y(_ view: NSView) -> CGFloat {
            (harness.window.contentView?.bounds.height ?? 0) - view.convert(view.bounds, to: nil).maxY
        }

        var top: LayerEdgeBand.BandView { bands[0] }
        var bottom: LayerEdgeBand.BandView { bands[1] }
        var topY: CGFloat { y(top) }
        var bottomY: CGFloat { y(bottom) }
        var rowHeight: CGFloat { (bottomY - topY) / 2 }

        /// Over the first clip of a layer, past the names.
        func clip(onLayer index: Int) -> CGPoint { CGPoint(x: 230, y: topY + rowHeight * (CGFloat(index) + 0.5)) }

        func picture(_ name: String) throws {
            guard let content = harness.window.contentView else { return }
            try SnapshotSupport.capture(content, name)
        }
    }

    @Test func aClipDroppedBelowTheLayersGetsOneAtTheBottom() async throws {
        let stage = try await Stage()
        let before = stage.layers
        let to = CGPoint(x: 230, y: stage.bottomY + 40)
        try stage.picture("timeline-layers")
        try await stage.harness.press(at: stage.clip(onLayer: 0), dragTo: to)
        try await waitUntil("the edge to give way") { stage.bottom.extent == stage.bottom.bounds.height }
        try await stage.harness.settle(400)
        try stage.picture("timeline-new-layer-below")
        stage.harness.mouse(.leftMouseUp, at: to)
        try await waitUntil("the new layer") { stage.layers.count == 3 }
        #expect(stage.layers.prefix(2).map(\.id) == before.map(\.id))
        #expect(stage.layers[2].clips.map(\.id) == [before[0].clips[0].id])
        #expect(stage.layers[2].clips.first?.startOffset == .zero)
        try await waitUntil("the edge to be gone") { stage.bottom.extent == 0 }
    }

    /// The timeline at the height it starts with, where the Video area is
    /// one layer tall: the title bar under it takes the clip, and the layer
    /// moves up to show the new one.
    @Test func aClipDroppedUnderAFullAreaGetsALayerToo() async throws {
        var project = EditingProject.twoLayers
        project.timelines[0].layers.removeLast()
        let stage = try await Stage(project, timelineHeight: 280)
        let before = stage.layers
        let to = CGPoint(x: 230, y: stage.bottomY + 13)
        try await stage.harness.press(at: CGPoint(x: 230, y: stage.topY + 28), dragTo: to)
        try await waitUntil("the edge to give way") { stage.bottom.extent == stage.bottom.bounds.height }
        try await stage.harness.settle(400)
        try stage.picture("timeline-new-layer-full")
        stage.harness.mouse(.leftMouseUp, at: to)
        try await waitUntil("the new layer") { stage.layers.count == 2 }
        #expect(stage.layers[0].id == before[0].id)
        #expect(stage.layers[1].clips.map(\.id) == [before[0].clips[0].id])
    }

    @Test func aClipDroppedAboveTheLayersGetsOneAtTheTop() async throws {
        let stage = try await Stage()
        let before = stage.layers
        let to = CGPoint(x: 230, y: stage.topY - 14)
        try await stage.harness.press(at: stage.clip(onLayer: 1), dragTo: to)
        try await waitUntil("the edge to give way") { stage.top.extent == stage.top.bounds.height }
        try await stage.harness.settle(400)
        try stage.picture("timeline-new-layer-above")
        stage.harness.mouse(.leftMouseUp, at: to)
        try await waitUntil("the new layer") { stage.layers.count == 3 }
        #expect(stage.layers.suffix(2).map(\.id) == before.map(\.id))
        #expect(stage.layers[0].clips.map(\.id) == [before[1].clips[0].id])
    }

    /// Let go while the edge still holds, or brought back over the layers,
    /// the clip makes none and the edge springs shut.
    @Test func aClipLetGoBeforeTheEdgeGivesMakesNoLayer() async throws {
        let stage = try await Stage()
        let before = stage.state.value.timelines[0].layers
        let from = stage.clip(onLayer: 1)
        let held = CGPoint(x: from.x, y: stage.bottomY + 7)
        try await stage.harness.press(at: from, dragTo: held)
        try await waitUntil("the edge to stretch") { stage.bottom.extent > 0 }
        #expect(stage.bottom.extent < LayerEdgePull.reach)
        try stage.picture("timeline-edge-held")
        stage.harness.mouse(.leftMouseUp, at: held)
        try await waitUntil("the edge to spring shut") { stage.bottom.extent == 0 }
        #expect(stage.layers == before)

        // Far past it and back again.
        try await stage.harness.settle(600)
        try await stage.harness.press(at: from, dragTo: CGPoint(x: from.x, y: stage.bottomY + 40))
        try await waitUntil("the edge to give way") { stage.bottom.extent == stage.bottom.bounds.height }
        for y in stride(from: stage.bottomY + 40, through: from.y, by: -10) {
            stage.harness.mouse(.leftMouseDragged, at: CGPoint(x: from.x, y: y))
            try await stage.harness.settle(30)
        }
        stage.harness.mouse(.leftMouseDragged, at: from)
        try await waitUntil("the edge to spring shut again") { stage.bottom.extent == 0 }
        stage.harness.mouse(.leftMouseUp, at: from)
        try await stage.harness.settle(400)
        #expect(stage.layers == before)
    }

    /// Alone on the last layer, a clip has nothing to gain from another.
    @Test func theEdgeHoldsForAClipAloneOnItsLayer() async throws {
        var project = EditingProject.twoLayers
        project.timelines[0].layers[1].clips.removeLast()
        let stage = try await Stage(project)
        let to = CGPoint(x: 230, y: stage.bottomY + 60)
        try await stage.harness.press(at: stage.clip(onLayer: 1), dragTo: to)
        try await waitUntil("the edge to stretch") { stage.bottom.extent > 0 }
        #expect(stage.bottom.extent < LayerEdgePull.reach)
        stage.harness.mouse(.leftMouseUp, at: to)
        try await waitUntil("the edge to spring shut") { stage.bottom.extent == 0 }
        #expect(stage.layers.count == 2)
    }
}
}
