import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// A tall stack of layers draws the clips of those in or near the view
/// only (F189 in docs/code-review-notes.md), and the rest as the area is
/// scrolled to them.
@MainActor
struct TimelineRowCullingTests {
    private final class Host: TimelineHost {
        func dispatch(_ action: TimelineAction) {}
        func dropScenes(_ payloads: [MediaDragPayload], onLayer: UUID?, at: CMTime, newLayer: NewLayerPlace?) -> Bool { false }
        func dropFiles(_ urls: [URL], onLayer: UUID?, at: CMTime, newLayer: NewLayerPlace?) {}
        func sceneTracks() -> [UUID: ChangeScoreTrack] { [:] }
        func readProject() -> EditingProject { .empty }
    }

    @Test func aRowIsNearWithinTheMargin() {
        let margin = LayerClipRow.cullMargin
        func near(_ y: CGFloat) -> Bool {
            LayerClipRow.isNear(height: 40, view: CGRect(x: 0, y: y, width: 800, height: 300))
        }
        #expect(near(0))
        // The view below the row, then above it.
        #expect(near(40 + margin))
        #expect(!near(41 + margin))
        #expect(near(-300 - margin))
        #expect(!near(-301 - margin))
    }

    @Test func layersOutOfViewDrawTheirClipsOnceScrolledTo() async throws {
        var project = EditingProject.empty
        for _ in 0..<40 {
            project.addShapeLayer(.star, to: project.rootTimelineID, duration: CMTime(value: 10, timescale: 1))
        }
        let timeline = try #require(project.timeline(id: project.rootTimelineID))
        let clips = timeline.layers.filter { $0.kind == .video }.flatMap(\.clips).map(\.id)
        let top = try #require(clips.first), bottom = try #require(clips.last)
        let renderer = RenderScheduler()
        let playback = PlaybackModel()
        let size = CGSize(width: 1200, height: 500)
        let view = NSHostingView(rootView: AnimationMeetsVideo.TimelineView(
            project: project, timeline: timeline, timelineID: project.rootTimelineID, selection: nil,
            beatTracks: [:], beatClicks: playback.beatClicks, playback: playback, playhead: PlayheadState(), host: Host(),
            showsEffectsLibrary: .constant(false), showsSidePanel: .constant(false), showsEffects: false,
            showsMeter: .constant(false), effectsState: EffectsPanelState()
        ).environment(renderer).frame(width: size.width, height: size.height))
        view.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.contentView = nil; window.close() }

        // A drawn block asks for its clip's progress cell.
        func isDrawn(_ id: UUID) -> Bool {
            view.layoutSubtreeIfNeeded()
            return renderer.clipProgress[id] != nil
        }
        try await waitUntil("the top layer drawn") { isDrawn(top) }
        #expect(!isDrawn(bottom))
        #expect(renderer.clipProgress.count < clips.count)

        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let scroll = try #require(all(view).compactMap { $0 as? NSScrollView }.max {
            ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0)
        })
        let document = try #require(scroll.documentView)
        #expect(document.frame.height > scroll.contentView.bounds.height)
        let end = document.frame.height - scroll.contentView.bounds.height
        scroll.contentView.scroll(to: NSPoint(x: 0, y: document.isFlipped ? end : 0))
        scroll.reflectScrolledClipView(scroll.contentView)
        try await waitUntil("the bottom layer drawn") { isDrawn(bottom) }
    }
}
