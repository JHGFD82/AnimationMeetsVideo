import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// The browser in the whole editor, with `InactiveMouse` installed as at
/// launch (run with `UI_EVENTS=1`): moving over a clip skims it, and with
/// the browser active the arrows stay in it rather than move the playhead.
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct BrowserHoverEventTests {
    private struct Host: View {
        @Bindable var state: ProjectState
        let history: ProjectHistory
        let playback: PlaybackModel
        let skim: BrowserSkim
        @State private var selection: TimelineSelection?
        @State private var renderer = RenderScheduler()
        @State private var imports = MediaImports()
        @State private var beatMatch = BeatMatchController()
        @State private var motionDesign = MotionDesignController()
        @State private var sceneSplitter = SceneSplitter()
        @State private var usesFinder = UsesFinder()
        let access: ProjectAccess

        var body: some View {
            TimelineEditorSurface(
                stored: $state.value, timelineID: state.value.rootTimelineID, selectTimeline: { _ in }, selection: $selection,
                playback: playback, analysis: AssetAnalysis(), canvasState: ViewerCanvasState(), sharedGraphs: KeyframeGraphHUDs()
            ) {
                BrowserPanel(
                    access: access, activeTimelineID: state.value.rootTimelineID, selection: $selection,
                    analysis: AssetAnalysis(), replacement: MediaReplacementController(), packageURL: nil,
                    onOpenTimeline: { _ in }, onOpenTimelineInNewWindow: nil,
                    shown: BrowserPanel.Shown(structure: state.value.structure, activeTimelineID: state.value.rootTimelineID, selection: selection)
                )
            }
            // As the editor does, each time it draws.
            .onChange(of: state.value.structure, initial: true) { _, _ in access.value = state.value }
            .environment(state)
            .environment(\.projectHistory, history)
            .environment(renderer).environment(imports).environment(beatMatch).environment(motionDesign)
            .environment(skim).environment(sceneSplitter).environment(usesFinder)
        }
    }

    private static let size = CGSize(width: 1400, height: 900)

    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }

    /// The browser's filmstrips, in the harness's top-left coordinates.
    private func strips(in harness: EventHarness) throws -> [CGRect] {
        let root = try #require(harness.window.contentView)
        return all(root).filter { $0 is FilmstripMouseView.MouseView && $0.window != nil }.map { strip in
            let rect = strip.convert(strip.visibleRect, to: nil)
            return CGRect(x: rect.minX, y: harness.window.frame.height - rect.maxY, width: rect.width, height: rect.height)
        }.filter { $0.width > 20 && $0.height > 4 }
    }

    private func editor(
        _ movie: URL, adding: (inout EditingProject) throws -> Void = { _ in }
    ) async throws -> (EventHarness, BrowserSkim, PlaybackModel, ProjectState) {
        try await writeMovie(to: movie, segments: [(luma: 60, frames: 48), (luma: 200, frames: 48)])
        let footage = MediaClip(
            name: "Hover.mov", kind: .video, url: movie, duration: CMTime(value: 4, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        var project = EditingProject.empty
        project.addMedia(footage)
        project.timelines[0].layers = [TimelineLayer(customName: nil, kind: .video, clips: [
            TimelineClip(source: .media(footage.id), startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 4, timescale: 1)),
        ])]
        try adding(&project)
        let state = ProjectState(project)
        let history = ProjectHistory(project: project)
        history.current = { state.value }
        history.restore = { state.value = $0 }
        let skim = BrowserSkim(), playback = PlaybackModel()
        let access = ProjectAccess()
        access.value = project
        let harness = EventHarness(Host(state: state, history: history, playback: playback, skim: skim, access: access), size: Self.size)
        try await harness.settle(1500)
        return (harness, skim, playback, state)
    }

    /// Each strip hears the pointer from the moment it shows: it skimmed
    /// nothing until a drag had AppKit go over the window's tracking
    /// areas, since the strip's was added only when AppKit asked. The
    /// window here is never key (the test process is never the active
    /// app), so the move is given to the strip itself.
    @Test func everyStripHearsThePointerFromTheStart() async throws {
        InactiveMouse.install(isActive: { true }, comeForward: { _ in })
        defer { InactiveMouse.uninstall() }
        let movie = FileManager.default.temporaryDirectory.appending(path: "amv-hover-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: movie) }
        let (harness, skim, _, _) = try await editor(movie)

        let views = all(try #require(harness.window.contentView)).filter { $0 is FilmstripMouseView.MouseView }
        #expect(!views.isEmpty)
        for view in views {
            #expect(view.trackingAreas.contains { $0.options.contains(.mouseMoved) }, "a strip has no tracking area for the pointer")
        }
        let strip = try #require(views.first)
        let event = try #require(NSEvent.mouseEvent(
            with: .mouseMoved, location: strip.convert(CGPoint(x: strip.bounds.width * 0.4, y: 10), to: nil), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: harness.window.windowNumber, context: nil, eventNumber: 0,
            clickCount: 0, pressure: 0
        ))
        strip.mouseMoved(with: event)
        try await harness.settle(200)
        #expect(skim.isActive, "moving over the clip didn't skim it")
    }

    /// The browser's first strip, in the harness's coordinates: its own
    /// bounds, which `visibleRect` goes past.
    private func firstStrip(in harness: EventHarness) throws -> CGRect {
        let root = try #require(harness.window.contentView)
        let strip = try #require(all(root).first { $0 is FilmstripMouseView.MouseView && $0.window != nil })
        let rect = strip.convert(strip.bounds, to: nil)
        return CGRect(x: rect.minX, y: harness.window.frame.height - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Moves the pointer onto the browser's first strip, and skims its clip.
    private func skimFirstStrip(in harness: EventHarness, _ skim: BrowserSkim) throws {
        let strip = try firstStrip(in: harness)
        harness.mouse(.mouseMoved, at: CGPoint(x: strip.minX + strip.width * 0.4, y: strip.midY))
        try #require(skim.isActive, "moving over the clip didn't skim it")
    }

    /// A freeze frame just made is gone to even when the browser is told of
    /// it before it has the project with it in, as it is made from the
    /// timeline: it stayed where it was.
    @Test func aFreezeFrameIsGoneToOnceItIsThere() async throws {
        let movie = FileManager.default.temporaryDirectory.appending(path: "amv-freeze-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: movie) }
        func still(_ name: String) -> MediaClip {
            MediaClip(
                name: name, kind: .image, url: URL(filePath: "/nonexistent/\(name).png"), duration: MediaClip.stillLength,
                frameRate: 0, colorSpace: .rec709, codecName: "PNG"
            )
        }
        let (harness, _, _, state) = try await editor(movie) { project in
            for index in 0..<60 { project.addMedia(still("Still \(index)")) }
        }
        func lists() throws -> [NSScrollView] {
            all(try #require(harness.window.contentView)).compactMap { $0 as? NSScrollView }.filter { ($0.documentView?.frame.height ?? 0) > 2000 }
        }
        let list = try #require(try lists().first)
        #expect(list.contentView.bounds.minY < 1)
        let freeze = still("Freeze")
        NotificationCenter.default.post(name: .revealInBrowser, object: MediaPiece(assetID: freeze.id, start: .zero, end: freeze.duration))
        try await harness.settle(100)
        #expect(list.contentView.bounds.minY < 1)
        state.value.addFreezeFrame(freeze)
        // It is listed last.
        try await waitUntil("the freeze frame") {
            list.contentView.bounds.minY > (list.documentView?.frame.height ?? 0) - list.contentView.bounds.height * 1.5
        }
    }

    /// A place over the timeline's tracks, in the harness's coordinates.
    private func tracksPoint(in harness: EventHarness) throws -> CGPoint {
        let root = try #require(harness.window.contentView)
        let monitor = try #require(all(root).first { $0 is TimelineInputMonitor.MonitorView && $0.window != nil })
        let rect = monitor.convert(monitor.bounds, to: nil)
        return CGPoint(x: rect.minX + 500, y: harness.window.frame.height - rect.midY)
    }

    /// Skimming a clip and then the timeline shows the timeline: the
    /// browser's clip stayed over it, so the timeline seemed not to skim,
    /// whenever SwiftUI didn't say the pointer had left the browser (F253).
    @Test func skimmingTheTimelineAfterAClipShowsTheTimeline() async throws {
        InactiveMouse.install(isActive: { true }, comeForward: { _ in })
        defer { InactiveMouse.uninstall() }
        let movie = FileManager.default.temporaryDirectory.appending(path: "amv-hover-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: movie) }
        let (harness, skim, playback, _) = try await editor(movie)
        try await waitUntil("the editor's player") { playback.player.currentItem != nil }

        for _ in 0..<2 {
            try skimFirstStrip(in: harness, skim)
            harness.mouse(.mouseMoved, at: try tracksPoint(in: harness))
            #expect(playback.skimTime != nil, "moving over the tracks didn't skim them")
            #expect(!skim.isActive, "the browser's clip is still over the timeline's picture")
        }

        // With the browser's skimming off, a frame clicked is kept as the
        // pointer leaves, until the timeline is skimmed.
        let defaults = UserDefaults.standard, remembered = defaults.object(forKey: Preferences.browserSkimming)
        try skimFirstStrip(in: harness, skim)
        defaults.set(false, forKey: Preferences.browserSkimming)
        defer { defaults.set(remembered, forKey: Preferences.browserSkimming) }
        try await harness.settle()
        harness.mouse(.mouseMoved, at: CGPoint(x: 800, y: 250))
        #expect(skim.isActive, "the frame clicked didn't stay as the pointer left")
        harness.mouse(.mouseMoved, at: try tracksPoint(in: harness))
        #expect(!skim.isActive, "the browser's clip is still over the timeline's picture")
    }

    /// Leaving the browser for anywhere else in the window ends its skim,
    /// heard from the moves themselves.
    @Test func leavingTheBrowserEndsItsSkim() async throws {
        InactiveMouse.install(isActive: { true }, comeForward: { _ in })
        defer { InactiveMouse.uninstall() }
        let movie = FileManager.default.temporaryDirectory.appending(path: "amv-hover-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: movie) }
        let (harness, skim, _, _) = try await editor(movie)

        try skimFirstStrip(in: harness, skim)
        let strip = try firstStrip(in: harness)
        // Beside the strip, in the browser still: kept.
        harness.mouse(.mouseMoved, at: CGPoint(x: strip.midX, y: strip.minY - 6))
        #expect(skim.isActive, "moving between clips ended the skim")
        harness.mouse(.mouseMoved, at: CGPoint(x: 800, y: 250))
        #expect(!skim.isActive, "the clip is still shown with the pointer over the viewer")
    }

    /// `view`, in the harness's coordinates.
    private func place(of view: NSView, in harness: EventHarness) -> CGRect {
        let rect = view.convert(view.bounds, to: nil)
        return CGRect(x: rect.minX, y: harness.window.frame.height - rect.maxY, width: rect.width, height: rect.height)
    }

    /// The editor with a movie, a still, a star, text and a pattern, and
    /// where the pointer goes for each after the movie.
    private func editorWithAssets(
        in folder: URL
    ) async throws -> (harness: EventHarness, skim: BrowserSkim, playback: PlaybackModel, still: CGRect, tiles: [CGRect]) {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let png = folder.appending(path: "still.png")
        let context = try #require(CGContext(
            data: nil, width: 64, height: 36, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(srgbRed: 1, green: 0.5, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 36))
        let picture = NSBitmapImageRep(cgImage: try #require(context.makeImage()))
        try #require(picture.representation(using: .png, properties: [:])).write(to: png)
        let (harness, skim, playback, _) = try await editor(folder.appending(path: "movie.mov")) { project in
            project.addMedia(MediaClip(
                name: "Still", kind: .image, url: png, duration: MediaClip.stillLength, frameRate: 0, colorSpace: .rec709, codecName: "PNG"
            ))
            let main = project.rootTimelineID
            let added = project.addShapeLayer(.star, to: main)
            let star = try #require(added)
            project.addShapeLayer(.text, to: main)
            let made = project.addNewPattern(like: main)
            let pattern = try #require(made)
            _ = project.addCopy(ofShapes: star.clipID, in: main, to: pattern, from: .zero, beside: nil)
        }
        try await waitUntil("the editor's player") { playback.player.currentItem != nil }
        let views = all(try #require(harness.window.contentView)).filter { $0.window != nil }
        let strips = views.filter { $0 is FilmstripMouseView.MouseView }.map { place(of: $0, in: harness) }
        let tiles = views.filter { $0 is TilePointer.PointerView }.map { place(of: $0, in: harness) }
        // The star, its copy in the pattern, the text and the pattern.
        try #require(strips.count == 2 && tiles.count == 4, "\(strips.count) strips and \(tiles.count) tiles")
        // In the browser's order: the still after the movie.
        let still = try #require(strips.max { ($0.minY, $0.minX) < ($1.minY, $1.minX) })
        return (harness, skim, playback, still, tiles)
    }

    private func hasOneFrame(_ target: BrowserSkim.Target) -> Bool { target.seconds * target.frameRate < 1.5 }

    private func across(_ rect: CGRect, _ fraction: CGFloat) -> CGPoint { CGPoint(x: rect.minX + rect.width * fraction, y: rect.midY) }

    /// Everything else in the Assets tab is shown by the pointer as clips
    /// are: moving across it is time in it, and leaving it for the viewer or
    /// the timeline ends it.
    @Test func everyAssetIsSkimmedByThePointer() async throws {
        InactiveMouse.install(isActive: { true }, comeForward: { _ in })
        defer { InactiveMouse.uninstall() }
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-assets-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let (harness, skim, playback, still, tiles) = try await editorWithAssets(in: folder)

        harness.mouse(.mouseMoved, at: across(still, 0.5))
        #expect(skim.target?.isStill == true && skim.target?.name == "Still")
        try await waitUntil("the still read for the viewer") { FrameThumbnails.keptStill(folder.appending(path: "still.png")) != nil }
        let host = try #require(harness.window.contentView)
        // The middle of the viewer, which nothing but the still colors.
        try await waitUntil("the still drawn in the viewer") {
            guard let drawn = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return false }
            host.cacheDisplay(in: host.bounds, to: drawn)
            let scale = drawn.pixelsWide / Int(host.bounds.width)
            guard let color = drawn.colorAt(x: 510 * scale, y: 300 * scale)?.usingColorSpace(.sRGB) else { return false }
            return color.redComponent > 0.8 && color.blueComponent < 0.3
        }
        harness.keepPicture("still-skimmed")

        var seen: Set<AnyHashable> = [], oneFrame = 0
        for tile in tiles {
            harness.mouse(.mouseMoved, at: across(tile, 0.25))
            let target = try #require(skim.target, "a tile isn't skimmed")
            #expect(!target.isStill)
            seen.insert(target.item)
            if hasOneFrame(target) { oneFrame += 1 }
            let early = skim.seconds
            harness.mouse(.mouseMoved, at: across(tile, 0.75))
            #expect(skim.target?.item == target.item)
            // A pattern with nothing moving is one frame, and so is the
            // star's copy in it.
            if hasOneFrame(target) {
                #expect(skim.seconds == 0)
            } else {
                #expect(skim.seconds > early && skim.seconds < target.seconds)
            }
            try await waitUntil("\(target.name) drawn for the viewer") { skim.player.currentItem?.videoComposition != nil }
        }
        #expect(seen.count == 4)
        #expect(oneFrame == 2)
        #expect(seen.count { $0.base is ShapeTileID } == 3 && seen.count { $0.base is TimelineStripID } == 1)

        harness.mouse(.mouseMoved, at: CGPoint(x: 800, y: 250))
        #expect(!skim.isActive, "a tile is still shown with the pointer over the viewer")
        harness.mouse(.mouseMoved, at: across(tiles[0], 0.5))
        #expect(skim.isActive)
        harness.mouse(.mouseMoved, at: try tracksPoint(in: harness))
        #expect(!skim.isActive && playback.skimTime != nil)
    }

    /// A tile clicked keeps its picture in the viewer though the keys go
    /// from the list to it, the Option-arrows step through it, and with
    /// skimming off a click shows the frame clicked, which stays.
    @Test func aTileClickedStaysShownAndIsSteppedThrough() async throws {
        InactiveMouse.install(isActive: { true }, comeForward: { _ in })
        defer { InactiveMouse.uninstall() }
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-assets-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let (harness, skim, _, _, tiles) = try await editorWithAssets(in: folder)
        let right = String(UnicodeScalar(NSRightArrowFunctionKey)!)
        let defaults = UserDefaults.standard, remembered = defaults.object(forKey: Preferences.browserSkimming)
        defer { defaults.set(remembered, forKey: Preferences.browserSkimming) }

        for skimming in [true, false] {
            defaults.set(skimming, forKey: Preferences.browserSkimming)
            try await harness.settle()
            for tile in tiles {
                // From the list, which has the keys before each click.
                try await harness.click(at: CGPoint(x: tile.midX, y: tiles.map(\.maxY).max()! + 60))
                skim.end()
                harness.mouse(.mouseMoved, at: across(tile, 0.5))
                #expect(skim.isActive == skimming)
                try await harness.click(at: across(tile, 0.5))
                try await harness.settle(Int(NSEvent.doubleClickInterval * 1000) + 100)
                let target = try #require(skim.target, "the click ended the skim, with skimming \(skimming)")
                #expect(skim.seconds > 0 || hasOneFrame(target))

                let before = skim.seconds
                harness.key(code: 124, characters: right, flags: [.option, .function, .numericPad])
                try await harness.settle()
                #expect(abs(skim.seconds - before - 1 / target.frameRate) < 1e-6, "\(target.name) from \(before) to \(skim.seconds)")
                if !skimming {
                    harness.mouse(.mouseMoved, at: CGPoint(x: 800, y: 250))
                    #expect(skim.isActive, "the frame clicked didn't stay as the pointer left")
                }
                harness.escape()
                try await harness.settle()
                #expect(!skim.isActive, "Escape didn't stop skimming")
            }
        }
    }

    /// With the browser active the arrows are its, in the whole editor:
    /// the timeline's playhead stays where it is.
    @Test func theArrowsLeaveThePlayheadWithTheBrowserActive() async throws {
        InactiveMouse.install(isActive: { true }, comeForward: { _ in })
        defer { InactiveMouse.uninstall() }
        let movie = FileManager.default.temporaryDirectory.appending(path: "amv-hover-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: movie) }
        let (harness, _, playback, _) = try await editor(movie)
        let strip = try #require(try strips(in: harness).first)
        let right = String(UnicodeScalar(NSRightArrowFunctionKey)!)
        let pastDoubleClick = Int(NSEvent.doubleClickInterval * 1000) + 300

        // With the timeline active it steps a frame.
        try await harness.click(at: CGPoint(x: 900, y: Self.size.height - 60))
        try await harness.settle(pastDoubleClick)
        let start = playback.currentTime
        harness.key(code: 124, characters: right)
        try await harness.settle(400)
        #expect(playback.currentTime > start)

        // A strip, and the room above the strips (never the bar over them,
        // whose Import button opens a file panel the run would wait on).
        for (name, point) in [("strip", CGPoint(x: strip.minX + 6, y: strip.midY)), ("room above the strips", CGPoint(x: 130, y: strip.minY - 6))] {
            try await harness.click(at: point)
            try await harness.settle(pastDoubleClick)
            let before = playback.currentTime
            harness.key(code: 124, characters: right)
            try await harness.settle(400)
            #expect(playback.currentTime == before, "Right Arrow moved the playhead after a click on the browser's \(name)")
        }
    }
}
}
