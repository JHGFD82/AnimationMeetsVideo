import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// Which clips the bars along an area's edges stand for (`HiddenClips`).
@MainActor
struct HiddenClipsTests {
    private static func clip(_ from: Int64, _ to: Int64) -> TimelineClip {
        TimelineClip(
            source: .adjustment, startOffset: CMTime(value: from, timescale: 1), trimStart: .zero, trimEnd: CMTime(value: to - from, timescale: 1)
        )
    }

    /// Five layers of a row of 50 points each, a clip on each.
    private let layers = [(0, 4), (2, 6), (0, 9), (1, 2), (5, 8)].map { from, to in
        TimelineLayer(customName: nil, kind: .video, clips: [clip(from, to)])
    }

    private var rows: [HiddenClips.Row] {
        layers.enumerated().map { HiddenClips.Row(layer: $1, top: CGFloat($0) * 50, height: 50) }
    }

    /// The third layer shows, and no other.
    private let window = AreaWindow(top: 100, height: 50)

    @Test func theNearestLayerComesFirst() {
        #expect(HiddenClips(rows, past: .top, of: window).layers.map(\.id) == [layers[1].id, layers[0].id])
        #expect(HiddenClips(rows, past: .bottom, of: window).layers.map(\.id) == [layers[3].id, layers[4].id])
        #expect(HiddenClips(rows, past: .top, of: AreaWindow(top: 0, height: 250)).layers.isEmpty)
    }

    @Test func onlyClipsInTheTimeShownAreMarked() {
        let above = HiddenClips(rows, past: .top, of: window)
        #expect(above.items(in: 0...10).map(\.layerID) == [layers[1].id, layers[0].id])
        #expect(above.items(in: 4...10).map(\.layerID) == [layers[1].id])
        #expect(above.items(in: 6...10).isEmpty)
    }

    @Test func aMomentStandsForTheNearestLayersClipThere() {
        let above = HiddenClips(rows, past: .top, of: window)
        #expect(above.item(at: 3)?.layerID == layers[1].id)
        #expect(above.item(at: 1)?.layerID == layers[0].id)
        // Its last moment is the next one's.
        #expect(above.item(at: 6) == nil)
    }
}

extension EventSuites {
/// Clicks on the bars, with real events in the timeline. Run with
/// `UI_EVENTS=1`.
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct HiddenClipsEventTests {
    private final class Host: TimelineHost {
        let project: EditingProject
        var selected: [UUID] = []
        var scrubs = 0

        init(_ project: EditingProject) { self.project = project }

        func dispatch(_ action: TimelineAction) {
            switch action {
            case .selectClip(_, let clip): selected.append(clip.id)
            case .scrub: scrubs += 1
            default: break
            }
        }
        func dropScenes(_ payloads: [MediaDragPayload], onLayer: UUID?, at: CMTime, newLayer: NewLayerPlace?) -> Bool { false }
        func dropFiles(_ urls: [URL], onLayer: UUID?, at: CMTime, newLayer: NewLayerPlace?) {}
        func sceneTracks() -> [UUID: ChangeScoreTrack] { [:] }
        func readProject() -> EditingProject { project }
    }

    /// Ten layers: the top one's clip is a second long, a second in; the
    /// others' all start after three, so the bars of each end are told apart.
    @Test func aClickOnABarGoesToItsClip() async throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        for _ in 0..<10 { project.addShapeLayer(.rectangle, to: main) }
        let clips = project.timelines[0].layers.map { $0.clips[0].id }
        let second = CMTime(value: 1, timescale: 1)
        for id in clips[1...] {
            project.editClip(id, in: main) {
                $0.startOffset = CMTime(value: 3, timescale: 1)
                $0.trimEnd = $0.trimStart + CMTime(value: 2, timescale: 1)
            }
        }
        project.editClip(clips[0], in: main) {
            $0.startOffset = second
            $0.trimEnd = $0.trimStart + second
        }
        let host = Host(project), playback = PlaybackModel()
        let defaults = try #require(UserDefaults(suiteName: "amv-hidden-clips"))
        defaults.removePersistentDomain(forName: "amv-hidden-clips")
        let harness = EventHarness(AnimationMeetsVideo.TimelineView(
            project: project, timeline: project.timelines[0], timelineID: main, selection: nil,
            beatTracks: [:], beatClicks: playback.beatClicks, playback: playback, playhead: PlayheadState(), host: host,
            showsEffectsLibrary: .constant(false), showsSidePanel: .constant(false), showsEffects: false,
            showsMeter: .constant(false), effectsState: EffectsPanelState()
        ).defaultAppStorage(defaults), size: CGSize(width: 1200, height: 500))
        try await harness.settle(600)
        harness.keepPicture("hidden-clips-below")

        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let root = try #require(harness.window.contentView)
        func room(_ scroll: NSScrollView) -> CGFloat { (scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.height }
        let area = try #require(all(root).compactMap { $0 as? NSScrollView }.max { room($0) < room($1) })
        #expect(room(area) > 100)
        // In the window's points from its top left, as the harness clicks.
        let frame = area.convert(area.bounds, to: nil)
        let top = root.bounds.height - frame.maxY, bottom = root.bounds.height - frame.minY

        area.contentView.scroll(to: CGPoint(x: 0, y: room(area)))
        area.reflectScrolledClipView(area.contentView)
        try await harness.settle(300)
        harness.keepPicture("hidden-clips-above")
        let down = area.contentView.bounds.minY
        // The tracks start after the names, and span the timeline and a
        // second more.
        let names = Double(NamesColumnWidths.defaultNames), scale = (1200 - names) / 6
        func x(_ seconds: Double) -> Double { names + seconds * scale }

        // Between the bars, the press is the tracks' own.
        try await harness.click(at: CGPoint(x: x(2.5), y: top + 2))
        try await harness.settle(200)
        #expect(host.selected.isEmpty)

        try await harness.click(at: CGPoint(x: x(1.5), y: top + 2))
        try await waitUntil("the clip above to be selected; \(harness.delivered)", limit: .seconds(10)) { host.selected == [clips[0]] }
        try await waitUntil("the area to scroll up to it from \(down)", limit: .seconds(10)) { area.contentView.bounds.minY < 20 }

        // The layers below are marked now: the nearest that is hidden.
        try await harness.settle(300)
        try await harness.click(at: CGPoint(x: x(4), y: bottom - 2))
        try await waitUntil("a clip below to be selected; \(harness.delivered)", limit: .seconds(10)) { host.selected.count == 2 }
        #expect(clips[1...].contains(host.selected[1]))
        try await waitUntil("the area to scroll down to it", limit: .seconds(10)) { area.contentView.bounds.minY > 20 }
    }
}
}
