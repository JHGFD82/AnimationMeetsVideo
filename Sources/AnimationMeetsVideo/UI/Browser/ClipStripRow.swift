import SwiftUI

/// One row of a clip's filmstrip in the Assets tab, with the skim line over
/// it and the mouse handling that picks, ranges and drags it (see
/// `FilmstripMouseView`); the tab puts its menu around it, and hides it
/// from VoiceOver. Equatable, so it is drawn again only when the
/// clip, its layout or how it is picked changes; what the mouse does goes
/// through `actions`, which always acts on the tab as it is now.
struct ClipStripRow: View, Equatable {
    let entry: BrowserEntry
    let layout: FilmstripLayout
    let row: Int
    /// Selected whole, with no range of it picked.
    let isSelected: Bool
    let range: SecondsSpan?
    /// What has a handle at each end (see `BrowserSelection.handled`).
    let handles: SecondsSpan?
    /// The ends the range goes on past, into the scenes beside this one.
    var runsOn: RangeRunsOn = []
    let used: [SecondsSpan]
    /// For the first row of a video shown whole (see `FilmstripRow`).
    let detection: AssetAnalysis?
    let skim: BrowserSkim?
    /// Whether a keyword being dragged is over the clip.
    var isKeywordTarget = false
    let actions: ClipRowActions

    nonisolated static func == (lhs: ClipStripRow, rhs: ClipStripRow) -> Bool {
        MainActor.assumeIsolated {
            lhs.entry == rhs.entry && lhs.layout == rhs.layout && lhs.row == rhs.row && lhs.isSelected == rhs.isSelected
                && lhs.range == rhs.range && lhs.handles == rhs.handles && lhs.runsOn == rhs.runsOn && lhs.used == rhs.used && lhs.detection === rhs.detection
                && lhs.skim === rhs.skim && lhs.isKeywordTarget == rhs.isKeywordTarget && lhs.actions === rhs.actions
        }
    }

    var body: some View {
        FilmstripRow(
            entry: entry, layout: layout, row: row, isSelected: isSelected, range: range, handles: handles, runsOn: runsOn, used: used,
            durationText: row == 0 ? ClipsTabModel.durationText(entry) : nil,
            detection: detection
        )
        .equatable()
        .overlay(alignment: .topLeading) {
            if let skim {
                SkimLine(skim: skim, item: entry.id, layout: layout, row: row)
            }
        }
        .overlay {
            // Where a keyword dragged here lands: the range picked, or all.
            if isKeywordTarget {
                RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous)
                    .fill(Design.accent.opacity(0.18))
                    .strokeBorder(Design.accent, lineWidth: 2)
                    .decorative()
            }
        }
        .overlay {
            FilmstripMouseView(
                item: entry.id,
                rowOffset: CGFloat(row) * layout.rowPitch,
                onDown: { [actions, entry, layout] point, flags in actions.pressBegan(entry, layout, point, flags) },
                onPress: { [actions, entry, layout] press in actions.pressed(press, entry, layout) },
                dragText: { [actions, entry, layout] point, flags in actions.dragText(entry, layout, point, flags) },
                isOnHandle: { [actions, entry, layout] point in actions.isOnHandle(entry, layout, point) },
                onHover: { [actions, entry, layout] point in actions.hover(entry, layout, point) },
                onKeyword: { [actions, entry] event in actions.keyword(event, entry) }
            )
        }
    }
}
