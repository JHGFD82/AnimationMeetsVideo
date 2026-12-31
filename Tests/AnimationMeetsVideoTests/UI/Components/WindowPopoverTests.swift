import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// Where an in-window popover stands: beside what it points at, within the
/// window, smaller where the window has less room.
@MainActor
struct WindowPopoverTests {
    private func popover(anchor: CGRect, edge: Edge, size: CGSize, stage: CGSize) -> WindowPopover<EmptyView> {
        WindowPopover(title: "Test", anchor: anchor, edge: edge, size: size, stage: stage, onClose: {}) { EmptyView() }
    }

    @Test func besideTheBrowserCentredOnIt() {
        let frame = popover(
            anchor: CGRect(x: 0, y: 40, width: 260, height: 560), edge: .trailing,
            size: CGSize(width: 680, height: 600), stage: CGSize(width: 1500, height: 900)
        ).frame
        #expect(frame.minX == 269)
        #expect(frame.midY == 320)
        #expect(frame.size == CGSize(width: 680, height: 600))
    }

    @Test func underAButtonWithinTheWindowsEdge() {
        let frame = popover(
            anchor: CGRect(x: 1400, y: 10, width: 24, height: 24), edge: .bottom,
            size: CGSize(width: 620, height: 380), stage: CGSize(width: 1500, height: 900)
        ).frame
        #expect(frame.minY == 43)
        #expect(frame.maxX == 1500 - Design.Space.step)
        #expect(frame.width == 620)
    }

    @Test func shrinksToASmallWindow() {
        let frame = popover(
            anchor: CGRect(x: 0, y: 40, width: 260, height: 300), edge: .trailing,
            size: CGSize(width: 680, height: 600), stage: CGSize(width: 800, height: 500)
        ).frame
        #expect(frame.maxX == 800 - Design.Space.step)
        #expect(frame.height == 500 - 2 * Design.Space.step)
        #expect(frame.minY == Design.Space.step)
    }

    @Test func whereItWasPutHoldsWithinASmallerWindow() {
        var popover = popover(
            anchor: CGRect(x: 0, y: 40, width: 260, height: 560), edge: .trailing,
            size: CGSize(width: 680, height: 600), stage: CGSize(width: 1000, height: 640)
        )
        popover.place = CGRect(x: 700, y: 100, width: 500, height: 700)
        let margin = Design.Space.step
        #expect(popover.frame == CGRect(x: 1000 - 500 - margin, y: margin, width: 500, height: 640 - 2 * margin))
    }

    @Test func itsPlaceIsKeptAsText() {
        let place = WindowPopoverPlace(CGRect(x: 12.5, y: 40, width: 700, height: 512))
        #expect(WindowPopoverPlace(rawValue: place.rawValue) == place)
        #expect(WindowPopoverPlace().rawValue.isEmpty)
        #expect(WindowPopoverPlace(rawValue: "") == WindowPopoverPlace())
        for unreadable in ["1 2 3", "1 2 0 4", "a b c d", "1 2 nan 4"] {
            #expect(WindowPopoverPlace(rawValue: unreadable) == nil, "\(unreadable)")
        }
    }

    @Test func aSideDraggedLeavesTheOthersAndStopsAtTheLeastSize() {
        let frame = CGRect(x: 100, y: 100, width: 600, height: 500), stage = CGSize(width: 1000, height: 800)
        func resized(_ edges: Edge.Set, _ width: CGFloat, _ height: CGFloat) -> CGRect {
            WindowPopoverPlace.resized(frame, edges: edges, by: CGSize(width: width, height: height), least: CGSize(width: 520, height: 450), in: stage, margin: 8)
        }
        #expect(resized(.leading, 50, 90) == CGRect(x: 150, y: 100, width: 550, height: 500))
        #expect(resized(.leading, 400, 0) == CGRect(x: 180, y: 100, width: 520, height: 500))
        #expect(resized([.top, .trailing], 900, -900) == CGRect(x: 100, y: 8, width: 892, height: 592))
        #expect(resized(.bottom, 30, -400) == CGRect(x: 100, y: 100, width: 600, height: 450))
    }
}
