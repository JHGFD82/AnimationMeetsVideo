import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// The clip the Assets tab holds on to as its lines change, and the line
/// that takes its place (`ClipsTabPlace`).
@MainActor
@Suite struct ClipsTabPlaceTests {
    private typealias F = ClipsTabFixtures
    private typealias Line = ClipsTabModel.Line

    private func lines(_ clip: MediaClip, cuts: [Double], gridWidth: CGFloat? = nil) -> [Line] {
        let snapshot = F.snapshot([clip], found: [clip.id: F.coverage(cuts: cuts, end: 40)])
        return ClipsTabModel.lines(snapshot: snapshot, used: [:], gridWidth: gridWidth) {
            FilmstripLayout(duration: $0.seconds, interval: .all, cellSize: CGSize(width: 96, height: 54), width: 300)
        }
    }

    /// Every line 60 points tall, one under the other.
    private func frames(_ lines: [Line]) -> [ClipsTabModel.LineID: CGRect] {
        Dictionary(uniqueKeysWithValues: lines.enumerated().map { ($1.id, CGRect(x: 0, y: CGFloat($0) * 60, width: 300, height: 60)) })
    }

    private func starts(_ id: ClipsTabModel.LineID?, in lines: [Line]) -> [Double]? {
        lines.first { $0.id == id }?.entries.map(\.start.seconds)
    }

    @Test func theClipWorkedOnIsHeldWhileInViewElseTheFirstInView() throws {
        let clip = F.clip("Video", seconds: 40)
        let lines = lines(clip, cuts: [0, 5, 10, 15, 20, 25, 30, 35])
        let frames = frames(lines)
        // The heading, then a scene a line: from 130 the scene from 5 s,
        // partly, is the first in view.
        let worked = try #require(ClipsTabPlace.place(in: lines, frames: frames, offset: 130, viewHeight: 240) { $0.start.seconds == 15 })
        #expect(worked.start.seconds == 15 && worked.y == 110)
        let away = try #require(ClipsTabPlace.place(in: lines, frames: frames, offset: 130, viewHeight: 240) { $0.start.seconds == 35 })
        #expect(away.start.seconds == 5 && away.y == -10)
        // At the top, with nothing worked on there, it stays at the top.
        #expect(ClipsTabPlace.place(in: lines, frames: frames, offset: 0, viewHeight: 240) { _ in false } == nil)
    }

    /// Side by side, a split before the clip puts it in another row, whose
    /// ID is another clip's.
    @Test func aClipDealtIntoAnotherRowIsFoundThere() throws {
        let clip = F.clip("Video", seconds: 40)
        let before = lines(clip, cuts: [0, 5, 10, 15, 20, 25, 30, 35], gridWidth: 300)
        let held = try #require(ClipsTabPlace.place(in: before, frames: frames(before), offset: 40, viewHeight: 400) { $0.start.seconds == 20 })
        let after = lines(clip, cuts: [0, 2, 3, 5, 10, 15, 20, 25, 30, 35], gridWidth: 300)
        let line = ClipsTabPlace.line(for: held, in: after)
        #expect(starts(line, in: after)?.contains(20) == true)
    }

    @Test func aSceneMergedAwayGivesItsPlaceToTheOneItIsIn() throws {
        let clip = F.clip("Video", seconds: 40)
        let before = lines(clip, cuts: [0, 5, 10, 15])
        let held = try #require(ClipsTabPlace.place(in: before, frames: frames(before), offset: 10, viewHeight: 400) { $0.start.seconds == 10 })
        let after = lines(clip, cuts: [0, 5, 15])
        #expect(starts(ClipsTabPlace.line(for: held, in: after), in: after) == [5])
        #expect(ClipsTabPlace.line(for: held, in: []) == nil)
    }
}

extension EventSuites {
/// The list itself, scrolled down a long shelf, as clips above are gone and
/// come back. Run with `UI_EVENTS=1`.
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct ClipsTabPlaceEventTests {
    /// What a window would hold: the tab drawn again when the project is
    /// another.
    @Observable final class Shelf {
        var project = EditingProject.empty
    }

    private struct Host: View {
        let shelf: Shelf
        let access: ProjectAccess
        let place: ClipsTabPlace

        var body: some View {
            let project = shelf.project
            access.value = project
            return ClipsTab(
                access: access, activeTimelineID: project.rootTimelineID, selection: .constant(nil), analysis: AssetAnalysis(),
                replacement: MediaReplacementController(), packageURL: nil, revealing: .constant(nil), onImport: {},
                listPlace: place
            )
        }
    }

    @Test func clipsAddedAboveLeaveWhatIsInViewWhereItWas() async throws {
        func clip(_ name: String) -> MediaClip {
            MediaClip(
                name: name, kind: .video, url: URL(filePath: "/nonexistent/\(name).mov"), duration: CMTime(value: 4, timescale: 1),
                frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
            )
        }
        let defaults = try #require(UserDefaults(suiteName: "amv-clips-tab-place"))
        defaults.set(ThumbnailInterval.oneSecond.rawValue, forKey: Preferences.thumbnailInterval)
        defaults.set(BrowserSort.name.rawValue, forKey: Preferences.browserSort)
        let shelf = Shelf()
        for index in 10..<50 { shelf.project.addMedia(clip("Clip \(index)")) }
        let place = ClipsTabPlace()
        let harness = EventHarness(
            Host(shelf: shelf, access: ProjectAccess(), place: place).defaultAppStorage(defaults), size: CGSize(width: 320, height: 420)
        )
        try await harness.settle(300)
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let root = try #require(harness.window.contentView)
        let scroll = try #require(all(root).compactMap { $0 as? NSScrollView }.max { $0.frame.height < $1.frame.height })
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 1500))
        scroll.reflectScrolledClipView(scroll.contentView)
        try await harness.settle(300)
        /// Where each line drawn is down the view. The list's own height
        /// says nothing: it is a guess for the lines not drawn yet.
        func inView(margin: CGFloat = 0) throws -> [ClipsTabModel.LineID: CGFloat] {
            let offset = try #require(place.scroller.offset)
            return place.frames.filter { place.shown.contains($0.key) && $0.value.minY >= offset - margin && $0.value.maxY <= offset + 380 + margin }
                .mapValues { $0.minY - offset }
        }
        let before = try inView()
        #expect(before.count > 1)

        for index in 1...3 { shelf.project.addMedia(clip("Clip 0\(index)")) }
        try await harness.settle(400)
        let after = try inView(margin: 400)
        for (line, y) in before {
            let now = after[line] ?? -.infinity
            #expect(abs(now - y) < 2, "\(line) was at \(y) and is at \(now)")
        }
    }
}
}
