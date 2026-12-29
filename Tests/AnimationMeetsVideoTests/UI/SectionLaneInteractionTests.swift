import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// Sections and the loop region clicked in the timeline as the editor has
/// it, not in a lane alone (run with `UI_EVENTS=1`): what was missing was
/// the timeline redrawing its lanes. Nothing else is ever selected here,
/// since a clip selected or let go redrew them all the same.
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct SectionLaneInteractionTests {
    private struct Surface: View {
        @Bindable var state: ProjectState
        let playback: PlaybackModel
        @State private var selection: TimelineSelection?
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

    /// A timeline of two sections that meet, one magenta and one cyan, to be
    /// found in a picture of the window.
    @MainActor
    private final class Stage {
        enum Block { case magenta, cyan }

        let playback = PlaybackModel()
        let state: ProjectState
        let harness: EventHarness
        /// The least of a row, in samples 4 points apart, that is a section.
        private let leastWidth: Int

        /// The first section is magenta and the rest cyan.
        init(
            sections: [ClosedRange<Double>] = [0...10, 10...20], leastWidth: Int = 40, areas: TimelineAreaLayout? = nil,
            _ setUp: (inout EditingProject) -> Void = { _ in }
        ) async throws {
            self.leastWidth = leastWidth
            var project = EditingProject.empty
            setUp(&project)
            let t = project.rootTimelineID
            func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }
            for (index, span) in sections.enumerated() {
                let made = project.addSection(named: "", in: t, from: seconds(span.lowerBound), to: seconds(span.upperBound))
                project.setColor(BarColor(hex: index == 0 ? "#FF00FF" : "#00FFFF"), ofSection: try #require(made), in: t)
            }
            state = ProjectState(project)
            let defaults = try #require(UserDefaults(suiteName: "amv-section-lane"))
            defaults.removePersistentDomain(forName: "amv-section-lane")
            if let areas { defaults.set(areas.rawValue, forKey: Preferences.timelineAreaLayout) }
            harness = EventHarness(
                Surface(state: state, playback: playback).defaultAppStorage(defaults), size: CGSize(width: 1200, height: 1000)
            )
            try await waitUntil("the sections to be drawn") { self.frame(of: .magenta) != nil && self.frame(of: .cyan) != nil }
            try await harness.settle(300)
        }

        func picture() -> NSBitmapImageRep? {
            guard let view = harness.window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
            view.cacheDisplay(in: view.bounds, to: rep)
            return rep
        }

        /// Where a section is drawn, down from the window's top: its widest
        /// row of its color, and those like it.
        func frame(of block: Block) -> CGRect? {
            guard let rep = picture() else { return nil }
            let scale = CGFloat(rep.pixelsWide) / 1200
            var box: CGRect?
            for y in stride(from: 0, to: rep.pixelsHigh, by: 4) {
                var xs: (first: Int, last: Int, count: Int)?
                for x in stride(from: 0, to: rep.pixelsWide, by: 8) {
                    guard let color = rep.colorAt(x: x, y: y) else { continue }
                    let (r, g, b) = (color.redComponent, color.greenComponent, color.blueComponent)
                    let isIt = block == .magenta ? min(r, b) - g > 0.25 : min(g, b) - r > 0.25
                    if isIt { xs = (xs?.first ?? x, x, (xs?.count ?? 0) + 1) }
                }
                guard let xs, xs.count > leastWidth else { continue }
                let row = CGRect(x: CGFloat(xs.first) / scale, y: CGFloat(y) / scale, width: CGFloat(xs.last - xs.first) / scale, height: 1)
                box = box?.union(row) ?? row
            }
            return box
        }

        /// Whether a section has the selection's light outline: a row nearly
        /// white almost all the way along its top.
        func isOutlined(_ block: Block) throws -> Bool {
            let box = try #require(frame(of: block)), rep = try #require(picture())
            let scale = CGFloat(rep.pixelsWide) / 1200
            return (Int((box.minY - 6) * scale)...Int((box.minY + 4) * scale)).contains { y in
                let xs = Array(stride(from: Int((box.minX + 12) * scale), to: Int((box.maxX - 12) * scale), by: 8))
                let light = xs.filter { x in
                    rep.colorAt(x: x, y: y).map { min($0.redComponent, $0.greenComponent, $0.blueComponent) > 0.75 } ?? false
                }
                return light.count * 10 > xs.count * 9
            }
        }

        func click(_ block: Block, flags: NSEvent.ModifierFlags = []) async throws {
            let box = try #require(frame(of: block))
            try await harness.click(at: CGPoint(x: box.midX, y: box.midY), flags: flags)
        }

        /// Where each section starts and ends, in seconds.
        var spans: [ClosedRange<Double>] { state.value.timelines[0].sections.map { $0.start.seconds...$0.end.seconds } }

        func delete() async throws {
            harness.key(code: 51, characters: "\u{7f}")
            try await harness.settle(200)
        }
    }

    @Test func aClickOutlinesTheSectionWithNoClipSelected() async throws {
        let stage = try await Stage()
        #expect(try !stage.isOutlined(.magenta) && !stage.isOutlined(.cyan))
        try await stage.click(.magenta)
        #expect(try stage.isOutlined(.magenta) && !stage.isOutlined(.cyan))
        // And from one to the other, which left the first outlined.
        try await stage.click(.cyan)
        #expect(try !stage.isOutlined(.magenta) && stage.isOutlined(.cyan))
    }

    @Test func aClickShowsTheLoopRegionSelectedWithNoClipSelected() async throws {
        let stage = try await Stage()
        let second = CMTime(value: 1, timescale: 1)
        stage.playback.loop.draw(LoopRegion(start: CMTimeMultiply(second, multiplier: 2), end: CMTimeMultiply(second, multiplier: 8)))
        try await stage.harness.settle(300)
        let section = try #require(stage.frame(of: .magenta))
        // The bar is over the sections, the groove between.
        let bar = CGRect(x: section.minX, y: section.midY - SectionLane.height / 2 - 2 - LoopBar.height, width: section.width, height: LoopBar.height)
        func colors() throws -> [NSColor] {
            let rep = try #require(stage.picture()), scale = CGFloat(rep.pixelsWide) / 1200
            return stride(from: bar.minY, to: bar.maxY, by: 0.5).compactMap { rep.colorAt(x: Int(bar.midX * scale), y: Int($0 * scale)) }
        }
        let before = try colors()
        try await stage.harness.click(at: CGPoint(x: bar.midX, y: bar.midY))
        #expect(try colors() != before)
    }

    @Test func choosingTheBeatsToShowDrawsThem() async throws {
        let layerID = UUID()
        let stage = try await Stage { project in
            func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }
            var song = MediaClip(name: "Song", kind: .audio, url: nil, duration: seconds(20), frameRate: 0, colorSpace: .rec709, codecName: "AAC")
            song.hasAudio = true
            song.beatMap = BeatMap(sections: [BeatSection(
                kind: .consistent, start: .zero, end: seconds(20), isConfirmed: true,
                beats: (0..<20).map { MappedBeat(time: seconds(0.5 + Double($0)), position: $0 % 4 + 1) }
            )])
            project.addMedia(song)
            var clip = TimelineClip(source: .media(song.id), startOffset: .zero, trimStart: .zero, trimEnd: seconds(20))
            clip.streams = .audio
            project.timelines[0].layers.append(TimelineLayer(id: layerID, customName: nil, kind: .music, clips: [clip]))
        }
        let section = try #require(stage.frame(of: .magenta))
        // A row of the lane's edge, which only lines down the tracks cross.
        func row() throws -> [NSColor] {
            let rep = try #require(stage.picture()), scale = CGFloat(rep.pixelsWide) / 1200
            return stride(from: section.minX * scale, to: section.maxX * scale, by: 1).compactMap { rep.colorAt(x: Int($0), y: Int((section.maxY + 40) * scale)) }
        }
        let before = try row()
        var choices = BeatMarkerChoices()
        choices.choose(layerID, for: stage.state.value.rootTimelineID)
        UserDefaults(suiteName: "amv-section-lane")?.set(choices.rawValue, forKey: Preferences.beatMarkerLayers)
        try await stage.harness.settle(500)
        #expect(try row() != before)
    }

    @Test func commandClickPicksSectionsThatMoveAsOne() async throws {
        let stage = try await Stage()
        try await stage.click(.magenta)
        try await stage.click(.cyan, flags: .command)
        #expect(try stage.isOutlined(.magenta) && stage.isOutlined(.cyan))
        let box = try #require(stage.frame(of: .cyan)), from = CGPoint(x: box.midX, y: box.midY)
        try await stage.harness.press(at: from, dragTo: CGPoint(x: from.x + box.width / 2, y: from.y))
        stage.harness.mouse(.leftMouseUp, at: CGPoint(x: from.x + box.width / 2, y: from.y))
        try await stage.harness.settle(300)
        let spans = stage.spans, moved = spans[0].lowerBound
        #expect(moved > 4 && moved < 6)
        #expect(abs(spans[0].upperBound - moved - 10) < 0.01 && abs(spans[1].lowerBound - moved - 10) < 0.01)
        // They stay picked; a click on one then picks it alone.
        #expect(try stage.isOutlined(.magenta) && stage.isOutlined(.cyan))
        try await stage.click(.magenta)
        #expect(try stage.isOutlined(.magenta) && !stage.isOutlined(.cyan))
    }

    @Test func escapePutsSectionsMovedTogetherBack() async throws {
        let stage = try await Stage()
        try await stage.click(.magenta)
        try await stage.click(.cyan, flags: .shift)
        let box = try #require(stage.frame(of: .cyan)), from = CGPoint(x: box.midX, y: box.midY)
        try await stage.harness.press(at: from, dragTo: CGPoint(x: from.x + 200, y: from.y))
        let dragged = try #require(stage.frame(of: .magenta))
        #expect(dragged.minX > box.minX - box.width + 100)
        stage.harness.escape()
        try await stage.harness.settle()
        stage.harness.mouse(.leftMouseUp, at: CGPoint(x: from.x + 200, y: from.y))
        try await stage.harness.settle(300)
        #expect(stage.spans == [0...10, 10...20], "\(stage.spans)")
        #expect(try #require(stage.frame(of: .cyan)).minX == box.minX)
    }

    /// From the lane's empty end back over both sections, and down over the
    /// clip under them: all of it is picked, and moves as one.
    @Test func aMarqueeFromTheLanePicksSectionsAndClips() async throws {
        let stage = try await Stage(sections: [2...10, 10...16]) { project in Self.addClip(at: 4, to: &project) }
        let box = try #require(stage.frame(of: .magenta)), last = try #require(stage.frame(of: .cyan))
        let start = CGPoint(x: last.maxX + 12, y: last.midY), end = CGPoint(x: box.midX, y: box.midY + 60)
        try await stage.harness.press(at: start, dragTo: end)
        #expect(try stage.isOutlined(.magenta) && stage.isOutlined(.cyan))
        stage.harness.mouse(.leftMouseUp, at: end)
        try await stage.harness.settle(400)
        #expect(try stage.isOutlined(.magenta) && stage.isOutlined(.cyan))
        let from = CGPoint(x: box.midX, y: box.midY)
        try await stage.harness.press(at: from, dragTo: CGPoint(x: from.x + 150, y: from.y))
        stage.harness.mouse(.leftMouseUp, at: CGPoint(x: from.x + 150, y: from.y))
        try await stage.harness.settle(300)
        let moved = stage.spans[0].lowerBound - 2
        #expect(moved > 0.5)
        #expect(abs(stage.spans[1].lowerBound - 10 - moved) < 0.01)
        let clip = try #require(stage.state.value.timelines[0].layers.flatMap(\.clips).first)
        #expect(abs(clip.startOffset.seconds - 4 - moved) < 0.01)
        // And Delete takes them all, as one step.
        try await stage.delete()
        #expect(stage.spans.isEmpty && stage.state.value.timelines[0].layers.allSatisfy(\.clips.isEmpty))
    }

    /// Held at the right edge, the marquee goes on over sections that were
    /// out of view, keeping those that scroll out on the left.
    @Test func aMarqueeAtTheEdgeScrollsOnToMoreSections() async throws {
        let stage = try await Stage(sections: (0..<20).map { Double($0) * 10...Double($0) * 10 + 8 }, leastWidth: 4)
        let fitted = try #require(stage.frame(of: .magenta)).width
        for _ in 0..<4 { stage.harness.key(code: 24, characters: "=") }
        try await waitUntil("the timeline to zoom in") { (stage.frame(of: .magenta)?.width ?? 0) > fitted * 2 }
        try await stage.harness.settle(300)
        let first = try #require(stage.frame(of: .magenta)), second = first.width / 8
        let visible = Int((1200 - first.minX) / (second * 10)) + 1
        try #require(visible < 15)
        let start = CGPoint(x: first.maxX + second, y: first.midY), edge = CGPoint(x: 1196, y: first.midY)
        try await stage.harness.press(at: start, dragTo: edge)
        try await waitUntil("the first section to scroll away") { stage.frame(of: .magenta) == nil }
        try await stage.harness.settle(1500)
        stage.harness.mouse(.leftMouseUp, at: edge)
        try await stage.harness.settle(400)
        try await stage.delete()
        // The first was before where it began.
        #expect(stage.spans.first == 0...8)
        #expect(stage.spans.count < 20 - visible, "\(stage.spans.count) left of 20, \(visible) in view to begin with")
        // All that was passed over went, with none left between.
        #expect(stage.spans.dropFirst().first.map { $0.lowerBound == Double(20 - stage.spans.count + 1) * 10 } ?? true)
    }

    /// A section held at the edge goes on past it.
    @Test func aSectionDraggedToTheEdgeScrollsTheTimeline() async throws {
        let stage = try await Stage(sections: [0...8, 190...200], leastWidth: 4)
        let fitted = try #require(stage.frame(of: .magenta)).width
        for _ in 0..<4 { stage.harness.key(code: 24, characters: "=") }
        try await waitUntil("the timeline to zoom in") { (stage.frame(of: .magenta)?.width ?? 0) > fitted * 2 }
        try await stage.harness.settle(300)
        let first = try #require(stage.frame(of: .magenta)), inView = (1200 - first.minX) / (first.width / 8)
        let from = CGPoint(x: first.midX, y: first.midY), edge = CGPoint(x: 1190, y: first.midY)
        try await stage.harness.press(at: from, dragTo: edge)
        try await stage.harness.settle(700)
        stage.harness.mouse(.leftMouseUp, at: edge)
        try await stage.harness.settle(300)
        #expect(stage.spans[0].lowerBound > inView, "at \(stage.spans[0].lowerBound) s, \(inView) s in view")
    }

    /// Held at the bottom of the layers, it goes on over those below.
    @Test func aMarqueeAtTheBottomScrollsOnToMoreLayers() async throws {
        let isDown = EdgeAutoScroll.isButtonDown
        EdgeAutoScroll.isButtonDown = { true }
        defer { EdgeAutoScroll.isButtonDown = isDown }
        var layout = TimelineAreaLayout()
        layout.hidden = [.sound, .music]
        let stage = try await Stage(areas: layout) { project in for _ in 0..<20 { Self.addClip(at: 2, to: &project) } }
        let box = try #require(stage.frame(of: .magenta)), last = try #require(stage.frame(of: .cyan))
        let start = CGPoint(x: last.maxX + 12, y: last.midY), end = CGPoint(x: last.minX + last.width / 4, y: 998)
        try await stage.harness.press(at: start, dragTo: end)
        try await stage.harness.settle(3000)
        stage.harness.mouse(.leftMouseUp, at: end)
        try await stage.harness.settle(400)
        try await stage.delete()
        let left = stage.state.value.timelines[0].layers.flatMap(\.clips).count
        #expect(left == 0, "\(left) clips left of 20")
        // The magenta section wasn't reached.
        #expect(stage.spans == [0...10] && box.maxX < end.x)
    }

    /// A clip of 12 s on a video layer of its own.
    private static func addClip(at start: Double, to project: inout EditingProject) {
        func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }
        let shot = MediaClip(name: "Shot", kind: .video, url: nil, duration: seconds(60), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
        project.addMedia(shot)
        let clip = TimelineClip(source: .media(shot.id), startOffset: seconds(start), trimStart: .zero, trimEnd: seconds(12))
        project.timelines[0].layers.append(TimelineLayer(customName: nil, kind: .video, clips: [clip]))
    }
}
}
