import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// The Assets tab scrolled by its bar, over a shelf of everything it lists.
/// Run with `UI_EVENTS=1`.
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct ClipsTabScrollEventTests {
    private static let size = CGSize(width: 320, height: 420)

    /// Episodes of scenes, stills, and after them shapes.
    private func shelf(videos: Int, stills: Int, shapes: Int) -> (EditingProject, AssetAnalysis) {
        var project = EditingProject.empty
        var tracks: [UUID: ChangeScoreTrack] = [:], stamps: [UUID: FileStamp] = [:]
        let track = ChangeScoreTrack(timescale: 24, times: (0..<1440).map(Int64.init), scores: Array(repeating: 2, count: 1440))
        for index in 0..<videos {
            let clip = MediaClip(
                name: "Episode \(index)", kind: .video, url: URL(filePath: "/nonexistent/episode\(index).mov"),
                duration: CMTime(value: 60, timescale: 1), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
            )
            project.addMedia(clip)
            for second in stride(from: 1, to: 60, by: 1 + index % 3) {
                project.editScenesFollowingClips(ofAsset: clip.id, track: nil) { $0.addCut(at: CMTime(value: CMTimeValue(second), timescale: 1)) }
            }
            tracks[clip.id] = track
            stamps[clip.id] = FileStamp(byteCount: 100, modified: 1)
        }
        for index in 0..<stills {
            project.addMedia(MediaClip(
                name: "Still \(index)", kind: .image, url: URL(filePath: "/nonexistent/still\(index).png"),
                duration: MediaClip.stillLength, frameRate: 24, colorSpace: .rec709, codecName: "PNG"
            ))
        }
        for _ in 0..<shapes { project.addShapeLayer(.ellipse, to: project.rootTimelineID) }
        let analysis = AssetAnalysis()
        analysis.reset(tracks: tracks, sources: AnalysisSources(scores: stamps))
        return (project, analysis)
    }

    /// Wherever its bar is dragged, the bottom included, something shows, and
    /// the list stays as tall as it was: its shapes, drawn or not, count.
    @Test(arguments: [ThumbnailInterval.all, .fiveSeconds])
    func draggingTheBarAnywhereShowsWhatIsThere(interval: ThumbnailInterval) async throws {
        let (project, analysis) = shelf(videos: 12, stills: 30, shapes: 120)
        let access = ProjectAccess(), place = ClipsTabPlace()
        access.value = project
        let defaults = try #require(UserDefaults(suiteName: "amv-clips-tab-scroll"))
        defaults.set(interval.rawValue, forKey: Preferences.thumbnailInterval)
        let view = ClipsTab(
            access: access, activeTimelineID: project.rootTimelineID, selection: .constant(nil), analysis: analysis,
            replacement: MediaReplacementController(), packageURL: nil, revealing: .constant(nil), onImport: {},
            onAddShape: { _ in }, listPlace: place
        )
        let harness = EventHarness(view.environment(ProjectState(project)).defaultAppStorage(defaults), size: Self.size, hearsScrolledTaps: true)
        try await harness.settle(300)
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let root = try #require(harness.window.contentView)
        let scroll = try #require(all(root).compactMap { $0 as? NSScrollView }.max { $0.frame.height < $1.frame.height })
        let clip = scroll.contentView
        func height() -> CGFloat { scroll.documentView?.frame.height ?? 0 }
        func offset() -> CGFloat { place.scroller.offset ?? -1 }
        let atFirst = height()
        // The 120 shapes alone take some 40 rows.
        #expect(atFirst - place.layout.height > 1500)
        for fraction in [0.25, 0.5, 0.75, 0.05, 1] {
            clip.scroll(to: CGPoint(x: 0, y: fraction * (height() - clip.bounds.height)))
            scroll.reflectScrolledClipView(clip)
            try await harness.settle(50)
            harness.keepPicture("assets-\(interval)-\(fraction)")
            let top = offset(), bottom = min(top + clip.bounds.height, place.layout.height)
            // Every line of those in view is drawn, unless past them all.
            let inView = place.layout.lines.filter { line in
                place.layout.frame(of: line.id).map { $0.maxY > top && $0.minY < bottom } ?? false
            }
            #expect(top >= place.layout.height || !inView.isEmpty)
            #expect(inView.allSatisfy { place.shown.contains($0.id) })
            // Only a name or a still with less or more on it is another
            // height than the rest of its kind.
            #expect(abs(height() - atFirst) < atFirst * 0.01, "\(height()) tall, from \(atFirst)")
        }

        // Home and End, from any of it.
        try await harness.click(at: CGPoint(x: 4, y: 400))
        harness.key(code: 115, characters: "\u{F729}")
        try await waitUntil("the top") { offset() < 0.5 }
        try await waitUntil("its first lines") { place.layout.lines.first.map { place.shown.contains($0.id) } == true }
        harness.key(code: 119, characters: "\u{F72B}")
        try await waitUntil("the bottom") { abs(offset() - (height() - clip.bounds.height)) < 0.5 }
    }
}
}

/// Where the Assets tab's lines go, drawn or not (`ClipsTabLayout`).
@MainActor
@Suite struct ClipsTabLayoutTests {
    private typealias F = ClipsTabFixtures

    /// Two videos of four scenes, side by side two to a row, then a still:
    /// name, row, row, name, row, row, row.
    private func layout(_ height: (ClipsTabLayout.Kind) -> CGFloat = { $0 == .heading ? 30 : 100 }) -> ClipsTabLayout {
        let first = F.clip("First", seconds: 40), second = F.clip("Second", seconds: 40), still = F.clip("Still", seconds: 5)
        let found = F.coverage(cuts: [0, 10, 20, 30], end: 40)
        let snapshot = F.snapshot([first, second, still], found: [first.id: found, second.id: found])
        let lines = ClipsTabModel.lines(snapshot: snapshot, used: [:], gridWidth: 260) {
            FilmstripLayout(duration: $0.seconds, interval: .all, cellSize: CGSize(width: 96, height: 54), width: 260)
        }
        return ClipsTabLayout(lines: lines, width: 260) { height($1) }
    }

    @Test func linesStandOneUnderTheOther() {
        let layout = layout()
        #expect(layout.lines.count == 7)
        #expect(layout.tops == [0, 30, 130, 230, 260, 360, 460, 560])
        #expect(layout.height == 560)
    }

    @Test func whatIsInTheStretchIsDrawnUnderItsName() {
        let layout = layout()
        #expect(layout.drawn(from: -160, to: 100) == [0, 1])
        #expect(layout.drawn(from: 140, to: 250) == [0, 2, 3])
        #expect(layout.drawn(from: 370, to: 400) == [3, 5])
        // Past the end, as a list grown shorter is for a moment: the last.
        #expect(layout.drawn(from: 900, to: 1000).last == 6)
        #expect(ClipsTabLayout().drawn(from: 0, to: 100).isEmpty)
    }

    /// A name goes down with the view to the end of what is under it.
    @Test func aNameIsPushedOffByTheNext() {
        let layout = layout()
        #expect(layout.travel(ofLabelAt: 0) == 200)
        #expect(layout.travel(ofLabelAt: 3) == 300)
    }

    @Test func linesOfOneKindAreAsTall() {
        let layout = layout()
        #expect(layout.kinds[1] == layout.kinds[2] && layout.kinds[1] != layout.kinds[6])
        #expect(layout.kinds.allSatisfy { $0.guess > 10 })
    }
}
