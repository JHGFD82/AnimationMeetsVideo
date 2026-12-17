import AppKit
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// The viewer's picture follows its zoom and place as soon as they
/// change, with nothing else changing: a pinch, a scroll or a zoom key
/// is all there is to draw it again for.
@MainActor
@Suite(.serialized) struct ViewerFramingRedrawTests {
    private static let well = CGSize(width: 800, height: 450)
    private static let frame = CGSize(width: 1920, height: 1080)

    /// Whatever maps with a framing hears of its first zoom and scroll,
    /// though at Fit there is neither to map with. The pen didn't, and
    /// placed its point where the click was before the zoom (F192).
    @Test func whatMapsAtFitHearsOfTheFirstChange() {
        let changes: [(ViewerMapping) -> ViewerMapping] = [
            { $0.zoomedIn() }, { $0.scrolled(by: CGVector(dx: 40, dy: -20)) },
        ]
        for change in changes {
            let framing = ViewerFraming()
            let heard = HeardChange()
            let mapping = withObservationTracking {
                framing.mapping(frameSize: Self.frame, wellSize: Self.well, backingScale: 2)
            } onChange: {
                heard.value = true
            }
            framing.apply(change(mapping))
            #expect(heard.value)
        }
    }

    private final class HeardChange: @unchecked Sendable { var value = false }

    /// The picture's view in a window, and the framing that places it.
    private func show(_ framing: ViewerFraming) -> (window: NSWindow, picture: () -> NSView?) {
        let content = FramedPicture(playback: PlaybackModel(), frameRate: 24, frameSize: Self.frame, framing: framing)
            .frame(width: Self.well.width, height: Self.well.height)
        let view = NSHostingView(rootView: content)
        view.frame = CGRect(origin: .zero, size: Self.well)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        NSApplication.shared.setActivationPolicy(.accessory)
        window.orderFront(nil)
        func find(_ view: NSView) -> NSView? {
            if view is ViewerLayerHostView { return view }
            for child in view.subviews { if let found = find(child) { return found } }
            return nil
        }
        return (window, { find(view) })
    }

    /// Lets the window draw until `condition` holds: waited for, not a
    /// fixed time, which a busy Mac may not have drawn the change in.
    private func settle(until what: String, _ condition: () -> Bool) async throws {
        try await waitUntil(what, every: .milliseconds(10)) {
            autoreleasepool { RunLoop.main.run(until: Date()) }
            return condition()
        }
    }

    /// Shown, framed, and twice as close: the picture's width fitted.
    private func zoomedIn(_ framing: ViewerFraming, _ shown: (window: NSWindow, picture: () -> NSView?)) async throws -> CGFloat {
        try await settle(until: "the picture to be framed") { shown.picture() != nil && framing.current != nil }
        let fitted = try #require(shown.picture()).frame.width
        let current = try #require(framing.current)
        framing.apply(current.zoomed(to: current.effectiveZoom * 2, about: CGPoint(x: Self.well.width / 2, y: Self.well.height / 2)))
        try await settle(until: "the picture to be zoomed in") { abs((shown.picture()?.frame.width ?? 0) - fitted * 2) < 2 }
        return fitted
    }

    @Test func thePictureFollowsAZoomAtOnce() async throws {
        let framing = ViewerFraming()
        let shown = show(framing)
        defer { shown.window.close() }
        // Waits for twice the fitted width, which is what this checks.
        _ = try await zoomedIn(framing, shown)
    }

    @Test func thePictureFollowsAScrollAtOnce() async throws {
        let framing = ViewerFraming()
        let shown = show(framing)
        defer { shown.window.close() }
        _ = try await zoomedIn(framing, shown)
        // Read once the zoom has been drawn, so the scroll alone moves it.
        let before = try #require(shown.picture()).convert(CGPoint.zero, to: nil).x
        framing.apply(try #require(framing.current).scrolled(by: CGVector(dx: 40, dy: 0)))
        // How far it had moved when last looked at, for a timeout to say:
        // between 0 and 40 is a move not yet drawn, anything else another.
        var moved = 0.0
        do {
            try await settle(until: "the picture to move 40 points") {
                moved = (shown.picture()?.convert(CGPoint.zero, to: nil).x ?? before) - before
                return abs(moved - 40) < 1
            }
        } catch {
            Issue.record("The picture moved \(moved) points from \(before)")
            throw error
        }
    }
}
