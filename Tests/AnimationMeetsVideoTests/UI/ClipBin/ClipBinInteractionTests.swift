import AppKit
import CoreMedia
import Observation
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// The bar over the timeline and the clip bin's drawer with real clicks,
/// drags and keys (see `EventHarness`; run with `UI_EVENTS=1`).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct ClipBinInteractionTests {
    @MainActor @Observable
    final class Kept {
        var project = EditingProject.empty
        var height: CGFloat = 200
        var clicks = 0
        var added: [[UUID]] = []
    }

    // MARK: The bar

    private struct Bar: View {
        @Bindable var kept: Kept

        var body: some View {
            VStack(spacing: 0) {
                TimelineResizeHandle(height: $kept.height, minHeight: 140, maxHeight: 400, onClick: { kept.clicks += 1 })
                Spacer()
            }
        }
    }

    @Test func aClickOnTheBarOpensTheBinAndADragResizes() async throws {
        let kept = Kept()
        let harness = EventHarness(Bar(kept: kept), size: CGSize(width: 400, height: 300))
        try await harness.settle()
        let middle = CGPoint(x: 200, y: 4)

        try await harness.click(at: middle)
        #expect(kept.clicks == 1)
        #expect(kept.height == 200)

        let below = CGPoint(x: 200, y: 44)
        try await harness.press(at: middle, dragTo: below)
        harness.mouse(.leftMouseUp, at: below)
        try await harness.settle()
        #expect(kept.height == 160)
        #expect(kept.clicks == 1)

        // Out and back to where it began is still a drag.
        try await harness.press(at: middle, dragTo: below)
        try await harness.settle()
        harness.mouse(.leftMouseDragged, at: middle)
        harness.mouse(.leftMouseUp, at: middle)
        try await harness.settle()
        #expect(kept.height == 160)
        #expect(kept.clicks == 1)
    }

    // MARK: The drawer

    private struct Drawer: View {
        @Bindable var kept: Kept
        let panels: ActivePanel

        var body: some View {
            ClipBinDrawer(project: $kept.project, height: $kept.height, maxHeight: 300, onAddToTimeline: { kept.added.append($0) })
                .editorPanel(.clipBin, panels)
                .environment(panels)
                .frame(height: kept.height)
        }
    }

    /// The thumbnails' middles, left to right, in the harness's coordinates.
    private func thumbnails(in harness: EventHarness) throws -> [CGPoint] {
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let root = try #require(harness.window.contentView)
        return all(root).filter { $0 is FilmstripMouseView.MouseView }.map { view in
            let rect = view.convert(view.bounds, to: nil)
            return CGPoint(x: rect.midX, y: harness.window.frame.height - rect.midY)
        }.sorted { $0.x < $1.x }
    }

    @Test func clipsArePickedAddedAndRemoved() async throws {
        let kept = Kept(), panels = ActivePanel()
        panels.current = .clipBin
        let media = MediaClip(
            name: "Skate", kind: .video, url: nil, duration: CMTime(value: 60, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        kept.project.clips = [media]
        let ids = kept.project.stow([0, 10, 20].map {
            MediaPiece(assetID: media.id, start: CMTime(value: $0, timescale: 1), end: CMTime(value: $0 + 5, timescale: 1))
        })
        kept.height = 100
        let harness = EventHarness(Drawer(kept: kept, panels: panels), size: CGSize(width: 900, height: 100))
        try await harness.settle(300)
        let shown = try thumbnails(in: harness)
        try #require(shown.count == 3)

        try await harness.click(at: shown[2])
        try await harness.click(at: shown[0], flags: .command)
        harness.key(code: 14, characters: "e")
        try await harness.settle()
        #expect(kept.added == [[ids[0], ids[2]]])

        // One alone, then the next with the arrow, and out of the bin.
        try await harness.click(at: shown[0])
        harness.key(code: 124, characters: "\u{F703}")
        try await harness.settle()
        harness.key(code: 51, characters: "\u{7F}")
        try await harness.settle()
        #expect(kept.project.clipBin.map(\.id) == [ids[0], ids[2]])
    }
}
}
