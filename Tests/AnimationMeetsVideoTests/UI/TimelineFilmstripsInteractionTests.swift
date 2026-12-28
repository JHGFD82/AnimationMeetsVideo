import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// The Timelines tab's filmstrips skimmed and opened with real events (see
/// `EventHarness`; run with `UI_EVENTS=1`).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct TimelineFilmstripsInteractionTests {
    private static let size = CGSize(width: 400, height: 300)

    /// The Main timeline, four seconds of an adjustment clip.
    private func project() -> EditingProject {
        var project = EditingProject.empty
        let clip = TimelineClip(source: .adjustment, startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 4, timescale: 1))
        project.timelines[0].layers = [TimelineLayer(customName: nil, kind: .video, clips: [clip])]
        return project
    }

    private struct Host: View {
        let project: EditingProject
        let skim: BrowserSkim
        let onOpen: (UUID) -> Void
        /// What is picked, after each change.
        var onPicked: (BrowserSelection<UUID>) -> Void = { _ in }
        @State var picked = BrowserSelection<UUID>()
        @State var renamingID: UUID?
        @State var dropHovered: Set<TimelineDropPart> = []
        /// The timeline scrolled to as it appears.
        @State var revealing: UUID?

        var body: some View {
            TimelineFilmstrips(
                project: project, activeTimelineID: project.rootTimelineID, order: project.timelines.map(\.id),
                picked: $picked, renamingID: $renamingID, dropHovered: $dropHovered,
                onOpen: onOpen, onRename: { _, _ in }, onEmbedInto: { _, _ in false },
                onEmbed: { _ in }, onDuplicate: { _ in }, onDelete: { _ in }, onFindAll: { _ in },
                revealing: $revealing, menu: { _ in AnyView(EmptyView()) }
            )
            .environment(skim)
            .onChange(of: picked, initial: true) { _, picked in onPicked(picked) }
        }
    }

    /// The strip's mouse view. The harness's borderless window never
    /// becomes key, so its tracking area, active only in the key window,
    /// doesn't see the pointer: moves are handed to it as that would.
    private func stripView(in harness: EventHarness) throws -> NSView {
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let root = try #require(harness.window.contentView)
        return try #require(all(root).first { $0 is FilmstripMouseView.MouseView })
    }

    private func event(_ type: NSEvent.EventType, at x: CGFloat, over view: NSView, in harness: EventHarness) throws -> NSEvent {
        let rect = view.convert(view.bounds, to: nil)
        return try #require(NSEvent.mouseEvent(
            with: type, location: NSPoint(x: rect.minX + x, y: rect.midY), modifierFlags: [], timestamp: 0,
            windowNumber: harness.window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
        ))
    }

    @Test func aTimelineOpenedFromItsStripIsntSkimmedUntilThePointerLeaves() async throws {
        let project = project()
        let skim = BrowserSkim()
        defer { skim.end() }
        var opened: [UUID] = []
        // As the editor does, opening ends the skim.
        let harness = EventHarness(Host(project: project, skim: skim) { opened.append($0); skim.end() }, size: Self.size)
        try await harness.settle()
        let strip = try stripView(in: harness)

        strip.mouseMoved(with: try event(.mouseMoved, at: 20, over: strip, in: harness))
        try await harness.settle()
        #expect(skim.isActive)

        let rect = strip.convert(strip.bounds, to: nil)
        try await harness.doubleClick(at: CGPoint(x: rect.minX + 20, y: harness.window.frame.height - rect.midY))
        #expect(opened == [project.rootTimelineID])
        #expect(!skim.isActive)

        // Still over the strip: no skim.
        strip.mouseMoved(with: try event(.mouseMoved, at: 60, over: strip, in: harness))
        try await harness.settle()
        #expect(!skim.isActive)

        // Out and back in, it skims again.
        strip.mouseExited(with: try event(.mouseMoved, at: 200, over: strip, in: harness))
        strip.mouseMoved(with: try event(.mouseMoved, at: 20, over: strip, in: harness))
        try await harness.settle()
        #expect(skim.isActive)
    }

    /// A strip with something drawn over it, as a designer's card or a
    /// popover is over the browser, doesn't hear the pointer; uncovered, it
    /// does again.
    @Test func aCoveredStripIsntSkimmed() async throws {
        struct Covered: View {
            let project: EditingProject
            let skim: BrowserSkim
            let cover: Cover

            var body: some View {
                Host(project: project, skim: skim, onOpen: { _ in })
                    .overlay {
                        if cover.isShown { Button {} label: { Color.gray.contentShape(Rectangle()) }.buttonStyle(.plain) }
                    }
            }
        }
        let skim = BrowserSkim(), cover = Cover()
        defer { skim.end() }
        let harness = EventHarness(Covered(project: project(), skim: skim, cover: cover), size: Self.size)
        try await harness.settle()
        let strip = try stripView(in: harness)
        strip.mouseMoved(with: try event(.mouseMoved, at: 20, over: strip, in: harness))
        #expect(!skim.isActive)

        cover.isShown = false
        try await harness.settle()
        strip.mouseMoved(with: try event(.mouseMoved, at: 40, over: strip, in: harness))
        #expect(skim.isActive)
    }

    @Observable final class Cover {
        var isShown = true
    }

    /// The timeline asked for, last of many, is scrolled to as the tab
    /// comes up.
    @Test func aTimelineRevealedIsScrolledTo() async throws {
        var project = project()
        for _ in 0..<12 { project.duplicateTimeline(project.rootTimelineID) }
        let skim = BrowserSkim()
        defer { skim.end() }
        let harness = EventHarness(
            Host(project: project, skim: skim, onOpen: { _ in }, revealing: project.timelines.last?.id), size: Self.size
        )
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let root = try #require(harness.window.contentView)
        try await waitUntil("the last timeline to be scrolled to") {
            all(root).compactMap { $0 as? NSScrollView }.contains { $0.contentView.bounds.minY > 200 }
        }
    }

    /// The strip's frame in the harness's top-left coordinates.
    private func stripFrame(in harness: EventHarness) throws -> CGRect {
        let strip = try stripView(in: harness)
        let rect = strip.convert(strip.bounds, to: nil)
        return CGRect(x: rect.minX, y: harness.window.frame.height - rect.maxY, width: rect.width, height: rect.height)
    }

    /// A harness over the Main timeline whose picks land in `picks`.
    private func pickingHarness(_ project: EditingProject, skim: BrowserSkim, picks: Picks) async throws -> EventHarness {
        let harness = EventHarness(
            Host(project: project, skim: skim, onOpen: { _ in }, onPicked: { picks.value = $0 }), size: Self.size
        )
        try await harness.settle()
        return harness
    }

    /// What is picked now, and how many items each change left picked, to
    /// tell a click never heard from one undone.
    @MainActor final class Picks {
        var value = BrowserSelection<UUID>() { didSet { counts.append(value.items.count) } }
        var counts: [Int] = []
    }

    // A click selects the whole timeline and it stays selected: the list's
    // own tap, which picks nothing for a click off the timelines, took the
    // same click and dropped it again.
    @Test func aClickOnAStripSelectsTheTimelineAndKeepsIt() async throws {
        let project = project()
        let skim = BrowserSkim()
        defer { skim.end() }
        let picks = Picks()
        let harness = try await pickingHarness(project, skim: skim, picks: picks)
        let strip = try stripFrame(in: harness)

        try await harness.click(at: CGPoint(x: strip.minX + 30, y: strip.midY))
        try await harness.settle(400)
        #expect(picks.value.items == [project.rootTimelineID], "picked counts \(picks.counts); \(harness.delivered)")
        #expect(picks.value.range == nil)
    }

    @Test func aDragAcrossAStripPicksARangeThatStays() async throws {
        let project = project()
        let skim = BrowserSkim()
        defer { skim.end() }
        let picks = Picks()
        let harness = try await pickingHarness(project, skim: skim, picks: picks)
        let strip = try stripFrame(in: harness)

        let from = CGPoint(x: strip.minX + 10, y: strip.midY), to = CGPoint(x: strip.minX + 60, y: strip.midY)
        try await harness.press(at: from, dragTo: to)
        harness.mouse(.leftMouseUp, at: to)
        try await harness.settle(400)
        let range = try #require(picks.value.range)
        #expect(range.item == project.rootTimelineID)
        #expect(range.end > range.start)
    }
}
}
