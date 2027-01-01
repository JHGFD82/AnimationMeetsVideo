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

    /// An editor with a clip of two scenes, the first of them picked.
    private func pickedClip() async throws -> (MovingEditor, URL) {
        let movie = FileManager.default.temporaryDirectory.appending(path: "amv-flight-\(UUID().uuidString).mov")
        try await writeMovie(to: movie, segments: [(luma: 60, frames: 48), (luma: 200, frames: 48)])
        var project = EditingProject.empty
        project.addMedia(MediaClip(
            name: "Flight.mov", kind: .video, url: movie, duration: CMTime(value: 4, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        ))
        let editor = try await MovingEditor(project, hearsScrolledTaps: false)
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
