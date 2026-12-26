import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// The cell's and the Offset's handles over the viewer's picture in the
/// Pattern Designer, dragged and nudged with real events (see
/// `EventHarness`; run with `UI_EVENTS=1`).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct PatternCanvasInteractionTests {
    private static let well = CGSize(width: 1032, height: 612)

    /// A pattern open in the designer with nothing selected: a solid of 200
    /// by 100 pixels, larger than which its cell is.
    @MainActor
    private final class Rig {
        let state: ProjectState
        let pattern: UUID
        let design = PatternDesignController()
        let playback = PlaybackModel(), playhead = PlayheadState(), effects = EffectsPanelState()
        let canvas = ViewerCanvasState(), framing = ViewerFraming()
        let frameSize: CGSize
        var selection: TimelineSelection?

        /// With `path`, that instead of the solid, in a Kaleidoscope, picked.
        init(follows: Bool = false, path: Effect? = nil) {
            let (project, id) = PatternMeasuringTests.project(
                [[path ?? PatternFixture.solid(CGSize(width: 200, height: 100))]], layout: path == nil ? .grid : .kaleidoscope
            ) { setup in
                setup.cell.setNumbers(.cellSize, [300, 200], at: .zero)
                if follows { setup.cell.changeControl(.cellFollowsArt) { $0.choice = OnOff.on.rawValue } }
            }
            pattern = id
            if let path, let layer = project.timeline(id: id)?.layers.first {
                selection = TimelineSelection(timelineID: id, layerID: layer.id, timelineClipID: layer.clips[0].id)
                effects.select(effect: path.id)
            }
            frameSize = project.timelines[0].frameSize
            let state = ProjectState(project), history = ProjectHistory(project: project)
            self.state = state
            history.current = { state.value }
            design.connect(PatternDesignController.Editor(
                project: LiveProject(read: { state.value }, write: { state.value = $0 }), projectState: nil, windowID: nil, history: history,
                shownTimeline: { project.rootTimelineID }, show: { _ in }, stopPlaying: {}
            ))
            design.open(id)
        }

        var now: ResolvedPattern? { state.value.timeline(id: pattern)?.pattern?.resolved(at: .zero) }
        var view: some View { Host(rig: self).environment(state) }

        func place(_ x: Double, _ y: Double) -> CGPoint {
            ViewerMapping(frameSize: frameSize, wellSize: PatternCanvasInteractionTests.well)
                .toView(CGPoint(x: frameSize.width / 2 + x, y: frameSize.height / 2 + y))
        }
    }

    private struct Host: View {
        let rig: Rig

        var body: some View {
            let project = rig.state.value
            ViewerCanvas(
                framing: rig.framing, frameSize: rig.frameSize, playback: rig.playback,
                handles: ViewerHandlesSource(
                    project: Binding(get: { project }, set: { rig.state.value = $0 }), timelineID: rig.pattern, selection: rig.selection,
                    effectsState: rig.effects, playhead: rig.playhead, state: rig.canvas, designing: ViewerDesigning(pattern: rig.design)
                )
            )
        }
    }

    private func withRig(follows: Bool = false, snapping: Bool = false, path: Effect? = nil, _ body: (Rig, EventHarness) async throws -> Void) async throws {
        let keys = [Preferences.viewerHandles: true, Preferences.snapping: snapping]
        let remembered = keys.map { ($0.key, UserDefaults.standard.object(forKey: $0.key)) }
        for (key, value) in keys { UserDefaults.standard.set(value, forKey: key) }
        defer { for (key, value) in remembered { UserDefaults.standard.set(value, forKey: key) } }
        let rig = Rig(follows: follows, path: path)
        defer { rig.design.done() }
        let harness = EventHarness(rig.view, size: Self.well)
        try await harness.settle(400)
        try await body(rig, harness)
    }

    private func drag(_ harness: EventHarness, from: CGPoint, to: CGPoint) async throws {
        try await harness.press(at: from, dragTo: to)
        harness.mouse(.leftMouseUp, at: to)
        try await harness.settle(300)
    }

    @Test func aCornerASideAndTheInsideAreDragged() async throws {
        try await withRig { rig, harness in
            try await drag(harness, from: rig.place(150, 100), to: rig.place(170, 130))
            let grown = try #require(rig.now)
            #expect(abs(grown.cell.width - 340) <= 2 && abs(grown.cell.height - 260) <= 2)
            try await drag(harness, from: rig.place(-grown.cell.width / 2, 0), to: rig.place(-grown.cell.width / 2 + 40, 0))
            let narrowed = try #require(rig.now)
            #expect(abs(narrowed.cell.width - 260) <= 3 && narrowed.cell.height == grown.cell.height)
            try await drag(harness, from: rig.place(40, 40), to: rig.place(60, 30))
            let moved = try #require(rig.now)
            #expect(abs(moved.center.x - 20) <= 1 && abs(moved.center.y + 10) <= 1 && moved.cell == narrowed.cell)
        }
    }

    /// The open ripple's handles, over the finished pattern.
    @Test func aRipplesPointAndLengthAreDragged() async throws {
        try await withRig { rig, harness in
            let added = rig.state.value.addRipple(.swell, toPattern: rig.pattern), id = try #require(added)
            rig.state.value.editPattern(rig.pattern) { setup in setup.changeEffect(id) { $0.setNumbers(.rippleLength, [400], at: .zero) } }
            let cell = rig.now?.cell
            // At rest first; the badge's button, right of the middle, shows it.
            rig.design.openRipple = id
            try await harness.settle(300)
            #expect(!rig.design.seesRipple)
            try await harness.click(at: CGPoint(x: Self.well.width / 2 + 62, y: 22))
            try await harness.settle(300)
            #expect(rig.design.seesRipple)
            @MainActor func ripple() -> PatternRipple? {
                rig.state.value.timeline(id: rig.pattern)?.pattern?.ripples.first.flatMap { PatternRipple($0, at: .zero, duration: nil) }
            }
            try await drag(harness, from: rig.place(100, 0), to: rig.place(125, 0))
            #expect(abs((ripple()?.length ?? 0) - 500) <= 8, "\(String(describing: ripple()?.length))")
            try await drag(harness, from: rig.place(0, 0), to: rig.place(-60, 40))
            let point = try #require(ripple()?.point)
            #expect(abs(point.x + 60) <= 2 && abs(point.y - 40) <= 2)
            harness.key(code: 124, characters: "\u{F703}")
            try await harness.settle(200)
            #expect(ripple()?.point.x == point.x + 1 && rig.now?.cell == cell)
        }
    }

    /// With snapping on, a side meets the art's edge.
    @Test func aSideSnapsToTheArt() async throws {
        try await withRig(snapping: true) { rig, harness in
            try await drag(harness, from: rig.place(150, 0), to: rig.place(103, 0))
            #expect(rig.now?.cell.width == 200)
        }
    }

    /// A path's point brought near a mirror line is held to it, and slides
    /// along it under the arrows; with snapping off it is let go.
    @Test func aPointIsJoinedToAMirrorLine() async throws {
        let path = PatternFixture.path([CGPoint(x: 0, y: -40), CGPoint(x: 30, y: 10), CGPoint(x: -30, y: 10)])
        try await withRig(snapping: true, path: path) { rig, harness in
            @MainActor func timeline() -> Timeline? { rig.state.value.timeline(id: rig.pattern) }
            let plane = try #require(timeline()?.patternPlane(at: .zero))
            let lines = plane.geometry.symmetries().compactMap { one -> (CGPoint, CGVector)? in
                if case .mirror(let point, let direction) = one.symmetry { (point + CGVector(dx: plane.center.x, dy: plane.center.y), direction) } else { nil }
            }
            let (on, direction) = try #require(lines.first)
            let along = on + direction * 21.4, beside = along + CGVector(dx: -direction.dy, dy: direction.dx) * 2
            let half = CGPoint(x: rig.frameSize.width / 2, y: rig.frameSize.height / 2)
            func off(_ point: CGPoint) -> Double { abs(Double((point.x - on.x) * direction.dy - (point.y - on.y) * direction.dx)) }
            @MainActor func shown() -> CGPoint {
                guard let timeline = timeline(), let clip = timeline.layers.first?.clips.first else { return .zero }
                let context = HandleContext(clip: clip, sourceTime: .zero, frameSize: timeline.frameSize, pictureRect: .zero, plane: plane)
                return PathHandles.locate(path.id, context).map { $0.frame($0.path.vertices[0].point) } ?? .zero
            }
            try await drag(harness, from: rig.place(0, -40), to: rig.place(beside.x - half.x, beside.y - half.y))
            #expect(timeline()?.joinedPointCount == 1 && off(shown()) < 0.01, "\(shown())")
            harness.key(code: 125, characters: "\u{F701}")
            harness.key(code: 124, characters: "\u{F703}")
            try await harness.settle(200)
            #expect(timeline()?.joinedPointCount == 1 && off(shown()) < 1e-6)
        }
        try await withRig(path: path) { rig, harness in
            rig.state.value.updateTimeline(rig.pattern) { timeline in
                timeline.layers[0].clips[0].effects[0].changeControl(.path) { control in
                    control.join([PatternMeeting(point: 1, instance: PatternInstance(move: 1, across: 0, down: 0))], count: 3)
                }
            }
            try await harness.settle(300)
            #expect(rig.state.value.timeline(id: rig.pattern)?.joinedPointCount == 1)
            guard let timeline = rig.state.value.timeline(id: rig.pattern), let plane = timeline.patternPlane(at: .zero) else { return }
            let context = HandleContext(clip: timeline.layers[0].clips[0], sourceTime: .zero, frameSize: timeline.frameSize, pictureRect: .zero, plane: plane)
            let located = try #require(PathHandles.locate(path.id, context))
            let at = located.path.vertices[1].point
            try await drag(harness, from: rig.place(at.x, at.y), to: rig.place(at.x + 40, at.y + 30))
            #expect(rig.state.value.timeline(id: rig.pattern)?.joinedPointCount == 0)
        }
    }

    /// A point dragged near one of another layer's path, a cell over, is held
    /// to it, and from then on a drag of it takes that one along.
    @Test func aPointIsJoinedToAnotherPath() async throws {
        let path = PatternFixture.path([CGPoint(x: 120, y: -40), CGPoint(x: 60, y: 30), CGPoint(x: 40, y: -30)])
        try await withRig(snapping: true, path: path) { rig, harness in
            let other = PatternFixture.path([CGPoint(x: -150, y: 20), CGPoint(x: -90, y: -30), CGPoint(x: -90, y: 40)])
            rig.state.value.editPattern(rig.pattern) { $0.layout = .grid }
            rig.state.value.updateTimeline(rig.pattern) { timeline in
                var clip = TimelineClip(source: .graphic, startOffset: .zero, trimStart: .zero, trimEnd: PatternMeasuringTests.second, streams: .video)
                clip.effects = [other]
                timeline.layers.append(TimelineLayer(kind: .video, clips: [clip]))
            }
            try await harness.settle(300)
            @MainActor func point(_ id: UUID) -> CGPoint? {
                rig.state.value.timeline(id: rig.pattern)?.layers.flatMap(\.clips).flatMap(\.effects).first { $0.id == id }?
                    .control(.path)?.freePath(at: .zero).vertices.first?.point
            }
            try await drag(harness, from: rig.place(120, -40), to: rig.place(148, 18))
            #expect(rig.state.value.timeline(id: rig.pattern)?.joinedPointCount == 1)
            #expect(point(path.id).map { ($0 - CGPoint(x: 150, y: 20)).length < 0.01 } == true, "\(String(describing: point(path.id)))")
            try await drag(harness, from: rig.place(150, 20), to: rig.place(120, 60))
            let held = try #require(point(path.id)), its = try #require(point(other.id))
            #expect((held - (its + CGVector(dx: 300, dy: 0))).length < 0.01 && its.y > 50, "\(held) \(its)")
        }
    }

    /// The pen's point near an edge catches on it, one near its image across
    /// the cell on that, with its handles; Shift-Return places it too.
    @Test func thePenDrawsFromEdgeToEdge() async throws {
        for byKey in [false, true] {
            try await withRig(snapping: true) { rig, harness in
                rig.canvas.tool = .pen
                rig.canvas.select = { rig.selection = $0 }
                try await harness.settle(300)
                @MainActor func control() -> EffectControl? {
                    rig.state.value.timeline(id: rig.pattern)?.layers.flatMap(\.clips).flatMap(\.effects).first { $0.kind == .path }?.control(.path)
                }
                try await drag(harness, from: rig.place(-147, 30), to: rig.place(-110, 5))
                #expect(control()?.freePath(at: .zero).vertices.first?.point.x == -150)
                if byKey {
                    harness.key(code: 36, characters: "\r", flags: .shift)
                    try await harness.settle(300)
                } else {
                    try await harness.click(at: rig.place(148, 31))
                    try await harness.settle(300)
                }
                let made = try #require(control()), vertices = made.freePath(at: .zero).vertices
                #expect(vertices.count == 2 && made.linkedPoints(with: 0) == [0, 1])
                guard vertices.count == 2 else { return }
                #expect((vertices[1].point - (vertices[0].point + CGVector(dx: 300, dy: 0))).length < 0.01)
                #expect(vertices[1].outTangent == vertices[0].outTangent && vertices[0].outTangent.dx > 0)
            }
        }
    }

    /// Before the first point is let go its image shows across the cell, and
    /// the image's handles follow the drag.
    @Test func theImageFollowsTheHandlesBeingPulled() async throws {
        try await withRig(snapping: true) { rig, harness in
            rig.canvas.tool = .pen
            try await harness.settle(300)
            /// Whether the pen's magenta is drawn at a place in the frame.
            @MainActor func isDrawn(_ x: Double, _ y: Double) throws -> Bool {
                let host = try #require(harness.window.contentView), at = rig.place(x, y)
                let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                let scale = Double(rep.pixelsWide) / host.bounds.width
                let color = try #require(rep.colorAt(x: Int(at.x * scale), y: Int(at.y * scale))?.usingColorSpace(.sRGB))
                return color.redComponent > 0.3 && color.greenComponent < color.redComponent / 2 && color.blueComponent > 0.15
            }
            try await harness.press(at: rig.place(-150, 30), dragTo: rig.place(-110, 0))
            try await harness.settle(200)
            #expect(try isDrawn(190, 0) && !isDrawn(190, 70))
            harness.mouse(.leftMouseDragged, at: rig.place(-110, 70))
            try await harness.settle(200)
            #expect(try isDrawn(190, 70) && !isDrawn(190, 0))
            harness.mouse(.leftMouseUp, at: rig.place(-110, 70))
            try await harness.settle(300)
        }
    }

    @Test func theArrowsSizeTheCell() async throws {
        try await withRig { rig, harness in
            try await harness.click(at: rig.place(40, 40))
            harness.key(code: 48, characters: "\t")
            try await harness.settle()
            harness.key(code: 124, characters: "\u{F703}")
            try await harness.settle(200)
            #expect(rig.now?.cell.width == 301 && rig.now?.center == .zero)
        }
    }

    /// The tile and the followed cell are measured as the canvas shows them.
    @Test func aCellThatFollowsIsMeasured() async throws {
        try await withRig(follows: true) { rig, harness in
            // In the background, which the first time readies what draws.
            @MainActor func isMeasured() -> Bool {
                guard let timeline = rig.state.value.timeline(id: rig.pattern) else { return false }
                return rig.design.gauge.isCurrent(for: timeline)
            }
            try await waitUntil("the pattern to be measured") { isMeasured() }
            try await harness.settle(200)
            #expect(rig.design.gauge.followedCell(of: rig.pattern)?.width == 200)
            #expect(rig.design.gauge.tile.count == 1)
            // Its size is the art's: the side stays, and only the Center moves.
            try await drag(harness, from: rig.place(100, 0), to: rig.place(140, 0))
            #expect(rig.now?.cell.width == 300 && rig.now?.center == .zero)
            try await drag(harness, from: rig.place(30, 30), to: rig.place(50, 30))
            #expect(abs((rig.now?.center.x ?? 0) - 20) <= 1)
        }
    }

    /// With snapping on, a drag that ends a few pixels from a whole stride
    /// is put on it.
    @Test func theOffsetIsDraggedOntoAStride() async throws {
        try await withRig { rig, harness in
            rig.design.view = .pattern
            try await harness.settle(300)
            let kept = UserDefaults.standard.object(forKey: Preferences.snapping)
            UserDefaults.standard.set(true, forKey: Preferences.snapping)
            defer { UserDefaults.standard.set(kept, forKey: Preferences.snapping) }
            try await harness.settle(200)
            try await drag(harness, from: rig.place(40, 40), to: rig.place(343, 38))
            let moved = try #require(rig.now)
            #expect(abs(moved.offset.tx - 300) < 1e-3 && abs(moved.offset.ty) < 1e-3)
        }
    }

    @Test func theFinishedPatternHasTheOffsets() async throws {
        try await withRig { rig, harness in
            rig.design.view = .pattern
            try await harness.settle(300)
            try await drag(harness, from: rig.place(40, 40), to: rig.place(70, 30))
            let moved = try #require(rig.now)
            #expect(abs(moved.offset.tx - 30) <= 1 && abs(moved.offset.ty + 10) <= 1 && moved.center == .zero && moved.cell.width == 300)
        }
    }
}
}
