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

    /// The timeline's zoom changes as its first clip lands, and its ruler
    /// with it: pictures of the editor with the clip flown and without, and
    /// with one taken of it before and not, to tell what holds it back.
    @Test(arguments: [true, false], [true, false])
    func theRulerFollowsTheZoom(flying: Bool, picturedBefore: Bool) async throws {
        let (editor, movie) = try await pickedClip()
        defer { try? FileManager.default.removeItem(at: movie) }
        let name = "ruler-\(flying ? "flown" : "still")-\(picturedBefore ? "pictured" : "fresh")"
        if picturedBefore { editor.events.keepPicture(name + "-before") }
        if !flying { editor.views(StageView.self).first?.stage?.allowsMoves = { false } }
        editor.events.key(code: 14, characters: "e")
        try await waitUntil("the clip") { editor.state.value.timelines[0].layers.flatMap(\.clips).count == 1 }
        try await editor.events.settle(1_500)
        #expect(editor.moves.isEmpty)
        editor.events.keepPicture(name)
        // As the system draws the window's layers, and not as they are
        // drawn for a picture.
        let content = try #require(editor.events.window.contentView), layer = try #require(content.layer)
        let drawn = try LayerPictures.picture(of: layer, size: content.bounds.size, scale: 1)
        if let folder = ProcessInfo.processInfo.environment["LOG_DIR"], let drawn {
            try NSBitmapImageRep(cgImage: drawn).representation(using: .png, properties: [:])?
                .write(to: URL(filePath: folder).appending(path: name + "-layers.png"))
        }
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
