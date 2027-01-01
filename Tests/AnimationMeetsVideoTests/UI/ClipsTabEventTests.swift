import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// The Assets tab picked from with real events (see `EventHarness`; run
/// with `UI_EVENTS=1`). What is picked is read through `onPicked`, since
/// the tab keeps its selection to itself.
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct ClipsTabEventTests {
    private static let size = CGSize(width: 320, height: 420)

    /// What was picked last, and how many items each pick left picked, to
    /// tell a click never heard from one undone.
    final class Picks {
        var value = BrowserSelection<BrowserItemID>() { didSet { counts.append(value.items.count) } }
        var counts: [Int] = []
    }

    /// One four-second video clip. Its file isn't there, which the tab
    /// lists all the same, with no pictures.
    private func project() -> (EditingProject, MediaClip) {
        let clip = MediaClip(
            name: "Picked.mov", kind: .video, url: URL(filePath: "/nonexistent/amv-picked.mov"),
            duration: CMTime(value: 4, timescale: 1), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        var project = EditingProject.empty
        project.addMedia(clip)
        return (project, clip)
    }

    private func harness(
        _ project: EditingProject, picks: Picks, access: ProjectAccess = ProjectAccess(), memory: TimelineViewMemory? = nil,
        hearsScrolledTaps: Bool = false, splitter: SceneSplitter? = nil, analysis: AssetAnalysis = AssetAnalysis()
    ) async throws -> EventHarness {
        access.value = project
        let defaults = try #require(UserDefaults(suiteName: "amv-clips-tab-events"))
        defaults.set(ThumbnailInterval.all.rawValue, forKey: Preferences.thumbnailInterval)
        defaults.set(ThumbnailSize.small.rawValue, forKey: Preferences.thumbnailSize)
        let tab = ClipsTab(
            access: access, activeTimelineID: project.rootTimelineID, selection: .constant(nil), analysis: analysis,
            replacement: MediaReplacementController(), packageURL: nil, revealing: .constant(nil), onImport: {},
            onPicked: { picks.value = $0 }
        )
        .defaultAppStorage(defaults)
        .environment(\.timelineViewMemory, memory)
        .environment(splitter)
        let harness = EventHarness(tab, size: Self.size, hearsScrolledTaps: hearsScrolledTaps)
        try await harness.settle(300)
        return harness
    }

    /// The clip's strip, in the harness's top-left coordinates.
    private func stripFrame(in harness: EventHarness) throws -> CGRect {
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let root = try #require(harness.window.contentView)
        let strip = try #require(all(root).first { $0 is FilmstripMouseView.MouseView })
        let rect = strip.convert(strip.bounds, to: nil)
        return CGRect(x: rect.minX, y: harness.window.frame.height - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Past the wait a single click has while a double-click is still
    /// possible, with room for the redraw.
    private var pastDoubleClick: Int { Int(NSEvent.doubleClickInterval * 1000) + 300 }

    // A click picks the whole clip, and it stays picked: the list's own
    // click, for picking nothing off the clips, heard the same click once
    // it was clear it wasn't a double-click, and dropped the clip again.
    @Test func aClickOnAStripSelectsTheClipAndKeepsIt() async throws {
        let (project, clip) = project()
        let picks = Picks()
        let harness = try await harness(project, picks: picks)
        let strip = try stripFrame(in: harness)

        try await harness.click(at: CGPoint(x: strip.minX + 30, y: strip.midY))
        try await harness.settle(pastDoubleClick)
        #expect(picks.value.items == [.asset(clip.id)], "picked counts \(picks.counts); \(harness.delivered)")
        #expect(picks.value.range == nil)
    }

    /// A double-click on a video opens it in Split Scenes.
    @Test func aDoubleClickOnAStripOpensSplitScenes() async throws {
        let (project, clip) = project()
        let splitter = SceneSplitter()
        let harness = try await harness(project, picks: Picks(), splitter: splitter)
        let strip = try stripFrame(in: harness)
        try await harness.click(at: CGPoint(x: strip.minX + 30, y: strip.midY))
        #expect(!splitter.isOpen)
        try await harness.settle(pastDoubleClick)
        try await harness.doubleClick(at: CGPoint(x: strip.minX + 30, y: strip.midY))
        try await waitUntil("Split Scenes to open; \(harness.delivered)") { splitter.isOpen }
        #expect(splitter.focus?.assetID == clip.id)
        splitter.close()
    }

    /// A click on a scene closes the splitter; one on an episode's name
    /// leaves it open, to go on with that episode.
    @Test func aClickOnASceneClosesTheSplitter() async throws {
        var (project, clip) = project()
        project.editScenesFollowingClips(ofAsset: clip.id, track: nil) { $0.addCut(at: CMTime(value: 2, timescale: 1)) }
        let analysis = AssetAnalysis()
        let track = ChangeScoreTrack(timescale: 24, times: (0..<96).map(Int64.init), scores: Array(repeating: 2, count: 96))
        analysis.reset(tracks: [clip.id: track], sources: AnalysisSources(scores: [clip.id: FileStamp(byteCount: 100, modified: 1)]))
        let picks = Picks(), splitter = SceneSplitter()
        splitter.sceneTracks = { analysis.tracks }
        splitter.update(project: project)
        let harness = try await harness(project, picks: picks, hearsScrolledTaps: true, splitter: splitter, analysis: analysis)
        defer { splitter.close() }
        splitter.openForPreview(SceneSplitter.Focus(assetID: clip.id, start: .zero, end: clip.duration))
        let strip = try stripFrame(in: harness)

        // The file's name is over its first scene.
        var name = CGPoint(x: strip.minX + 30, y: strip.minY - 4)
        while picks.value.items.count != 2, name.y > strip.minY - 60 {
            try await harness.click(at: name)
            try await harness.settle(pastDoubleClick)
            if picks.value.items.count != 2 { splitter.openForPreview(SceneSplitter.Focus(assetID: clip.id, start: .zero, end: clip.duration)) }
            name.y -= 6
        }
        #expect(picks.value.items.count == 2)
        #expect(splitter.isOpen)

        // The strip is AppKit's, and hears its own presses.
        harness.hearScrolledTaps(false)
        try await harness.click(at: CGPoint(x: strip.minX + 30, y: strip.midY))
        #expect(picks.value.items.count == 1)
        #expect(!splitter.isOpen)
    }

    /// A scene picked in the splitter is picked in the browser, and so are
    /// both halves once it is split there.
    @Test func whatIsPickedInTheSplitterIsPickedInTheBrowser() async throws {
        var (project, clip) = project()
        let half = CMTimeMultiplyByRatio(clip.duration, multiplier: 1, divisor: 2)
        project.editScenesFollowingClips(ofAsset: clip.id, track: nil) { $0.addCut(at: half) }
        // A video is listed by its scenes only once its scores are in.
        let analysis = AssetAnalysis()
        let track = ChangeScoreTrack(timescale: 24, times: (0..<96).map(Int64.init), scores: Array(repeating: 2, count: 96))
        analysis.reset(tracks: [clip.id: track], sources: AnalysisSources(scores: [clip.id: FileStamp(byteCount: 100, modified: 1)]))
        let picks = Picks(), access = ProjectAccess(), splitter = SceneSplitter()
        splitter.sceneTracks = { analysis.tracks }
        let harness = try await harness(project, picks: picks, access: access, splitter: splitter, analysis: analysis)
        splitter.onEdit = { change in
            change(&access.value)
            splitter.update(project: access.value)
        }
        splitter.update(project: project)
        splitter.openForPreview(SceneSplitter.Focus(assetID: clip.id, start: .zero, end: clip.duration))
        defer { splitter.close() }
        let second = BrowserItemID.scene(asset: clip.id, scene: SceneRange(start: half, end: clip.duration, origin: .manual).id)
        splitter.click(atSeconds: half.seconds * 1.5)
        try await waitUntil("the scene to be picked") {
            picks.value.items == [second]
        }
        splitter.split()
        try await waitUntil("both halves to be picked; \(picks.value.items)") { picks.value.items.count == 2 }
        #expect(picks.value.items.contains(second))
        try await harness.settle(200)
        #expect(picks.value.items.count == 2 && splitter.selection.items.count == 2)
    }

    /// Sorted by series, a click on a series' heading picks every file in
    /// it, and they stay picked: the list's own click, for picking nothing,
    /// mustn't hear the same click once it's clear it wasn't a double one.
    /// SwiftUI's text has no view to find, so the click steps up from the
    /// first clip's thumbnail, past its title, until it lands on the
    /// heading.
    @Test func aClickOnASeriesHeadingSelectsItsFiles() async throws {
        var (project, first) = project()
        var second = first
        second.id = UUID()
        second.name = "Second.mov"
        project.addMedia(second)
        project.editInfo(ofAssets: [first.id, second.id], MediaInfoBulkEdit(series: .set("Show"), episodesFrom: 1))
        let defaults = try #require(UserDefaults(suiteName: "amv-clips-tab-events"))
        defaults.set(BrowserSort.episode.rawValue, forKey: Preferences.browserSort)
        defer { defaults.removeObject(forKey: Preferences.browserSort) }
        let picks = Picks()
        let harness = try await harness(project, picks: picks, hearsScrolledTaps: true)
        let strip = try stripFrame(in: harness)
        let both: Set<BrowserItemID> = [.asset(first.id), .asset(second.id)]

        var y = strip.minY - 24
        while picks.value.items != both, y > strip.minY - 110 {
            try await harness.click(at: CGPoint(x: strip.minX + 20, y: y))
            try await harness.settle(pastDoubleClick)
            y -= 6
        }
        #expect(picks.value.items == both, "picked counts \(picks.counts); \(harness.delivered)")
    }

    /// From a clip, Left goes out to its series' heading, then closes it,
    /// and Right opens it again; Down goes on through the clips under it.
    @Test func theArrowsCloseAndOpenASeries() async throws {
        var (project, first) = project()
        var second = first
        second.id = UUID()
        second.name = "Second.mov"
        project.addMedia(second)
        project.editInfo(ofAssets: [first.id, second.id], MediaInfoBulkEdit(series: .set("Show"), episodesFrom: 1))
        let picks = Picks()
        // What is closed, as it is kept with the project's view.
        let memory = TimelineViewMemory()
        func closed() -> Set<String> { memory.state.browser.collapsedGroups }
        let harness = try await harness(project, picks: picks, memory: memory)
        let strip = try stripFrame(in: harness)
        let both: Set<BrowserItemID> = [.asset(first.id), .asset(second.id)]
        func press(_ code: UInt16, _ character: String) {
            harness.key(code: code, characters: character)
            harness.key(code: code, characters: character, type: .keyUp)
        }
        let left = (UInt16(123), "\u{F702}"), right = (UInt16(124), "\u{F703}"), down = (UInt16(125), "\u{F701}")

        try await harness.click(at: CGPoint(x: strip.minX + 30, y: strip.midY))
        try await waitUntil("the clip to be picked") { picks.value.items.count == 1 }
        // Side by side, Left goes along the row to the first, then out.
        press(left.0, left.1)
        try await harness.settle(200)
        if picks.value.items.count == 1 { press(left.0, left.1) }
        try await waitUntil("the series to be picked") { picks.value.items == both }
        #expect(closed().isEmpty)
        press(left.0, left.1)
        try await waitUntil("the series to close") { closed().count == 1 }
        try await harness.settle(300)
        if let content = harness.window.contentView { try SnapshotSupport.capture(content, "clips-tab-series-closed") }
        #expect(picks.value.items == both)
        press(right.0, right.1)
        try await waitUntil("the series to open") { closed().isEmpty }
        press(down.0, down.1)
        try await waitUntil("the first clip to be picked") { picks.value.items == [.asset(first.id)] }
    }

    /// Command-K, with a clip picked, opens the keyword editor over the
    /// filter bar: the keyboard path to keywords.
    @Test func commandKOpensTheKeywordEditor() async throws {
        let (project, clip) = project()
        let picks = Picks()
        let harness = try await harness(project, picks: picks)
        let strip = try stripFrame(in: harness)
        func popoverShown() -> Bool {
            NSApp.windows.contains { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }
        }

        try await harness.click(at: CGPoint(x: strip.minX + 30, y: strip.midY))
        try await harness.settle(pastDoubleClick)
        #expect(picks.value.items == [.asset(clip.id)])
        #expect(!popoverShown())
        harness.key(code: 40, characters: "k", flags: .command)
        try await harness.settle(500)
        #expect(popoverShown(), "\(harness.delivered)")
        harness.escape()
    }

    /// Letters typed into the info popover's fields are the field's: E
    /// put the clip in the timeline instead of into the description, since
    /// the list's keys hear presses from the popover over it.
    @Test func typingInTheInfoEditorLeavesTheTimelineAlone() async throws {
        let (project, clip) = project()
        let picks = Picks()
        let access = ProjectAccess()
        let harness = try await harness(project, picks: picks, access: access)
        let strip = try stripFrame(in: harness)
        try await harness.click(at: CGPoint(x: strip.minX + 30, y: strip.midY))
        try await harness.settle(pastDoubleClick)
        #expect(picks.value.items == [.asset(clip.id)])

        // The info button beside the clip's name, above its strip: SwiftUI
        // draws it with no view of its own to find, and builds no
        // accessibility tree here, so the line is felt along for it.
        func popoverWindow() -> NSWindow? {
            NSApp.windows.first { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }
        }
        var opened: NSWindow?
        search: for y in stride(from: strip.minY - 4, through: max(strip.minY - 40, 0), by: -6) {
            for x in stride(from: strip.minX, through: strip.maxX, by: 6) {
                harness.mouse(.leftMouseDown, at: CGPoint(x: x, y: y))
                harness.mouse(.leftMouseUp, at: CGPoint(x: x, y: y))
                try await harness.settle(30)
                if let window = popoverWindow() { opened = window; break search }
            }
        }
        try await harness.settle(300)
        let popover = try #require(opened ?? popoverWindow(), "no info button found above the strip at \(strip)")
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let popoverRoot = try #require(popover.contentView)
        let fields = all(popoverRoot).compactMap { $0 as? NSTextField }
        let prompt = "What happens in it"
        let fieldFound = fields.first { $0.placeholderString == prompt || $0.placeholderAttributedString?.string == prompt }
        let field = try #require(fieldFound, "fields: \(fields.map { $0.placeholderString ?? $0.placeholderAttributedString?.string ?? "-" })")
        popover.makeKey()
        #expect(popover.makeFirstResponder(field))
        try await harness.settle(200)

        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: popover.windowNumber, context: nil, characters: "e", charactersIgnoringModifiers: "e",
            isARepeat: false, keyCode: 14
        ))
        NSApp.sendEvent(event)
        try await harness.settle(300)
        let timeline = try #require(access.value.timeline(id: access.value.rootTimelineID))
        #expect(timeline.layers.allSatisfy { $0.clips.isEmpty }, "the timeline has \(timeline.layers.map(\.clips.count)) clips")
        #expect(field.stringValue == "e")
        popover.close()
    }

    /// A keyword dragged from the keyword list onto a strip goes on all of
    /// the clip; onto a clip with a range picked, on only the range. The
    /// drag is handed to the strip's view as AppKit would hand it.
    @Test func aKeywordDroppedOnAStripTagsTheClipOrItsRange() async throws {
        let (project, clip) = project()
        let picks = Picks()
        let access = ProjectAccess()
        let harness = try await harness(project, picks: picks, access: access)
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let root = try #require(harness.window.contentView)
        let target = try #require(all(root).first { $0 is FilmstripMouseView.MouseView })
        func drop(_ name: String) -> Bool {
            let drag = FakeDraggingInfo(name, type: KeywordDrag.type, in: harness.window)
            #expect(target.draggingEntered(drag) == .copy)
            return target.performDragOperation(drag)
        }

        // Text from elsewhere isn't a keyword.
        let text = FakeDraggingInfo("beach", type: .string, in: harness.window)
        #expect(target.draggingEntered(text) == [])

        #expect(drop("beach"))
        try await harness.settle(100)
        #expect(access.value.mediaClip(id: clip.id)?.keywords == [ClipKeyword(name: "beach", ranges: nil)])

        let strip = try stripFrame(in: harness)
        let from = CGPoint(x: strip.minX + 10, y: strip.midY), to = CGPoint(x: strip.minX + 60, y: strip.midY)
        try await harness.press(at: from, dragTo: to)
        harness.mouse(.leftMouseUp, at: to)
        try await harness.settle(pastDoubleClick)
        let range = try #require(picks.value.range)
        #expect(drop("jump"))
        try await harness.settle(100)
        let jump = try #require(access.value.mediaClip(id: clip.id)?.keyword(named: "jump")?.ranges)
        #expect(jump.count == 1)
        #expect(abs(jump[0].start.seconds - range.start) < 0.01 && abs(jump[0].end.seconds - range.end) < 0.01)
    }

    /// A keyword dropped on one of several clips selected goes on them
    /// all; dropped on a clip outside the selection, on that one only.
    @Test func aKeywordDroppedOnASelectionTagsEveryClipInIt() async throws {
        func clip(_ name: String) -> MediaClip {
            MediaClip(
                name: name, kind: .video, url: URL(filePath: "/nonexistent/amv-\(name)"),
                duration: CMTime(value: 4, timescale: 1), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
            )
        }
        let clips = [clip("A.mov"), clip("B.mov"), clip("C.mov")]
        var project = EditingProject.empty
        for clip in clips { project.addMedia(clip) }
        let picks = Picks()
        let access = ProjectAccess()
        let harness = try await harness(project, picks: picks, access: access)
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let root = try #require(harness.window.contentView)
        // In the order drawn: by where they sit, across then down.
        let strips = all(root).filter { $0 is FilmstripMouseView.MouseView }.sorted { a, b in
            let fa = a.convert(a.bounds, to: nil), fb = b.convert(b.bounds, to: nil)
            return fa.maxY != fb.maxY ? fa.maxY > fb.maxY : fa.minX < fb.minX
        }
        try #require(strips.count == 3)
        func frame(_ view: NSView) -> CGRect {
            let rect = view.convert(view.bounds, to: nil)
            return CGRect(x: rect.minX, y: harness.window.frame.height - rect.maxY, width: rect.width, height: rect.height)
        }
        func drop(_ name: String, on view: NSView) {
            let drag = FakeDraggingInfo(name, type: KeywordDrag.type, in: harness.window)
            _ = view.draggingEntered(drag)
            _ = view.performDragOperation(drag)
        }
        func names(_ index: Int) -> [String] { access.value.mediaClip(id: clips[index].id)?.keywords.map(\.name) ?? [] }

        // A and B selected.
        try await harness.click(at: CGPoint(x: frame(strips[0]).midX, y: frame(strips[0]).midY))
        try await harness.settle(pastDoubleClick)
        try await harness.click(at: CGPoint(x: frame(strips[1]).midX, y: frame(strips[1]).midY), flags: .command)
        try await harness.settle(pastDoubleClick)
        #expect(picks.value.items == [.asset(clips[0].id), .asset(clips[1].id)])

        drop("park", on: strips[1])
        try await harness.settle(100)
        #expect(names(0) == ["park"] && names(1) == ["park"] && names(2).isEmpty)

        drop("night", on: strips[2])
        try await harness.settle(100)
        #expect(names(0) == ["park"] && names(2) == ["night"])
    }

    /// The edges of a clip selected whole drag in to pick part of it.
    @Test func draggingASelectedClipsEdgeShortensTheSelection() async throws {
        let (project, clip) = project()
        let picks = Picks()
        let harness = try await harness(project, picks: picks)
        let strip = try stripFrame(in: harness)
        try await harness.click(at: CGPoint(x: strip.midX, y: strip.midY))
        try await harness.settle(pastDoubleClick)
        #expect(picks.value.items == [.asset(clip.id)])

        let to = CGPoint(x: strip.midX, y: strip.midY)
        try await harness.press(at: CGPoint(x: strip.maxX - 3, y: strip.midY), dragTo: to)
        harness.mouse(.leftMouseUp, at: to)
        try await harness.settle(pastDoubleClick)
        let range = try #require(picks.value.range, "picked counts \(picks.counts)")
        #expect(range.start == 0)
        #expect(abs(range.end - 2) < 0.1)
    }

    @Test func aDragAcrossAStripPicksARangeThatStays() async throws {
        let (project, clip) = project()
        let picks = Picks()
        let harness = try await harness(project, picks: picks)
        let strip = try stripFrame(in: harness)

        let from = CGPoint(x: strip.minX + 10, y: strip.midY), to = CGPoint(x: strip.minX + 60, y: strip.midY)
        try await harness.press(at: from, dragTo: to)
        harness.mouse(.leftMouseUp, at: to)
        try await harness.settle(pastDoubleClick)
        let range = try #require(picks.value.range, "picked counts \(picks.counts)")
        #expect(range.item == .asset(clip.id))
        #expect(range.end > range.start)
    }
}
}
