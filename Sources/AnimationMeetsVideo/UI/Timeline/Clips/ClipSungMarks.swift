import CoreMedia
import SwiftUI

/// Where a Music clip's song is sung: light bars along the clip's foot, on
/// a dark strip that shows once the song has been listened to, so a song
/// with no singing can be told from one not heard yet. Drawn only; the
/// selected clip's are edited through `ClipSungEditor`, over them.
struct ClipSungMarks: View {
    let media: MediaClip
    /// Which file time each point across is.
    let fileTimes: WaveformFileTimes
    let width: CGFloat
    let height: CGFloat
    /// What a drag has made of them, until it is let go.
    var draft: SungRanges?
    /// Off, a song not listened to yet isn't, until it is on again: for a
    /// clip being dragged.
    var loads = true

    /// How tall they are on a clip `clipHeight` tall: taller while they
    /// can be edited, but clear of the clip's name.
    nonisolated static func height(onClip clipHeight: CGFloat, editable: Bool) -> CGFloat {
        editable ? min(12, max(6, clipHeight * 0.28)) : 5
    }

    var body: some View {
        if let sung = draft ?? SungRangesCache.shared.singing(in: media, starts: loads) {
            let places = fileTimes.places(of: sung.ranges, width: width)
            ZStack {
                Rectangle().fill(.black.opacity(0.4))
                Path { path in
                    for place in places {
                        path.addRect(CGRect(x: place.lowerBound, y: 1, width: max(1, place.upperBound - place.lowerBound), height: height - 2))
                    }
                }
                .fill(Design.textOnColor)
            }
            .frame(width: width, height: height)
            .allowsHitTesting(false)
            // The clip's description says it (`ClipBlockView`).
            .accessibilityHidden(true)
        }
    }
}

/// Takes the drags that correct where the selected clip's song is sung
/// (`SungStroke`): an end of a bar moves it, across a gap marks it, across
/// a bar clears it. Clicks and the menu are the clip's.
struct ClipSungEditor<Menu: View>: View {
    let media: MediaClip
    let fileTimes: WaveformFileTimes
    let width: CGFloat
    let height: CGFloat
    @Binding var draft: SungRanges?
    /// When a point across plays, in the timeline's time.
    let timelineTime: (CGFloat) -> CMTime
    let onEdit: (SungRanges) -> Void
    let onClick: () -> Void
    @ViewBuilder let menu: Menu

    /// How near an end of a bar the pointer takes hold of it.
    private var reach: CGFloat { 5 }

    /// The drag under way, and the singing when it began.
    @State private var begun: (stroke: SungStroke, sung: SungRanges)?
    @State private var isOverEnd = false
    @State private var escape = EscapableDrag()
    @Environment(DragTimecodeReadout.self) private var readout: DragTimecodeReadout?

    private func strokeBegun(atX x: CGFloat, in sung: SungRanges) -> SungStroke {
        SungStroke(at: fileTimes.seconds(atX: x), near: fileTimes.ranges(fromX: x - reach, to: x + reach), in: sung)
    }

    private func putBack() {
        begun = nil
        draft = nil
        readout?.hide()
    }

    var body: some View {
        if let sung = SungRangesCache.shared.singing(in: media, starts: false) {
            Color.clear
                .frame(width: width, height: height)
                .contentShape(Rectangle())
                .onContinuousHover(coordinateSpace: .local) { phase in
                    guard case .active(let location) = phase else { return }
                    let over = strokeBegun(atX: location.x, in: sung).movesEnd
                    if over != isOverEnd { isOverEnd = over }
                }
                .timelinePointer(isOverEnd ? .sideways(.arrow) : .tool(.arrow), .foot)
                .help("Where the song is sung: drag an end to move it, across a gap to mark it, or across a bar to clear it")
                .contextMenu { menu }
                .onTapGesture(perform: onClick)
                .gesture(
                    // Past three points, so a click is the clip's.
                    DragGesture(minimumDistance: 3, coordinateSpace: .local)
                        .onChanged { value in
                            guard escape.follow(onEscape: putBack) else { return }
                            let stroke = begun?.stroke ?? strokeBegun(atX: value.startLocation.x, in: sung)
                            let original = begun?.sung ?? sung
                            if begun == nil { begun = (stroke: stroke, sung: original) }
                            let x = value.location.x.clamped(between: 0, and: width)
                            draft = stroke.result(of: original, at: fileTimes.seconds(atX: x))
                            readout?.show(timelineTime(x), from: timelineTime(value.startLocation.x))
                        }
                        .onEnded { _ in
                            let commits = escape.end(), made = draft, was = begun?.sung
                            // The project has the edit before this returns.
                            if commits, let made, made != was { onEdit(made) }
                            putBack()
                        }
                )
                .onDisappear { if draft != nil { putBack() } }
        }
    }
}

extension SungRangesCache {
    /// Where the song is sung: as the person corrected it, else as heard;
    /// nil while neither is known. See `ranges(for:starts:)`.
    func singing(in media: MediaClip, starts: Bool) -> SungRanges? {
        media.correctedSinging ?? media.url.flatMap { ranges(for: $0, starts: starts) }
    }
}

extension WaveformFileTimes {
    /// Where across, from 0 to `width`, stretches of the file are shown,
    /// joined where they touch. `ranges` are in order and apart. A stretch
    /// shows more than once in a looped clip, and backwards in a reversed
    /// one.
    func places(of ranges: [ClosedRange<Double>], width: CGFloat) -> [ClosedRange<CGFloat>] {
        guard width > 0, !ranges.isEmpty else { return [] }
        var places: [ClosedRange<CGFloat>] = []
        for index in anchors.indices.dropLast() {
            let a = anchors[index], b = anchors[index + 1]
            guard b.x > a.x else { continue }
            // The end stretches go on past their anchors.
            let from = index == 0 ? 0 : max(0, a.x), to = index == anchors.count - 2 ? width : min(width, b.x)
            guard to > from else { continue }
            let slope = (b.seconds - a.seconds) / Double(b.x - a.x)
            func seconds(_ x: CGFloat) -> Double { a.seconds + slope * Double(x - a.x) }
            let low = min(seconds(from), seconds(to)), high = max(seconds(from), seconds(to))
            // The first range ending past what the stretch starts at.
            var first = 0, end = ranges.count
            while first < end {
                let middle = (first + end) / 2
                if ranges[middle].upperBound > low { end = middle } else { first = middle + 1 }
            }
            for range in ranges[first...] {
                guard range.lowerBound < high || (slope == 0 && range.contains(low)) else { break }
                guard slope != 0 else {
                    // Held on one moment, which is sung.
                    places.append(from...to)
                    break
                }
                let ends = [range.lowerBound, range.upperBound].map { (a.x + CGFloat(($0 - a.seconds) / slope)).clamped(between: from, and: to) }
                places.append(min(ends[0], ends[1])...max(ends[0], ends[1]))
            }
        }
        return places.sorted { $0.lowerBound < $1.lowerBound }.reduce(into: []) { joined, place in
            if let last = joined.last, place.lowerBound <= last.upperBound + 0.01 {
                joined[joined.count - 1] = last.lowerBound...max(last.upperBound, place.upperBound)
            } else {
                joined.append(place)
            }
        }
    }
}
