import AppKit
import CoreMedia
import SwiftUI

/// One row of a clip's filmstrip: its thumbnails (or, for sound, its
/// waveform), the selection, a picked range with its handles, a red line
/// under what timelines use, and on the first row the clip's duration in a
/// shaded box. Equatable, so a row whose clip and picks are unchanged isn't
/// drawn again when the list is (`detection` compares as the same object).
struct FilmstripRow: View, Equatable {
    let entry: BrowserEntry
    let layout: FilmstripLayout
    let row: Int
    var isSelected = false
    /// A picked range, in seconds into the clip.
    var range: SecondsSpan?
    /// What has a handle at each end: the range, or the whole strip when it
    /// alone is selected.
    var handles: SecondsSpan?
    /// The ends the range goes on past, which have no handle.
    var runsOn: RangeRunsOn = []
    /// What the project's timelines use of the clip, in seconds into it.
    var used: [SecondsSpan] = []
    /// The duration, shown on the first row only.
    var durationText: String?
    /// For the first row of a video shown whole: the analysis whose scene
    /// detection shows across its top while the scenes are being found
    /// (`SceneDetectionBar`, which reads it, so progress redraws only that).
    var detection: AssetAnalysis?

    nonisolated static func == (lhs: FilmstripRow, rhs: FilmstripRow) -> Bool {
        MainActor.assumeIsolated {
            lhs.entry == rhs.entry && lhs.layout == rhs.layout && lhs.row == rhs.row && lhs.isSelected == rhs.isSelected
                && lhs.range == rhs.range && lhs.handles == rhs.handles && lhs.runsOn == rhs.runsOn && lhs.used == rhs.used && lhs.durationText == rhs.durationText
                && lhs.detection === rhs.detection
        }
    }

    var body: some View {
        FilmstripStrip(
            layout: layout, row: row, isSelected: isSelected, range: range, handles: handles, runsOn: runsOn, used: used,
            durationText: durationText,
            keywords: entry.keywordThreads, picture: cellView
        ) {
            if let detection {
                SceneDetectionBar(analysis: detection, clip: entry.clip)
            }
        }
    }

    @ViewBuilder
    private func cellView(_ cell: FilmstripLayout.Cell) -> some View {
        if entry.clip.kind.hasPictures {
            FilmstripThumbnail(
                url: entry.clip.url,
                time: entry.clip.fileTime(forSourceTime: CMTimeAdd(entry.start, CMTime(seconds: cell.start, preferredTimescale: 600))),
                height: layout.cellSize.height
            )
        } else {
            FilmstripWaveform(
                url: entry.clip.url,
                fileStart: entry.clip.fileTime(forSourceTime: entry.start).seconds + cell.start,
                duration: cell.duration,
                color: Design.ClipTone.of(.media(entry.clip), streams: .videoAndAudio).color
            )
        }
    }
}

/// One row of any filmstrip, a clip's or a timeline's: its pictures, one
/// per cell, the selection, a picked range with its handles, red lines
/// under what is used, and on the first row the duration in a shaded box.
/// `top` lies across the top of the row.
struct FilmstripStrip<Picture: View, Top: View>: View {
    let layout: FilmstripLayout
    let row: Int
    var isSelected = false
    /// A picked range, in seconds into the strip.
    var range: SecondsSpan?
    /// What has a handle at each end: the range, or the whole strip when it
    /// alone is selected.
    var handles: SecondsSpan?
    /// The ends the range goes on past, which have no handle.
    var runsOn: RangeRunsOn = []
    /// What is used, in seconds into the strip.
    var used: [SecondsSpan] = []
    /// The duration, shown on the first row only.
    var durationText: String?
    /// Where the clip's keywords are, drawn as threads in their colors
    /// along the top (`KeywordThread`).
    var keywords: [KeywordThread] = []
    let picture: (FilmstripLayout.Cell) -> Picture
    @ViewBuilder var top: () -> Top

    private var rowTop: CGFloat { CGFloat(row) * layout.rowPitch }
    private var cells: ArraySlice<FilmstripLayout.Cell> { layout.cells(inRow: row) }
    private var rowWidth: CGFloat { cells.last?.frame.maxX ?? 0 }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(cells, id: \.start) { cell in
                picture(cell)
                    .frame(width: cell.frame.width, height: cell.frame.height)
                    .clipped()
                    .offset(x: cell.frame.minX)
            }
            overlays
        }
        .frame(width: rowWidth, height: layout.cellSize.height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous))
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous)
                    .strokeBorder(Design.accent, lineWidth: 2)
            }
        }
        .overlay(alignment: .topLeading) {
            if let handles {
                if !runsOn.contains(.before) { handle(at: layout.position(atSeconds: handles.start)) }
                if !runsOn.contains(.after) { handle(at: layout.endPosition(atSeconds: handles.end)) }
            }
        }
        .overlay(alignment: .top, content: top)
        .overlay {
            FilmstripMarks(width: rowWidth, showsRim: !isSelected, durationText: durationText)
                // Never cut short: on a thumbnail of footage shot upright
                // the duration runs past the picture's edge instead.
                .padding(.trailing, -max(0, FilmstripMarks.labelRoom - rowWidth))
        }
    }

    /// The used lines and the range's shading, in this row's part of them.
    @ViewBuilder
    private var overlays: some View {
        // Under the selection's outline, one under another; past three
        // they would cover the picture, and the title names them all.
        ForEach(Array(keywords.prefix(Self.threadsShown).enumerated()), id: \.offset) { index, thread in
            ForEach(Array(spans(of: thread.spans).enumerated()), id: \.offset) { _, span in
                Rectangle()
                    .fill(Design.keywordColor(thread.name))
                    .frame(width: max(span.width, 2), height: Self.threadWidth)
                    .offset(x: span.minX, y: 2 + CGFloat(index) * (Self.threadWidth + 1))
            }
        }
        ForEach(Array(usedSpans.enumerated()), id: \.offset) { _, span in
            Rectangle()
                .fill(Design.statusDanger)
                .frame(width: span.width, height: 3)
                .offset(x: span.minX, y: span.height - 3)
        }
        if let range {
            ForEach(Array(layout.spans(from: range.start, to: range.end).enumerated()), id: \.offset) { _, span in
                if abs(span.minY - rowTop) < 0.5 {
                    Rectangle()
                        .fill(Design.accent.opacity(0.22))
                        .overlay(Rectangle().strokeBorder(Design.accent, lineWidth: 2))
                        .frame(width: max(span.width, 2), height: span.height)
                        .offset(x: span.minX)
                }
            }
        }
    }

    /// The used stretches' parts in this row.
    private var usedSpans: [CGRect] { spans(of: used) }

    /// The parts of `stretches` in this row.
    private func spans(of stretches: [SecondsSpan]) -> [CGRect] {
        stretches.compactMap { layout.span(from: $0.start, to: $0.end, inRow: row) }
    }

    private static var threadsShown: Int { 3 }
    private static var threadWidth: CGFloat { 3 }

    /// A grip on an end, kept inside the row so one at the strip's own edge
    /// shows whole.
    @ViewBuilder
    private func handle(at position: (x: CGFloat, row: Int)) -> some View {
        if position.row == row {
            let width: CGFloat = 7, height = layout.cellSize.height
            RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous)
                .fill(Design.accent)
                .overlay { Capsule().fill(.black.opacity(0.55)).frame(width: 1.5, height: height * 0.35) }
                .frame(width: width, height: height)
                .offset(x: (position.x - width / 2).clamped(between: 0, and: max(rowWidth - width, 0)))
                .allowsHitTesting(false)
        }
    }
}

/// A strip's rim and the duration in its corner, drawn in one go: a layer
/// each, with the duration's text, box and paddings laid out as views, was
/// a sixth of what scrolling to a row of scenes cost (F207 in
/// docs/code-review-notes.md). For the eye alone: the strip's title says
/// the duration to VoiceOver.
private struct FilmstripMarks: View {
    /// The strip's, which the rim goes round; the view may be wider.
    let width: CGFloat
    let showsRim: Bool
    let durationText: String?

    /// Room across for any duration.
    static let labelRoom: CGFloat = 90

    var body: some View {
        Canvas { context, size in
            let radius = Design.Radius.chip
            if showsRim {
                let rim = CGRect(x: 0, y: 0, width: width, height: size.height).insetBy(dx: 0.5, dy: 0.5)
                context.stroke(
                    Path(roundedRect: rim, cornerRadius: radius - 0.5, style: .continuous),
                    with: .linearGradient(Design.bevelShades, startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)), lineWidth: 1
                )
            }
            if let durationText {
                // The size of a scene's number in the opposite corner
                // (`SceneBadge`).
                let text = context.resolve(Text(durationText).font(Design.Typeface.numericTag).foregroundStyle(Design.textOnColor))
                let room = text.measure(in: CGSize(width: CGFloat.infinity, height: .infinity))
                let box = CGRect(x: 3, y: size.height - 3 - room.height - 2, width: room.width + 8, height: room.height + 2)
                context.fill(Path(roundedRect: box, cornerRadius: radius, style: .continuous), with: .color(.black.opacity(0.6)))
                context.draw(text, in: box.insetBy(dx: 4, dy: 1))
            }
        }
        .decorative()
    }
}

/// The frame at `time` in a file, fitted into its cell.
///
/// The picture is kept with what it is of, and shown only while that is
/// still what the cell asks for: a cell reused for another clip or time
/// shows black until its own picture arrives, never the last one's. A cell
/// that is the same place in the same strip (a tile on the timeline, whose
/// time moves as the clip is retimed or trimmed) can instead
/// `keepsPictureWhileLoading`, so it never flashes black between pictures.
struct FilmstripThumbnail: View {
    let url: URL?
    let time: CMTime
    let height: CGFloat
    var keepsPictureWhileLoading = false
    /// Off, no picture is read: one already kept for this time is shown, or
    /// the one shown stays, until it is on again. For a clip being
    /// dragged, whose pictures would otherwise be read and decoded under
    /// the drag.
    var loads = true
    @State private var loaded: (key: String, image: NSImage)?

    /// With how often files were swapped under their paths, so a picture of
    /// a file as it was is read again.
    private var key: String { "\(url?.path ?? "")|\(time.value)/\(time.timescale)|\(height)|\(FrameThumbnails.generation)" }

    /// A picture already kept is shown in the very pass that asks for it: a
    /// row scrolled back into view waited for its task to fetch it, and
    /// was black for a frame or more.
    private var shown: NSImage? {
        if let loaded, loaded.key == key { return loaded.image }
        if let url, let kept = FrameThumbnails.cached(url: url, time: time, height: height) { return kept }
        return keepsPictureWhileLoading ? loaded?.image : nil
    }

    var body: some View {
        ZStack {
            Rectangle().fill(.black)
            if let shown {
                Image(nsImage: shown)
                    .resizable()
                    .scaledToFit()
            }
        }
        .task(id: loads ? key : nil) {
            let key = key
            guard loads, let url else { return }
            let image = await FrameThumbnails.image(url: url, time: time, height: height)
            // A read under way when the cell went on to another time ends
            // all the same, perhaps after the new one's.
            guard !Task.isCancelled else { return }
            // Nothing to read there: no picture, rather than the last one.
            loaded = image.map { (key, $0) }
        }
    }
}

/// A stretch of a file's sound, as bars on the clip's colour.
struct FilmstripWaveform: View {
    let url: URL?
    /// The stretch, in seconds of the file.
    let fileStart: Double
    let duration: Double
    let color: Color

    var body: some View {
        let waveform = url.flatMap { WaveformCache.shared.waveform(for: $0) }
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(color.opacity(0.55)))
            guard let waveform, !waveform.peaks.isEmpty, size.width > 0 else { return }
            let step: CGFloat = 2
            let reach = max(1, size.height / 2 - 3)
            var path = Path()
            var x: CGFloat = 0
            while x < size.width {
                let start = fileStart + duration * Double(x / size.width)
                let end = fileStart + duration * Double(min(x + step, size.width) / size.width)
                let half = max(0.5, CGFloat(waveform.peak(from: start, to: end)) * reach)
                path.addRect(CGRect(x: x, y: size.height / 2 - half, width: step - 0.6, height: half * 2))
                x += step
            }
            context.fill(path, with: .color(Design.textOnColor.opacity(0.75)))
        }
    }
}
