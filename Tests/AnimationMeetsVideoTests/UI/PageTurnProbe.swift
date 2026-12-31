import AppKit
import AVFoundation
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// How long the main thread is held as the timeline turns a page while a
/// 24-minute episode plays (`UIResponsivenessBenchmark`'s): played up to the
/// right edge of the view and past it, at three zooms, with the next page
/// built on the way there (`TimelinePageAhead`), and from so near the edge
/// that there is hardly time to, when most of it is built at once, as every
/// page was before. The picture waits while it is held. Prints a table; nothing is asserted but that a
/// page was turned.
///
/// Runs only with `PAGE_TURN` set; takes the focus, and about a minute:
///
///     PAGE_TURN=1 swift test --filter PageTurnProbe
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["PAGE_TURN"] != nil), .eventsOneAtATime)
struct PageTurnProbe {
    @Test func turning() async throws {
        let (project, selection) = try await UIResponsivenessBenchmark.make(.episode)
        var rows: [String] = []
        for scale in [12.0, 25, 80] {
            for lead in [4.0, 0.2] { rows.append(try await turn(project, selection, pixelsPerSecond: scale, from: lead)) }
        }
        print("PageTurnProbe (ms the main thread was held at a time)")
        print("points/s  from edge     before   turn   next   over 33 ms")
        for row in rows { print(row) }
    }

    private func turn(_ project: EditingProject, _ selection: TimelineSelection, pixelsPerSecond: Double, from lead: Double) async throws -> String {
        let defaults = UserDefaults.standard
        let preferences: [String: Any] = [Preferences.followsPlayhead: true, Preferences.timelineHeight: 420.0]
        let remembered = preferences.keys.map { ($0, defaults.object(forKey: $0)) }
        defer { for (key, value) in remembered { defaults.set(value, forKey: key) } }
        for (key, value) in preferences { defaults.set(value, forKey: key) }

        let scroll = 300 * pixelsPerSecond
        var left = ViewState()
        left.timelines[selection.timelineID] = ViewState.Timeline(
            time: CMTime(value: 301, timescale: 1), selection: selection, zoomedPixelsPerSecond: pixelsPerSecond, scrollX: scroll
        )
        left.openTimelineID = selection.timelineID
        let memory = TimelineViewMemory(left), playback = PlaybackModel()
        let state = ProjectState(project), bounds = CGRect(x: 0, y: 0, width: 1500, height: 900)
        let host = NSHostingView(
            rootView: UIResponsivenessBenchmark.Host(
                state: state, history: ProjectHistory(project: project), analysis: AssetAnalysis(), replacement: MediaReplacementController(),
                selection: selection, playback: playback, viewMemory: memory
            )
            .frame(width: bounds.width, height: bounds.height)
        )
        host.frame = bounds
        let window = NSWindow(contentRect: bounds, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        NSApplication.shared.setActivationPolicy(.accessory)
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }

        /// Runs the main loop until `isDone`, for `seconds` at most, and says
        /// how long each turn of it took, in ms, and when.
        func run(_ seconds: Double, until isDone: () -> Bool = { false }) async -> [Double] {
            var held: [Double] = []
            let end = ContinuousClock.now + .seconds(seconds)
            while ContinuousClock.now < end, !isDone() {
                try? await Task.sleep(for: .milliseconds(2)) // real time: a probe of real playing
                let start = ContinuousClock.now
                autoreleasepool {
                    RunLoop.main.run(until: Date())
                    host.layoutSubtreeIfNeeded()
                    host.displayIfNeeded()
                }
                held.append((ContinuousClock.now - start) / .milliseconds(1))
            }
            return held
        }
        func rails(_ view: NSView) -> [PlayheadRail.RailView] { ((view as? PlayheadRail.RailView).map { [$0] } ?? []) + view.subviews.flatMap(rails) }
        func shown() -> Double { memory.snapshot().timelines[selection.timelineID]?.scrollX ?? 0 }

        _ = await run(20) { playback.player.currentItem?.status == .readyToPlay }
        _ = await run(2)
        let width = try #require(rails(host).map(\.bounds.width).max())
        try #require(abs(shown() - scroll) < 1, "the timeline opened at \(shown()), not \(scroll)")
        let edge = (scroll + width) / pixelsPerSecond
        playback.seek(to: CMTime(seconds: edge - lead, preferredTimescale: 600))
        _ = await run(1.5)
        playback.togglePlayback()
        // From before it plays, so that starting isn't counted.
        _ = await run(3) { playback.isPlaying }
        // Up to the turn, which builds ahead, and the turn with what follows.
        let before = await run(lead + 1) { shown() > scroll + 1 }
        let held = [before.last ?? 0] + (await run(1.5))
        #expect(shown() > scroll + width / 2, "no page was turned")
        playback.pause()
        _ = await run(0.3)
        let sorted = held.sorted(by: >)
        return String(
            format: "%8.0f  %7.1f s  %9.0f %6.0f %6.0f %8d", pixelsPerSecond, lead, before.dropLast().max() ?? 0, sorted[0], sorted[1],
            sorted.count { $0 > 33 }
        )
    }
}
}
