import CoreMedia
import SwiftUI

/// A clip in the clip bin: one thumbnail for all of it, however long it is,
/// with its length and, while it plays in the viewer, the line where it is.
/// What the mouse does is the drawer's.
struct ClipBinThumbnail: View {
    let item: ClipBinItem
    let height: CGFloat
    let isSelected: Bool
    let skim: BrowserSkim?
    let onPress: (FilmstripPress) -> Void
    let dragText: (FilmstripLayout, NSEvent.ModifierFlags) -> (text: String, image: NSImage)?
    let onHover: (Bool) -> Void

    private var layout: FilmstripLayout {
        let ratio = item.media.kind.hasPictures ? FootageAspects.shared.ratio(of: item.media.url) : nil
        let size = ClipsTabModel.thumbnailSize(height: height, ratio: ratio)
        return FilmstripLayout(duration: item.entry.seconds, interval: .all, cellSize: size, width: size.width)
    }

    var body: some View {
        let layout = layout
        let entry = item.entry
        FilmstripStrip(
            layout: layout, row: 0, isSelected: isSelected, durationText: ClipsTabModel.durationText(entry),
            keywords: entry.keywordThreads, picture: picture
        ) {
            EmptyView()
        }
        .overlay(alignment: .topLeading) {
            if let skim { SkimLine(skim: skim, item: ClipBinDrawer.skimID(item.id), layout: layout, row: 0) }
        }
        .overlay {
            FilmstripMouseView(
                rowOffset: 0,
                // Never a range: a clip leaves the bin whole.
                onDown: { _, _ in false },
                onPress: onPress,
                dragText: { [dragText] _, flags in dragText(layout, flags) },
                onHover: { [onHover] point in onHover(point != nil) }
            )
        }
        .frame(width: layout.cellSize.width, height: layout.cellSize.height)
    }

    @ViewBuilder
    private func picture(_ cell: FilmstripLayout.Cell) -> some View {
        let start = item.media.fileTime(forSourceTime: item.clip.start)
        if item.media.kind.hasPictures {
            FilmstripThumbnail(
                url: item.media.url, time: start, height: ClipBinMetrics.pictureHeight(for: height), keepsPictureWhileLoading: true
            )
        } else {
            FilmstripWaveform(
                url: item.media.url, fileStart: start.seconds, duration: cell.duration,
                color: Design.ClipTone.of(.media(item.media), streams: .videoAndAudio).color
            )
        }
    }
}
