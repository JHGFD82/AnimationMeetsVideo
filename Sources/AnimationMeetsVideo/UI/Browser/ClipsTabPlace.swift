import CoreMedia
import SwiftUI

/// Keeps the Assets tab where it is as the clips in it change: a scene split
/// or merged, by the scene splitter or a menu, or undone, or a file's scenes
/// found. The lines after the change are other lines, and side by side their
/// clips are dealt into rows again. It also has the lines' layout
/// (`ClipsTabLayout`), and scrolls to them, drawn or not.
///
/// What was looked at is found again by what it shows, not by its line: the
/// clip the splitter is on or that is picked, when it is in view, or else the
/// first line in view. It is put back at the height it had in the view.
@MainActor
final class ClipsTabPlace {
    typealias Line = ClipsTabModel.Line
    typealias LineID = ClipsTabModel.LineID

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
    let window = ClipsTabWindow()
    private(set) var layout = ClipsTabLayout()
    /// What `layout` is of.
    private var laidOut: (lines: [Line], width: CGFloat, revision: Int)?
    /// How tall the lines drawn so far were, and lines of each kind: the
    /// least, since a name has more under it only for a while (a file being
    /// looked through).
    private var heights: [LineID: (kind: ClipsTabLayout.Kind, height: CGFloat)] = [:]
    private var usual: [ClipsTabLayout.Kind: CGFloat] = [:]
    /// What to keep where it is in the view as the lines over it turn out
    /// another height.
    private var anchor: (line: LineID, y: CGFloat)?
    /// The lines drawn now.
    var shown: Set<LineID> = []
    /// Where each line is down the content.
    var frames: [LineID: CGRect] {
        Dictionary(layout.lines.compactMap { line in layout.frame(of: line.id).map { (line.id, $0) } }, uniquingKeysWith: { first, _ in first })
    }
    private(set) var held: Held?
    private var drawn: (revision: Int, sort: BrowserSort)?
    private var settling: Task<Void, Never>?

    /// The layout of `lines`, worked out again only for other lines, another
    /// width, or heights found to be others.
    func layOut(_ lines: [Line], width: CGFloat) -> ClipsTabLayout {
        let revision = window.revision
        if let laidOut, laidOut.width == width, laidOut.lines == lines {
            guard laidOut.revision != revision else { return layout }
            noteAnchor()
            layout.place(height)
        } else {
            layout = ClipsTabLayout(lines: lines, width: width, height: height)
            heights = heights.filter { layout.index[$0.key] != nil }
        }
        laidOut = (lines, width, revision)
        return layout
    }

    private func height(_ line: LineID, _ kind: ClipsTabLayout.Kind) -> CGFloat {
        if let drawn = heights[line], drawn.kind == kind { return drawn.height }
        return usual[kind] ?? kind.guess
    }

    /// A line drawn is `height` tall.
    func measured(_ line: LineID, _ kind: ClipsTabLayout.Kind, height: CGFloat) {
        guard height > 0, let place = layout.index[line] else { return }
        heights[line] = (kind, height)
        let isLeast = height < usual[kind] ?? .infinity
        if isLeast { usual[kind] = height }
        if isLeast || abs(layout.height(at: place) - height) > 0.1 { window.heightsChanged() }
    }

    /// Notes the first line in view, before the lines are put elsewhere.
    private func noteAnchor() {
        guard anchor == nil, held == nil, settling == nil, let offset = scroller.offset, offset > 1,
              let first = layout.drawn(from: offset, to: offset + 1).last
        else { return }
        anchor = (layout.lines[first].id, layout.tops[first] - offset)
    }

    /// Once lines have been put elsewhere, scrolls for what was in view to
    /// be where it was.
    func keepInView(viewHeight: CGFloat) {
        defer { anchor = nil }
        guard let anchor, settling == nil, let frame = layout.frame(of: anchor.line) else { return }
        settle(at: { [weak self] in self?.layout.frame(of: anchor.line).map { $0.minY - anchor.y } ?? frame.minY - anchor.y })
    }

    /// Before the list is drawn with what is listed as of `revision`: when
    /// that changed, notes the place in `lines`, which are still those on
    /// screen. Sorting them otherwise begins again, and a list at its top
    /// stays there.
    func willDraw(revision: Int, sort: BrowserSort, lines: [Line]?, viewHeight: CGFloat, prefers: (BrowserEntry) -> Bool) {
        defer { drawn = (revision, sort) }
        guard let drawn, drawn.revision != revision else { return }
        stopSettling()
        guard drawn.sort == sort, let lines, let offset = scroller.offset, viewHeight > 0 else {
            held = nil
            return
        }
        // Changed again before it was back there: still that place.
        guard held == nil else { return }
        held = Self.place(in: lines, frames: frames, offset: offset, viewHeight: viewHeight, prefers: prefers)
    }

    /// Whether `item` is in view already: its title and the first row of
    /// its filmstrip, or its place in a row of clips.
    func shows(_ item: BrowserItemID, in lines: [Line], viewHeight: CGFloat) -> Bool {
        guard let offset = scroller.offset else { return false }
        let own = lines.filter { line in line.stripRow == 0 && line.entries.contains { $0.id == item } }
        return !own.isEmpty && own.allSatisfy { line in
            guard let frame = layout.frame(of: line.id) else { return false }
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
        guard let frame = layout.frame(of: line.id) else { return (id, nil) }
        let room = viewHeight - frame.height
        guard frame.minY - covered < offset - 0.5, room > covered else { return (id, nil) }
        return (line.id, UnitPoint(x: 0, y: covered / room))
    }

    /// How tall the name kept over `id` is: none for what is under no
    /// name.
    private func labelHeight(over id: LineID, in lines: [Line]) -> CGFloat {
        guard let index = lines.firstIndex(where: { $0.id == id }),
              let label = lines[...index].last(where: { $0.isLabel || $0.isGroup }), label.isLabel else { return 0 }
        return layout.frame(of: label.id)?.height ?? 0
    }

    /// Lets the place go, for something else to be scrolled to.
    func release() {
        stopSettling()
        held = nil
    }

    private func stopSettling() {
        settling?.cancel()
        settling = nil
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

    /// Scrolls to `line`: its point as far down it as `anchor` says goes to
    /// the view's, or with none, no further than it takes to show it.
    func scroll(to line: LineID, anchor: UnitPoint? = nil, viewHeight: CGFloat, animated: Bool = false) {
        func wanted() -> CGFloat? {
            guard let frame = layout.frame(of: line), let offset = scroller.offset else { return nil }
            if let anchor { return frame.minY + (frame.height - viewHeight) * anchor.y }
            return frame.minY < offset || frame.height > viewHeight ? frame.minY : max(offset, frame.maxY - viewHeight)
        }
        if animated, let offset = wanted() {
            stopSettling()
            return scroller.scroll(toOffset: offset, animated: true)
        }
        settle(at: wanted)
    }

    /// Scrolls to the list's first line, or past its last to whatever the
    /// tab ends with.
    func scrollToEnd(_ edge: VerticalEdge) {
        release()
        settle(at: { edge == .top ? 0 : .greatestFiniteMagnitude })
    }

    /// Once the list has the new `lines`: scrolls to the place noted.
    func settle(in lines: [Line], viewHeight: CGFloat) {
        guard let held, let line = Self.line(for: held, in: lines) else {
            self.held = nil
            return
        }
        settle(at: { [weak self] in self?.layout.frame(of: line).map { $0.minY - held.y } }) { [weak self] in self?.held = nil }
    }

    /// Scrolls to where `offset` says, and again as the lines drawn there
    /// turn out another height than they were taken to be, which moves it:
    /// until it has stayed put.
    private func settle(at offset: @escaping () -> CGFloat?, then done: @escaping () -> Void = {}) {
        stopSettling()
        if let wanted = offset() { scroller.scroll(toOffset: wanted) }
        settling = Task { [weak self] in
            var steady = 0
            var last: CGFloat?
            for _ in 0..<12 where steady < 3 {
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled, let self else { return }
                guard let wanted = offset() else { continue }
                // As near as the list's ends allow.
                let isThere = self.scroller.scroll(toOffset: wanted)
                steady = isThere || last == self.scroller.offset ? steady + 1 : 0
                last = self.scroller.offset
            }
            guard !Task.isCancelled else { return }
            self?.settling = nil
            done()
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
