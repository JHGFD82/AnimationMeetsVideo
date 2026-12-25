import SwiftUI

/// A panel's tabs as a segmented control, stepping down in width when the
/// panel is too narrow for it (`TabSegmentsStyle`). Redrawn only when the
/// tabs or the chosen one change (its parent marks it `.equatable()`): a
/// segmented control is costly to lay out, and the panels around it redraw
/// on every edit.
struct TabSegments<Tab: Hashable & Identifiable>: View, Equatable {
    let tabs: [Tab]
    let titles: [String]
    /// A symbol for each tab, for a panel that can be too narrow for their
    /// names.
    var symbols: [String]?
    /// The chosen tab when the parent drew, which the comparison uses: the
    /// binding always reads the current one.
    let current: Tab
    @Binding var selection: Tab

    /// How wide the control is in each style, measured once for `titles`.
    @State private var measured = Measured()
    /// How wide the bar leaves it.
    @State private var room: CGFloat?

    private struct Measured: Equatable {
        var titles: [String] = []
        var widths: [TabSegmentsStyle: CGFloat] = [:]
    }

    private var styles: [TabSegmentsStyle] {
        TabSegmentsStyle.allCases.filter { $0 != .symbols || symbols != nil }
    }

    var body: some View {
        // A segmented control doesn't shrink, so in a narrow panel it ran
        // over the panel's own buttons. It steps down instead, so the
        // buttons stay clear. Not with `ViewThatFits`: that measured every
        // control in AppKit on every layout pass, which each edit in the
        // editor caused, and made dragging a value lag. Each style is
        // measured once here, and only the one shown is laid out.
        control(TabSegmentsStyle.widest(of: styles, in: room, widths: isMeasured ? measured.widths : [:]))
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { room = $0 }
            .background(alignment: .leading) {
                if !isMeasured { measuring }
            }
    }

    private var isMeasured: Bool {
        measured.titles == titles && measured.widths.count == styles.count
    }

    /// The control in each style, unseen, until each has been measured.
    private var measuring: some View {
        ZStack(alignment: .leading) {
            ForEach(styles, id: \.self) { style in
                control(style)
                    .onGeometryChange(for: CGFloat.self, of: \.size.width) { width in
                        if measured.titles != titles { measured = Measured(titles: titles) }
                        measured.widths[style] = width
                    }
            }
        }
        .hidden()
        .accessibilityHidden(true)
    }

    private func control(_ style: TabSegmentsStyle) -> some View {
        TabSegmentsControl(tabs: tabs, titles: titles, symbols: symbols, style: style, selection: $selection)
    }

    nonisolated static func == (lhs: TabSegments, rhs: TabSegments) -> Bool {
        MainActor.assumeIsolated {
            lhs.tabs == rhs.tabs && lhs.titles == rhs.titles && lhs.symbols == rhs.symbols && lhs.current == rhs.current
        }
    }
}

/// How a panel's tabs are drawn, from the widest.
enum TabSegmentsStyle: CaseIterable {
    case regular, small
    /// A strip of the inspector's own buttons (`PanelSegmentedPicker`), each
    /// as wide as its name: a segmented control gives every tab the room of
    /// the longest.
    case names
    /// The same strip with a symbol for each tab, and its name as the help.
    case symbols

    /// The widest of `styles` that fits `room`, else the narrowest; the
    /// widest until the room and `widths` are known.
    static func widest(of styles: [TabSegmentsStyle], in room: CGFloat?, widths: [TabSegmentsStyle: CGFloat]) -> TabSegmentsStyle {
        guard let room, !widths.isEmpty else { return styles.first ?? .regular }
        return styles.first { (widths[$0] ?? .infinity) <= room } ?? styles.last ?? .regular
    }
}

/// The tabs drawn in one style.
struct TabSegmentsControl<Tab: Hashable & Identifiable>: View {
    let tabs: [Tab]
    let titles: [String]
    let symbols: [String]?
    let style: TabSegmentsStyle
    @Binding var selection: Tab

    var body: some View {
        switch style {
        case .regular: picker.controlSize(.regular)
        case .small: picker.controlSize(.small)
        case .names: strip { .text(titles[$0]) }
        case .symbols: strip { index in symbols.map { PanelGlyph.symbol($0[index]) } ?? PanelGlyph.text(titles[index]) }
        }
    }

    private var picker: some View {
        Picker("", selection: $selection) {
            ForEach(Array(zip(tabs, titles)), id: \.0.id) { tab, title in
                Text(title).tag(tab)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    private func strip(_ glyph: (Int) -> PanelGlyph) -> some View {
        PanelSegmentedPicker(
            name: "Tabs",
            segments: tabs.indices.map { PanelSegment(value: tabs[$0], glyph: glyph($0), name: titles[$0]) },
            selection: selection, isTight: true
        ) { selection = $0 }
    }
}
