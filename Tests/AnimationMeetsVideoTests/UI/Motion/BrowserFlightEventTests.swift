import AppKit
import CoreMedia
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// A clip added from the browser with E flying to the timeline, in the
/// whole editor (run with `UI_EVENTS=1`).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct BrowserFlightEventTests {
    @Test func aClipAddedWithEFliesToTheTimeline() async throws {
        let (editor, movie) = try await pickedClip()
        defer { try? FileManager.default.removeItem(at: movie) }
        editor.events.key(code: 14, characters: "e")
        try await editor.seesMove("the flight") { $0.borderWidth == 1 }
        #expect(editor.state.value.timelines[0].layers.flatMap(\.clips).count == 1)
        editor.events.keepPicture("browser-flight-editor-after")
    }

    /// E adds at the playhead, on the bottom layer that is there, which
    /// comes into view: the video area has room for one layer here.
    @Test func aClipAddedWithEGoesAtThePlayheadOnTheBottomLayer() async throws {
        let playhead = CMTime(value: 72, timescale: 24)
        let (editor, movie) = try await pickedClip(playhead: playhead) { project in
            func piece(_ frames: Int64) -> MediaPiece {
                MediaPiece(assetID: project.clips[0].id, start: .zero, end: CMTime(value: frames, timescale: 24))
            }
            _ = project.addPieces([piece(24)], intoTimeline: project.rootTimelineID)
            _ = project.addPieces([piece(96)], intoTimeline: project.rootTimelineID)
        }
        defer { try? FileManager.default.removeItem(at: movie) }
        let before = editor.state.value.timelines[0].layers
        editor.events.key(code: 14, characters: "e")
        try await editor.seesMove("the flight") { $0.borderWidth == 1 }
        let after = editor.state.value.timelines[0].layers
        #expect(after.map(\.id) == before.map(\.id))
        #expect(after[0] == before[0])
        #expect(after[1].clips.map(\.startOffset) == [.zero, playhead])
        let added = try #require(after[1].clips.last).id
        /// As much of it as its area has room for.
        func isInView() -> Bool {
            guard let place = editor.stage.clipPlace?(added), let shown = place.shown else { return false }
            return shown.height >= min(place.frame.height, place.tracks.height) - 1
        }
        for _ in 0..<300 where !isInView() { try await editor.events.settle(10) }
        editor.events.keepPicture("browser-flight-at-playhead")
        let areas = editor.views(NSScrollView.self).map { "\(editor.place(of: $0)) at \($0.contentView.bounds.minY) of \($0.documentView?.frame.height ?? 0)" }
        #expect(isInView(), "the new clip is at \(String(describing: editor.stage.clipPlace?(added))); scrolled: \(areas)")
    }

    /// An editor with a clip of two scenes, the first of them picked, and
    /// its timeline as `lay` leaves it.
    private func pickedClip(playhead: CMTime = .zero, lay: (inout EditingProject) -> Void = { _ in }) async throws -> (MovingEditor, URL) {
        let movie = FileManager.default.temporaryDirectory.appending(path: "amv-flight-\(UUID().uuidString).mov")
        try await writeMovie(to: movie, segments: [(luma: 60, frames: 48), (luma: 200, frames: 48)])
        var project = EditingProject.empty
        project.addMedia(MediaClip(
            name: "Flight.mov", kind: .video, url: movie, duration: CMTime(value: 4, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        ))
        lay(&project)
        let editor = try await MovingEditor(project, playhead: playhead, hearsScrolledTaps: false)
        // Its two scenes, which take the whole clip's place once found, and
        // with it what was picked.
        func strips() -> [FilmstripMouseView.MouseView] {
            editor.views(FilmstripMouseView.MouseView.self).filter { editor.place(of: $0).width > 20 }
        }
        try await waitUntil("the clip's scenes") { strips().count == 2 }
        let place = editor.place(of: try #require(strips().first))
        try await editor.events.click(at: CGPoint(x: place.midX, y: place.midY))
        try await editor.events.settle(300)
        return (editor, movie)
    }
}
}
