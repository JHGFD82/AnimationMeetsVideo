import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// Clips put in a new timeline, which is then named at once in the
/// browser, in the whole editor (run with `UI_EVENTS=1`).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct TimelineNamingEventTests {
    @MainActor
    private final class Menu {
        var clip: ClipActions?
    }

    private struct Host: View {
        @Bindable var state: ProjectState
        let history: ProjectHistory
        let menu: Menu
        @State private var analysis = AssetAnalysis()
        @State private var replacement = MediaReplacementController()
        @State private var memory = TimelineViewMemory()
        @FocusedValue(\.clipActions) private var clip

        var body: some View {
            EditorView(
                project: $state.value, history: history, analysis: analysis, replacement: replacement, packageURL: nil, viewMemory: memory
            )
            .equatable()
            .environment(state)
            .onChange(of: clip, initial: true) { _, clip in menu.clip = clip }
        }
    }

    /// From the Assets tab, in either layout: its name is being edited, all
    /// of it selected, so typing replaces it; the timeline worked in stays
    /// open, with the new clip selected in it.
    @Test(arguments: TimelinesLayout.allCases) func aNewTimelineOfClipsIsNamedAtOnce(layout: TimelinesLayout) async throws {
        let defaults = UserDefaults.standard
        let kept = [Preferences.browserTab, Preferences.timelinesLayout].map { ($0, defaults.object(forKey: $0)) }
        defer { for (key, value) in kept { defaults.set(value, forKey: key) } }
        defaults.set(BrowserTab.clips.rawValue, forKey: Preferences.browserTab)
        defaults.set(layout.rawValue, forKey: Preferences.timelinesLayout)

        let state = ProjectState(.empty)
        let history = ProjectHistory(project: state.value)
        history.current = { state.value }
        history.restore = { state.value = $0 }
        let menu = Menu()
        let harness = EventHarness(Host(state: state, history: history, menu: menu), size: CGSize(width: 1300, height: 900))
        try await harness.settle(400)
        var project = EditingProject.empty
        let main = project.rootTimelineID
        // More in it than the list has room for, the new one after them all.
        var takes = TimelineLayer(customName: nil, kind: .video, clips: [])
        for number in 1...30 {
            let take = project.addTimeline(name: "Take \(number)", frameSize: CGSize(width: 1920, height: 1080), frameRate: 24, colorSpace: .rec709)
            project.addShapeLayer(.solid, to: take)
            takes.clips.append(TimelineClip(
                source: .timeline(take), startOffset: CMTime(value: CMTimeValue(number), timescale: 1),
                trimStart: .zero, trimEnd: CMTime(value: 1, timescale: 1)
            ))
        }
        let shape = project.addShapeLayer(.star, to: main), words = project.addShapeLayer(.text, to: main)
        let clips: Set<UUID> = [try #require(shape).clipID, try #require(words).clipID]
        project.timelines[0].layers.insert(takes, at: 0)
        state.value = project
        try await harness.settle(800)

        // The timeline's clips, for the Clip menu to act on.
        harness.key(code: 0, characters: "a", flags: .command)
        try await waitUntil("the clips to be selected") { menu.clip?.state.clips .isSuperset(of: clips) == true }
        let steps = history.stepsRegistered
        try #require(menu.clip).nest(clips)
        defer { harness.keepPicture("timeline-naming-end-\(layout.rawValue)") }
        try await waitUntil("a name being edited; \(String(describing: harness.window.firstResponder))", limit: .seconds(10)) { harness.window.firstResponder is NSTextView }
        let made = try #require(state.value.timelines.last)
        #expect(made.name == "Nested 1" && defaults.string(forKey: Preferences.browserTab) == BrowserTab.timelines.rawValue)
        harness.keepPicture("timeline-naming-\(layout.rawValue)")
        let field = try #require(harness.window.firstResponder as? NSTextView)
        try await waitUntil("all of it selected") { field.string == "Nested 1" && field.selectedRange().length == 8 }
        #expect(!field.visibleRect.isEmpty, "the name isn't scrolled to")
        // Past the time in which a second edit joins the first's step.
        try await harness.settle(Int(ProjectHistory.coalescingInterval * 1000) + 200)
        field.insertText("Chorus", replacementRange: field.selectedRange())
        harness.key(code: 36, characters: "\r")
        try await waitUntil("the timeline to be renamed") { state.value.timeline(id: made.id)?.name == "Chorus" }

        // Still in the timeline they were in, which plays it as one clip.
        let placed = try #require(state.value.timeline(id: main)?.layers.flatMap(\.clips).first { $0.source == .timeline(made.id) })
        #expect(menu.clip?.state.clips == [placed.id])
        // Undo takes back the name and then the timeline. Counted, since a
        // test's events don't end the undo group a step goes in.
        try await waitUntil("the two steps", limit: .seconds(10)) { history.stepsRegistered == steps + 2 }
    }
}
}
