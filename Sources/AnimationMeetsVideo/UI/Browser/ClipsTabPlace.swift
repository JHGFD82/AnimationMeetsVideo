import CoreMedia
import SwiftUI

/// Keeps the Assets tab where it is as the clips in it change: a scene split
/// or merged, by the scene splitter or a menu, or undone, or a file's scenes
/// found. The lines after the change are other lines, side by side their
/// clips are dealt into rows again, and the list, which knows the height
/// only of the lines it has drawn, came to rest somewhere else.
///
/// What was looked at is found again by what it shows, not by its line: the
/// clip the splitter is on or that is picked, when it is in view, or else the
/// first line in view. It is put back at the height it had in the view.
@MainActor
final class ClipsTabPlace {
    typealias Line = ClipsTabModel.Line
    typealias LineID = ClipsTabModel.LineID

    /// The coordinate space of the list's content.
    nonisolated static let space = "clipsTabLines"

    /// A clip, and where it was in the view.
    struct Held: Equatable {
        var item: BrowserItemID
        /// Where the clip starts in its file, to find what took its place.
        var start: CMTime
        /// Which row of its filmstrip.
        var row: Int
        /// How far down the view the line began, and how tall it was.
        var y: CGFloat
        var height: CGFloat
    }

    let scroller = EdgeAutoScroll()
    /// Where each line drawn is down the content, and the lines the list
    /// has out: one gone from view isn't laid out again as others change.
    var frames: [LineID: CGRect] = [:]
    var shown: Set<LineID> = []
    private(set) var held: Held?
    private var drawn: (revision: Int, sort: BrowserSort)?
    private var settling: Task<Void, Never>?

    /// Before the list is drawn with what is listed as of `revision`: when
    /// that changed, notes the place in `lines`, which are still those on
    /// screen. Sorting them otherwise begins again, and a list at its top
    /// stays there.
    func willDraw(revision: Int, sort: BrowserSort, lines: [Line]?, viewHeight: CGFloat, prefers: (BrowserEntry) -> Bool) {
        defer { drawn = (revision, sort) }
        guard let drawn, drawn.revision != revision else { return }
        settling?.cancel()
        guard drawn.sort == sort, let lines, let offset = scroller.offset, viewHeight > 0 else {
            held = nil
            return
        }
        // Changed again before it was back there: still that place.
        guard held == nil else { return }
        let drawnFrames = frames.filter { shown.contains($0.key) }
        held = Self.place(in: lines, frames: drawnFrames, offset: offset, viewHeight: viewHeight, prefers: prefers)
    }

    /// Whether `item` is in view already: its title and the first row of
    /// its filmstrip, or its place in a row of clips.
    func shows(_ item: BrowserItemID, in lines: [Line], viewHeight: CGFloat) -> Bool {
        guard let offset = scroller.offset else { return false }
        let own = lines.filter { line in line.stripRow == 0 && line.entries.contains { $0.id == item } }
        return !own.isEmpty && own.allSatisfy { line in
            guard shown.contains(line.id), let frame = frames[line.id] else { return false }
            let covered = line.isLabel ? 0 : labelHeight(over: line.id, in: lines)
            return frame.minY >= offset + covered - 1 && frame.maxY <= offset + viewHeight + 1
        }
    }

    /// The line to scroll to for `id` to show, and where in the view; no
    /// anchor to go no further than it takes. One above what shows goes
    /// under the name kept at the top of the list, which would cover it
    /// there; for that name itself, what is first under it.
    func target(toShow id: LineID, in lines: [Line], viewHeight: CGFloat) -> (line: LineID, anchor: UnitPoint?) {
        guard let offset = scroller.offset, var index = lines.firstIndex(where: { $0.id == id }) else { return (id, nil) }
        if lines[index].isLabel, lines.indices.contains(index + 1), !lines[index + 1].isLabel, !lines[index + 1].isGroup { index += 1 }
        let line = lines[index], covered = line.isLabel ? 0 : labelHeight(over: line.id, in: lines)
        guard covered > 0 else { return (id, nil) }
        let isAbove = if shown.contains(line.id), let frame = frames[line.id] {
            frame.minY - covered < offset - 0.5
        } else {
            // Not drawn, so on the far side of what is.
            lines[index...].contains { shown.contains($0.id) && !$0.isLabel }
        }
        let room = viewHeight - (frames[line.id]?.height ?? 0)
        guard isAbove, room > covered else { return (id, nil) }
        return (line.id, UnitPoint(x: 0, y: covered / room))
    }

    /// How tall the name kept over `id` is: none for what is under no
    /// name. One not drawn yet is taken to be as tall as another.
    private func labelHeight(over id: LineID, in lines: [Line]) -> CGFloat {
        guard let index = lines.firstIndex(where: { $0.id == id }),
              let label = lines[...index].last(where: { $0.isLabel || $0.isGroup }), label.isLabel else { return 0 }
        return frames[label.id]?.height ?? lines.lazy.filter(\.isLabel).compactMap { self.frames[$0.id]?.height }.first ?? 0
    }

    /// Lets the place go, for something else to be scrolled to.
    func release() {
        settling?.cancel()
        held = nil
    }

    /// The clip to hold on to among `lines`, as it is in the view.
    static func place(
        in lines: [Line], frames: [LineID: CGRect], offset: CGFloat, viewHeight: CGFloat, prefers: (BrowserEntry) -> Bool
    ) -> Held? {
        let view = offset...(offset + viewHeight)
        var first: Held?
        for line in lines {
            guard let frame = frames[line.id], frame.maxY > view.lowerBound + 1, frame.minY < view.upperBound - 1 else { continue }
            // A name kept at the top isn't where its clip is.
            guard !line.isLabel else { continue }
            let entries = line.entries
            guard let entry = entries.first else { continue }
            func held(_ entry: BrowserEntry) -> Held {
                Held(item: entry.id, start: entry.start, row: line.stripRow, y: frame.minY - offset, height: frame.height)
            }
            if let preferred = entries.first(where: prefers) { return held(preferred) }
            if first == nil { first = held(entry) }
        }
        return offset > 1 ? first : nil
    }

    /// The line to put where `held` was: the same clip's, or with that clip
    /// gone, of the one its footage is in now.
    static func line(for held: Held, in lines: [Line]) -> LineID? {
        func line(of item: BrowserItemID) -> LineID? {
            let shown = lines.filter { $0.entries.contains { $0.id == item } }
            return (shown.last { $0.stripRow <= held.row } ?? shown.first)?.id
        }
        if let same = line(of: held.item) { return same }
        var standing: BrowserEntry?
        for entry in lines.lazy.flatMap(\.entries) where entry.clip.id == held.item.assetID && entry.start <= held.start {
            if standing.map({ $0.start <= entry.start }) ?? true { standing = entry }
        }
        return standing.flatMap { line(of: $0.id) }
    }

    /// Once the list has the new `lines`: scrolls to the place noted, and
    /// again to the point once the lines there have been laid out.
    func settle(in lines: [Line], viewHeight: CGFloat, scroll: (LineID, UnitPoint) -> Void) {
        let ids = Set(lines.map(\.id))
        frames = frames.filter { ids.contains($0.key) }
        guard let held, let line = Self.line(for: held, in: lines) else {
            self.held = nil
            return
        }
        // The line's point that far down it goes to the view's.
        let room = viewHeight - held.height
        scroll(line, UnitPoint(x: 0, y: abs(room) < 1 ? 0 : held.y / room))
        settling = Task { [weak self] in
            // Lines above that come into view are drawn at their real
            // height, which moves this one: until it has stayed put.
            var steady = 0
            for _ in 0..<12 where steady < 3 {
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled, let self else { return }
                guard let frame = self.frames[line], let offset = self.scroller.offset else { continue }
                let wanted = frame.minY - held.y
                if abs(wanted - offset) > 0.5 {
                    self.scroller.scroll(toOffset: wanted)
                    steady = 0
                } else {
                    steady += 1
                }
            }
            self?.held = nil
        }
    }
}

extension ClipsTabModel.Line {
    /// The clips the line shows, in order; none for a heading or a note.
    var entries: [BrowserEntry] {
        switch self {
        case .title(let entry, _), .strip(let entry, _, _, _): [entry]
        case .grid(let cells): cells.map(\.entry)
        case .group, .heading, .credits, .note: []
        }
    }

    /// Which row of its clip's filmstrip the line is; 0 for one that has
    /// the clip's title or all of it.
    var stripRow: Int {
        if case .strip(_, _, let row, _) = self { return row }
        return 0
    }
}
