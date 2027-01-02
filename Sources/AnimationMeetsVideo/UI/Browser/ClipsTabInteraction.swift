import AppKit
import CoreMedia
import SwiftUI

/// What the Assets tab's clicks, drags and keys do to what is picked, apart
/// from the view: the selection, the clip the arrow keys move from, and the
/// range being dragged out. What else they do (skimming, adding to the
/// timeline, removing media) comes back as effects for the view to carry
/// out, so this can be tested without one. See docs/browser.md,
/// "Selecting" and "Keyboard and VoiceOver".
struct ClipsTabInteraction {
    typealias Snapshot = ClipsTabModel.Snapshot

    /// A range being dragged out: the clip dragged on, and the end that
    /// stays put, in seconds from its start (in another scene, when the
    /// range runs on into one).
    struct RangeDrag: Equatable {
        var item: BrowserItemID
        var anchor: Double
    }

    /// The viewer's skimming, as much of it as the keys read.
    struct Skim: Equatable {
        /// The clip skimmed, when it is one of this tab's.
        var item: BrowserItemID?
        var seconds: Double = 0
        /// Whether anything is skimmed, this tab's or not.
        var isActive = false

        static let none = Skim()

        /// Where `entry` is skimmed, in seconds into it; nil when it isn't.
        func seconds(in entry: BrowserEntry) -> Double? { item == entry.id ? seconds : nil }
    }

    enum PressEffect: Equatable {
        case none
        /// Show `entry` in the viewer at `at` seconds into it.
        case skim(BrowserEntry, at: Double)
        /// A double-click: open what `entry` is worked on in.
        case open(BrowserEntry)
    }

    enum KeyEffect: Equatable {
        case skim(BrowserEntry, at: Double)
        case step(frames: Int)
        case endSkim
        case addToTimeline([MediaPiece], from: BrowserItemID)
        /// Edit the name of this media in place.
        case rename(UUID)
        /// Take the media wholly selected out of the project, or beep.
        case removeSelection
        /// Scroll the list so this shows, going down it or up.
        case show(ClipsTabModel.Stop, goingDown: Bool)
        /// Open or close a heading over what is under it.
        case setOpen(ClipsTabModel.LineID, Bool)
    }

    enum KeyOutcome: Equatable {
        /// Left for the rest of the app.
        case unhandled
        /// Taken, with what the view does next, in order.
        case handled([KeyEffect])
    }

    var picked = BrowserSelection<BrowserItemID>()
    /// Where the arrow keys move from: the last clip clicked or stepped to.
    var cursor: BrowserItemID? { didSet { heading = nil } }
    /// The heading last clicked or stepped to, which the arrow keys then
    /// move from instead of `cursor`; nil once a clip is.
    var heading: ClipsTabModel.LineID? { didSet { column = nil } }
    /// How far across Up and Down go, through rows of clips side by side:
    /// kept from the clip they left, so rows of other widths, and headings,
    /// on the way don't move it.
    private var column: CGFloat?
    var rangeDrag: RangeDrag?

    // MARK: - Clicks and presses

    /// A click on a clip, on its title or its strip, `seconds` into it when
    /// known: Command adds it or takes it out, Shift selects the run from
    /// the last one clicked, and a plain click selects it alone (keeping
    /// the range when inside it, whichever of its scenes is clicked).
    mutating func click(_ id: BrowserItemID, flags: NSEvent.ModifierFlags, snapshot: Snapshot, at seconds: Double? = nil) {
        cursor = id
        if flags.contains(.command) {
            picked.commandClick(id)
        } else if flags.contains(.shift) {
            picked.shiftClick(id, in: snapshot.order)
        } else if let range = picked.range, range.item != id, let entry = snapshot.byID[id],
                  let part = ClipsTabModel.rangePart(of: entry, picked: picked, snapshot: snapshot) {
            // A scene the range runs on into.
            if let seconds, part.span.contains(seconds) { return }
            picked.click(range.item)
            picked.click(id)
        } else {
            picked.click(id, at: seconds)
        }
    }

    /// Whether a press tracks a range once it moves: on a handle, or off
    /// what is selected (with Option, anywhere). Nothing is picked until it
    /// moves, so a press let go in place is still a click.
    mutating func pressBegan(
        entry: BrowserEntry, layout: FilmstripLayout, point: CGPoint, flags: NSEvent.ModifierFlags, snapshot: Snapshot
    ) -> Bool {
        if let fixed = fixedEnd(entry: entry, layout: layout, at: point, snapshot: snapshot) {
            rangeDrag = RangeDrag(item: entry.id, anchor: fixed)
            return true
        }
        // Command and Shift add to the selection, which ranges never do.
        guard flags.isDisjoint(with: [.command, .shift]) else { return false }
        let seconds = layout.seconds(at: point)
        guard flags.contains(.option) || !pressDrags(entry, at: seconds, snapshot: snapshot) else { return false }
        rangeDrag = RangeDrag(item: entry.id, anchor: entry.snapped(seconds))
        return true
    }

    /// The far end from the range's handle at `point` on `entry`'s strip, in
    /// seconds from its start, which stays put while the handle is dragged;
    /// nil off the handles.
    func fixedEnd(entry: BrowserEntry, layout: FilmstripLayout, at point: CGPoint, snapshot: Snapshot) -> Double? {
        guard let part = ClipsTabModel.rangePart(of: entry, picked: picked, snapshot: snapshot), !part.runsOn.isEmpty,
              let ends = ClipsTabModel.rangeSeconds(from: entry, picked: picked, snapshot: snapshot)
        else { return picked.handle(of: entry.id, at: point, in: layout) }
        switch BrowserSelection<BrowserItemID>.handle(on: part.span, runsOn: part.runsOn, at: point, in: layout) {
        case .start: return ends.end
        case .end: return ends.start
        case nil: return nil
        }
    }

    /// Whether `seconds` into `entry` is in the range picked.
    private func isInRange(_ entry: BrowserEntry, at seconds: Double, snapshot: Snapshot) -> Bool {
        ClipsTabModel.rangePart(of: entry, picked: picked, snapshot: snapshot)?.span.contains(seconds) == true
    }

    /// `BrowserSelection.pressDrags`, for a range over several scenes too.
    private func pressDrags(_ entry: BrowserEntry, at seconds: Double, snapshot: Snapshot) -> Bool {
        picked.range == nil ? picked.contains(entry.id) : isInRange(entry, at: seconds, snapshot: snapshot)
    }

    /// A press on a strip let go in place, moved while tracking a range, or
    /// let go after tracking one. Without `skimming`, a click shows the
    /// frame clicked.
    mutating func pressed(
        _ press: FilmstripPress, entry: BrowserEntry, layout: FilmstripLayout, snapshot: Snapshot, skimming: Bool
    ) -> PressEffect {
        switch press {
        case .click(let point, let flags, let clickCount):
            rangeDrag = nil
            if !flags.isDisjoint(with: [.command, .shift]) {
                click(entry.id, flags: flags, snapshot: snapshot)
            } else if picked.range == nil || fixedEnd(entry: entry, layout: layout, at: point, snapshot: snapshot) == nil {
                let seconds = layout.seconds(at: point)
                click(entry.id, flags: flags, snapshot: snapshot, at: seconds)
                if clickCount == 2 { return .open(entry) }
                if !skimming { return .skim(entry, at: seconds) }
            } else {
                cursor = entry.id
            }
            return .none
        case .track(let point):
            guard let rangeDrag, rangeDrag.item == entry.id else { return .none }
            let seconds = layout.seconds(at: point)
            ClipsTabModel.pickRange(in: &picked, from: rangeDrag.anchor, to: entry.snapped(seconds), of: entry, snapshot: snapshot)
            // The viewer shows the end being dragged, as skimming does.
            return .skim(entry, at: seconds)
        case .endTrack:
            rangeDrag = nil
            // A drag too short to span a frame picks the whole clip.
            if let range = picked.range, range.item == entry.id, range.end - range.start < entry.frameSeconds {
                picked.click(entry.id)
            }
            return .none
        }
    }

    // MARK: - Dragging

    /// Settles what a drag from `point`, pressed with `flags`, carries
    /// before it is worked out: a clip not selected joins the selection as
    /// a Command- or Shift-click would have put it, unless the drag starts
    /// inside its range. Only a press with Command or Shift gets this far
    /// on a clip not selected, since any other press on one picks a range
    /// instead (`pressBegan`), and a quick Command-click that slips a few
    /// points is one of those: it must not drop what was picked before.
    mutating func pickForDrag(
        entry: BrowserEntry, layout: FilmstripLayout, at point: CGPoint, flags: NSEvent.ModifierFlags, snapshot: Snapshot
    ) {
        if isInRange(entry, at: layout.seconds(at: point), snapshot: snapshot) { return }
        guard !picked.contains(entry.id) else { return }
        picked.joinForDrag(entry.id, adding: flags.contains(.command), extending: flags.contains(.shift), in: snapshot.order)
        cursor = entry.id
    }

    /// What a drag from `point` carries: the range when it starts inside
    /// the clip's range, otherwise the clip, or every selected clip when it
    /// is one of them.
    func draggedPieces(entry: BrowserEntry, layout: FilmstripLayout, at point: CGPoint, snapshot: Snapshot) -> [MediaPiece] {
        if isInRange(entry, at: layout.seconds(at: point), snapshot: snapshot),
           let piece = ClipsTabModel.rangePiece(picked: picked, snapshot: snapshot) {
            return [piece]
        }
        return ClipsTabModel.dragPieces(for: picked.dragged(from: entry.id, in: snapshot.order), snapshot: snapshot)
    }

    // MARK: - Keys

    /// The clip the keyboard skims: the one last stepped to or clicked
    /// while it is selected, otherwise the first selected.
    func keyboardEntry(_ snapshot: Snapshot) -> BrowserEntry? {
        let id = cursor.flatMap { picked.contains($0) ? $0 : nil } ?? picked.ordered(in: snapshot.order).first
        return id.flatMap { snapshot.byID[$0] }
    }

    /// Sets the start or end of `entry`'s range where it is skimmed, keeping
    /// the other end, in whichever scene of the file it is, as Final Cut
    /// keeps a clip's. With no range in the file, or one whose other end is
    /// on the wrong side, the other end is the clip's own. False when it
    /// isn't skimmed.
    @discardableResult
    mutating func setRangeEnd(
        _ end: BrowserSelection<BrowserItemID>.RangeEnd, of entry: BrowserEntry, skim: Skim, snapshot: Snapshot
    ) -> Bool {
        guard let at = skim.seconds(in: entry) else { return false }
        let old = picked.range
        if let range = ClipsTabModel.rangeSeconds(from: entry, picked: picked, snapshot: snapshot),
           end == .start ? range.end > at : range.start < at {
            ClipsTabModel.pickRange(in: &picked, from: end == .start ? at : range.start, to: end == .start ? range.end : at, of: entry, snapshot: snapshot)
            // The same range moved: not one to come back to as it was.
            if let old, picked.range?.item != old.item { picked.forgetRanges { $0 == old.item } }
        } else {
            let other = end == .start ? entry.seconds : 0
            ClipsTabModel.pickRange(in: &picked, from: at, to: other, of: entry, snapshot: snapshot)
        }
        cursor = entry.id
        return true
    }

    /// Up and Down move the selection by the rows on screen, headings
    /// included (Shift extends it); Left and Right go along clips side by
    /// side, and open, close and go to headings (`moveAcross`); Return renames
    /// the one clip selected, as in the Finder and the Timelines tab; E
    /// adds the selection to the end of the timeline, as Final Cut's
    /// Append, and Delete (or Command-Delete) takes the media wholly
    /// selected out of the project. Option-Left and
    /// Option-Right skim the selected clip a frame at a time (ten with
    /// Shift), I and O set the range's ends where it is skimmed, X selects
    /// the whole of it, dropping the range, and Escape stops skimming.
    ///
    /// `rows` are the rows on screen; without them, each clip of `snapshot`
    /// is one.
    mutating func handleKey(
        _ key: KeyEquivalent, modifiers: EventModifiers, snapshot: Snapshot, rows: [ClipsTabModel.StopRow]? = nil, skim: Skim
    ) -> KeyOutcome {
        let rows = rows ?? snapshot.order.map { ClipsTabModel.StopRow(stops: [.item($0)]) }
        switch key {
        case .leftArrow, .rightArrow:
            if modifiers.isDisjoint(with: [.option, .command, .control]) {
                return moveAcross(key == .leftArrow ? -1 : 1, extending: modifiers.contains(.shift), rows: rows, snapshot: snapshot)
            }
            guard modifiers.contains(.option), let entry = keyboardEntry(snapshot) else { return .unhandled }
            let frames = (modifiers.contains(.shift) ? 10 : 1) * (key == .leftArrow ? -1 : 1)
            var effects: [KeyEffect] = []
            if skim.seconds(in: entry) == nil {
                effects.append(.skim(entry, at: ClipsTabModel.rangePart(of: entry, picked: picked, snapshot: snapshot)?.span.start ?? 0))
            }
            return .handled(effects + [.step(frames: frames)])
        case "i", "o":
            guard modifiers.isDisjoint(with: [.command, .option, .control, .shift]),
                  let entry = skim.item.flatMap({ snapshot.byID[$0] }) ?? keyboardEntry(snapshot),
                  setRangeEnd(key == "i" ? .start : .end, of: entry, skim: skim, snapshot: snapshot)
            else { return .unhandled }
            return .handled([])
        case "x":
            guard modifiers.isDisjoint(with: [.command, .option, .control, .shift]),
                  let entry = skim.item.flatMap({ snapshot.byID[$0] }) ?? keyboardEntry(snapshot)
            else { return .unhandled }
            picked.clickWhole(entry.id)
            cursor = entry.id
            return .handled([])
        case .escape:
            return skim.isActive ? .handled([.endSkim]) : .unhandled
        case .return:
            // Only a whole clip has a name of its own to edit; a scene is
            // named for its clip.
            guard modifiers.isEmpty, picked.items.count == 1, let only = picked.items.first,
                  let entry = snapshot.byID[only], entry.sceneNumber == nil
            else { return .unhandled }
            return .handled([.endSkim, .rename(entry.clip.id)])
        case "e":
            guard modifiers.isDisjoint(with: [.command, .option, .control, .shift]),
                  let first = picked.range?.item ?? picked.ordered(in: snapshot.order).first
            else { return .unhandled }
            return .handled([.addToTimeline(ClipsTabModel.piecesToAdd(from: first, snapshot: snapshot, picked: picked), from: first)])
        case .delete, .deleteForward:
            // Command-Delete removes too, as in the Finder.
            guard modifiers.isDisjoint(with: [.control, .option, .shift]), !picked.items.isEmpty else { return .unhandled }
            return .handled([.removeSelection])
        case .upArrow, .downArrow:
            return moveDown(key == .upArrow ? -1 : 1, extending: modifiers.contains(.shift), rows: rows, snapshot: snapshot)
        default:
            return .unhandled
        }
    }

    // MARK: - Moving through the rows

    /// Picks all that is under `heading`, as a click on it does: with
    /// Command beside what is picked, with Shift the run to it. The arrow
    /// keys go on from it.
    mutating func pick(_ heading: ClipsTabModel.LineID, flags: NSEvent.ModifierFlags, snapshot: Snapshot) {
        picked.clickAll(
            snapshot.itemsUnder[heading] ?? [],
            adding: flags.contains(.command), extending: flags.contains(.shift), in: snapshot.order
        )
        self.heading = heading
    }

    /// Where the arrow keys move from: the row, and the place along it. A
    /// clip hidden since under a closed heading is left from there. Nil
    /// when nothing clicked or stepped to is listed.
    private func place(in rows: [ClipsTabModel.StopRow], snapshot: Snapshot) -> (row: Int, along: Int)? {
        func find(_ stop: ClipsTabModel.Stop) -> (row: Int, along: Int)? {
            for (row, stops) in rows.enumerated() {
                if let along = stops.stops.firstIndex(of: stop) { return (row, along) }
            }
            return nil
        }
        let over: [ClipsTabModel.LineID]
        if let heading {
            if let place = find(.heading(heading)) { return place }
            over = snapshot.itemsUnder[heading]?.first.flatMap { snapshot.headingsOver[$0] } ?? []
        } else if let cursor {
            if let place = find(.item(cursor)) { return place }
            over = snapshot.headingsOver[cursor] ?? []
        } else {
            return nil
        }
        return over.lazy.compactMap { find(.heading($0)) }.first
    }

    /// The rows past the heading in `row` that are under it, clips and
    /// headings both, which follow it without a break; none of a closed one.
    private func rowsUnder(_ row: Int, in rows: [ClipsTabModel.StopRow], snapshot: Snapshot) -> Range<Int> {
        guard let heading = rows[row].heading else { return row + 1..<row + 1 }
        let items = Set(snapshot.itemsUnder[heading] ?? [])
        let end = rows[(row + 1)...].firstIndex { next in
            let item: BrowserItemID? = switch next.stops.first {
            case .item(let item): item
            case .heading(let heading): snapshot.itemsUnder[heading]?.first
            case nil: nil
            }
            return !(item.map(items.contains) ?? false)
        }
        return row + 1..<(end ?? rows.count)
    }

    /// Up or Down: to the clip nearest across in the next row, or to the
    /// heading there. Extending goes past open headings, whose clips it
    /// takes one by one, and takes all that is under a closed one.
    private mutating func moveDown(_ by: Int, extending: Bool, rows: [ClipsTabModel.StopRow], snapshot: Snapshot) -> KeyOutcome {
        guard !rows.isEmpty else { return .unhandled }
        let from = place(in: rows, snapshot: snapshot)
        var target = from.map { $0.row + by } ?? (by > 0 ? 0 : rows.count - 1)
        if extending, by > 0, let from, rows[from.row].heading != nil {
            // The whole of what is under it is picked already.
            target = rowsUnder(from.row, in: rows, snapshot: snapshot).upperBound
        }
        let across = column ?? from.flatMap { rows[$0.row].isGrid ? rows[$0.row].centers[$0.along] : nil }
        if extending {
            while rows.indices.contains(target), rows[target].heading != nil,
                  !rowsUnder(target, in: rows, snapshot: snapshot).isEmpty {
                target += by
            }
            // Only open headings that way: as far as it goes.
            guard rows.indices.contains(target) else { return .handled([.endSkim]) }
        }
        target = target.clamped(between: 0, and: rows.count - 1)
        guard let stop = rows[target].stop(nearest: across) else { return .unhandled }
        go(to: stop, extending: extending, snapshot: snapshot)
        column = across
        return .handled([.endSkim, .show(stop, goingDown: by > 0)])
    }

    /// Left or Right. Among clips side by side, the one before or after,
    /// row after row (Shift extends to it). On a heading, Right opens it,
    /// then goes to the first under it; Left closes it, then goes to the
    /// heading over it. On a clip with a filmstrip of its own Left goes to
    /// its heading, and Right is left alone.
    private mutating func moveAcross(_ by: Int, extending: Bool, rows: [ClipsTabModel.StopRow], snapshot: Snapshot) -> KeyOutcome {
        guard let from = place(in: rows, snapshot: snapshot) else { return .unhandled }
        let row = rows[from.row]
        let stop: ClipsTabModel.Stop?
        if let heading = row.heading {
            guard !extending else { return .unhandled }
            let isClosed = rowsUnder(from.row, in: rows, snapshot: snapshot).isEmpty
            if by > 0 {
                if isClosed { return .handled([.setOpen(heading, true)]) }
                stop = rows.indices.contains(from.row + 1) ? rows[from.row + 1].stops.first : nil
            } else {
                if !isClosed { return .handled([.setOpen(heading, false)]) }
                stop = Self.heading(over: heading, snapshot: snapshot).map { .heading($0) }
            }
        } else if row.isGrid {
            if row.stops.indices.contains(from.along + by) {
                stop = row.stops[from.along + by]
            } else {
                var next = from.row + by
                // Extending takes clips, so it goes past the headings.
                while extending, rows.indices.contains(next), rows[next].heading != nil { next += by }
                stop = rows.indices.contains(next) ? (by > 0 ? rows[next].stops.first : rows[next].stops.last) : nil
            }
        } else if by < 0, !extending, case .item(let item)? = row.stops.first {
            stop = snapshot.headingsOver[item]?.first.map { .heading($0) }
        } else {
            stop = nil
        }
        guard let stop else { return .unhandled }
        go(to: stop, extending: extending, snapshot: snapshot)
        return .handled([.endSkim, .show(stop, goingDown: by > 0)])
    }

    /// The heading over `heading`: a season's series, a video's season.
    private static func heading(over heading: ClipsTabModel.LineID, snapshot: Snapshot) -> ClipsTabModel.LineID? {
        guard let first = snapshot.itemsUnder[heading]?.first, let chain = snapshot.headingsOver[first] else { return nil }
        return chain.firstIndex(of: heading).flatMap { chain.indices.contains($0 + 1) ? chain[$0 + 1] : nil }
    }

    private mutating func go(to stop: ClipsTabModel.Stop, extending: Bool, snapshot: Snapshot) {
        switch stop {
        case .item(let item):
            if extending { picked.shiftClick(item, in: snapshot.order) } else { picked.click(item) }
            cursor = item
        case .heading(let heading):
            pick(heading, flags: extending ? .shift : [], snapshot: snapshot)
        }
    }

    // MARK: - Show in Assets

    /// Picks the footage a timeline clip plays: the part of the scene (or
    /// clip) it plays as a range, the whole of it when it plays all of it,
    /// or every scene it plays across. Returns the first of them, to scroll
    /// to; nil when the asset isn't listed.
    mutating func revealSelection(for piece: MediaPiece, snapshot: Snapshot) -> BrowserItemID? {
        let entries = snapshot.entriesByAsset[piece.assetID] ?? []
        let covered = entries.filter { $0.start < piece.end && CMTimeAdd($0.start, $0.duration) > piece.start }
        guard let first = covered.first ?? entries.first else { return nil }
        if covered.count > 1 {
            // By name, not as a run: an opening it crosses is listed apart.
            picked.clickAll(covered.map(\.id), adding: false, extending: false, in: snapshot.order)
        } else {
            let from = CMTimeSubtract(piece.start, first.start).seconds
            let to = CMTimeSubtract(piece.end, first.start).seconds
            let slack = first.frameSeconds / 2
            if from <= slack, to >= first.seconds - slack {
                picked.click(first.id, restoring: false)
            } else {
                picked.setRange(of: first.id, from: from, to: to, duration: first.seconds)
            }
        }
        cursor = first.id
        return first.id
    }
}
