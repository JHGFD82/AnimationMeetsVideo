import AppKit
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// A panel's tabs stay clear of the buttons beside them: they ran over the
/// browser's in a panel of its first width.
@MainActor
struct TabSegmentsTests {
    private func width(_ style: TabSegmentsStyle) -> CGFloat {
        NSHostingView(rootView: TabSegmentsControl(
            tabs: BrowserTab.allCases, titles: BrowserTab.allCases.map(\.title), symbols: BrowserTab.allCases.map(\.symbol),
            style: style, selection: .constant(.clips)
        )).fittingSize.width
    }

    /// What the bar of a browser `width` wide leaves its tabs, beside its
    /// two buttons.
    private func room(inBrowser width: CGFloat) -> CGFloat {
        let button = NSHostingView(rootView: Button {} label: { Image(systemName: Design.Symbol.viewOptions) }.buttonStyle(.icon)).fittingSize.width
        return width - 2 * Design.Space.rail - 2 * (button + Design.Space.close)
    }

    @Test func eachStyleIsNarrowerThanTheLast() {
        let widths = TabSegmentsStyle.allCases.map(width)
        #expect(widths == widths.sorted(by: >))
        #expect(Set(widths).count == widths.count)
    }

    /// The menu keeps to the room there is, and to its own width in more.
    @Test func theMenuFitsWhateverRoomThereIs() {
        let menu = NSHostingController(rootView: TabSegmentsControl(
            tabs: BrowserTab.allCases, titles: BrowserTab.allCases.map(\.title), symbols: BrowserTab.allCases.map(\.symbol),
            style: .menu, selection: .constant(.generators)
        ))
        #expect(menu.sizeThatFits(in: CGSize(width: room(inBrowser: 200), height: 40)).width <= room(inBrowser: 200) + 0.5)
        #expect(menu.sizeThatFits(in: CGSize(width: 600, height: 40)).width <= TabSegmentsStyle.menuWidth + 0.5)
    }

    /// A designer leaves the browser one tab; with the others back, they are
    /// as wide as if they had never gone.
    @Test func tabsThatComeBackAreTheirOwnSize() async throws {
        func tabs(_ tabs: [BrowserTab]) -> some View {
            TabSegments(tabs: tabs, titles: tabs.map(\.title), symbols: tabs.map(\.symbol), current: .clips, selection: .constant(.clips))
                .frame(width: 500, height: 40)
        }
        func host(_ first: [BrowserTab]) -> (NSWindow, (([BrowserTab]) -> Void)) {
            let view = NSHostingView(rootView: AnyView(tabs(first)))
            view.frame = CGRect(x: 0, y: 0, width: 500, height: 40)
            let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            return (window, { view.rootView = AnyView(tabs($0)); view.layoutSubtreeIfNeeded() })
        }
        /// The control shown, not those being measured: with the segments
        /// asked for.
        func width(in window: NSWindow, segments: Int) -> CGFloat? {
            func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
            return window.contentView.map(all)?.compactMap { $0 as? NSSegmentedControl }
                .filter { $0.segmentCount == segments && !$0.isHiddenOrHasHiddenAncestor }.map(\.frame.width).max()
        }
        let (fresh, _) = host(BrowserTab.allCases), (changed, show) = host([.clips])
        try await waitUntil("the tabs to be drawn") { width(in: fresh, segments: 3) != nil && width(in: changed, segments: 1) != nil }
        show(BrowserTab.allCases)
        try await waitUntil("the tabs to be back") { width(in: changed, segments: 3) != nil }
        #expect(width(in: changed, segments: 3) == width(in: fresh, segments: 3))
    }

    @Test func theWidestStyleThatFitsIsShown() {
        let widths: [TabSegmentsStyle: CGFloat] = [.regular: 270, .small: 250, .menu: 115]
        func shown(in room: CGFloat?) -> TabSegmentsStyle? { WidthSteps.widest(of: TabSegmentsStyle.allCases, in: room, widths: widths) }
        #expect(shown(in: nil) == .regular)
        #expect(shown(in: 270) == .regular)
        #expect(shown(in: 269) == .small)
        #expect(shown(in: 249) == .menu)
        #expect(shown(in: 40) == .menu)
    }
}
