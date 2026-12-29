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

        init(_ setUp: (inout EditingProject) -> Void = { _ in }) async throws {
            var project = EditingProject.empty
            setUp(&project)
            let t = project.rootTimelineID
            func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }
            let made = [
                project.addSection(named: "", in: t, from: .zero, to: seconds(10)),
                project.addSection(named: "", in: t, from: seconds(10), to: seconds(20)),
            ]
            let first = try #require(made[0]), second = try #require(made[1])
            project.setColor(BarColor(hex: "#FF00FF"), ofSection: first, in: t)
            project.setColor(BarColor(hex: "#00FFFF"), ofSection: second, in: t)
            state = ProjectState(project)
            let defaults = try #require(UserDefaults(suiteName: "amv-section-lane"))
            defaults.removePersistentDomain(forName: "amv-section-lane")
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
                guard let xs, xs.count > 40 else { continue }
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

        func click(_ block: Block) async throws {
            let box = try #require(frame(of: block))
            try await harness.click(at: CGPoint(x: box.midX, y: box.midY))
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
}
}
