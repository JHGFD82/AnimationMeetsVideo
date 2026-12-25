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

    @Test func theBrowsersNamesFitAtItsFirstWidth() {
        #expect(width(.names) <= room(inBrowser: 260))
    }

    @Test func theBrowsersSymbolsFitAtItsNarrowest() {
        #expect(width(.symbols) <= room(inBrowser: 200))
    }

    @Test func theWidestStyleThatFitsIsShown() {
        let widths: [TabSegmentsStyle: CGFloat] = [.regular: 270, .small: 250, .names: 155, .symbols: 90]
        func shown(in room: CGFloat?) -> TabSegmentsStyle { .widest(of: TabSegmentsStyle.allCases, in: room, widths: widths) }
        #expect(shown(in: nil) == .regular)
        #expect(shown(in: 270) == .regular)
        #expect(shown(in: 269) == .small)
        #expect(shown(in: 164) == .names)
        #expect(shown(in: 104) == .symbols)
        #expect(shown(in: 40) == .symbols)
        // Without symbols the names are the last.
        #expect(TabSegmentsStyle.widest(of: [.regular, .small, .names], in: 40, widths: widths) == .names)
    }
}
