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
}
