import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// The clip bin's scroll bar where the system always shows scroll bars:
/// there with few clips as with many, the row the same height with both.
/// Skipped where bars are laid over the content.
@MainActor
@Suite(.enabled(if: NSScroller.preferredScrollerStyle == .legacy))
struct ClipBinScrollBarTests {
    private func scrollView(clips count: Int64) async throws -> (NSWindow, NSScrollView) {
        let media = MediaClip(
            name: "Skate", kind: .video, url: nil, duration: CMTime(value: 400, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        var project = EditingProject.empty
        project.addMedia(media)
        project.stow((0..<count).map {
            MediaPiece(assetID: media.id, start: CMTime(value: $0 * 5, timescale: 1), end: CMTime(value: $0 * 5 + 4, timescale: 1))
        })
        let size = CGSize(width: 900, height: 132)
        let host = NSHostingView(
            rootView: ClipBinDrawer(project: .constant(project), height: .constant(size.height), maxHeight: 320, onAddToTimeline: { _ in })
                .frame(width: size.width, height: size.height)
        )
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        func found() -> NSScrollView? {
            host.layoutSubtreeIfNeeded()
            return all(host).lazy.compactMap { $0 as? NSScrollView }.first { ($0.documentView?.frame.width ?? 0) > 0 && $0.horizontalScroller != nil }
        }
        try await waitUntil("the row is laid out") { found() != nil }
        return (window, try #require(found()))
    }

    @Test func staysWithFewClipsAndLeavesTheRowWhereItIs() async throws {
        let (few, short) = try await scrollView(clips: 2), (many, long) = try await scrollView(clips: 30)
        for view in [short, long] {
            #expect(view.horizontalScroller?.isHidden == false)
            // None of the thumbnails is behind it.
            #expect(view.contentView.frame.height >= view.documentView?.frame.height ?? .infinity)
        }
        #expect(short.convert(short.bounds, to: nil) == long.convert(long.bounds, to: nil))
        _ = (few, many)
    }
}
