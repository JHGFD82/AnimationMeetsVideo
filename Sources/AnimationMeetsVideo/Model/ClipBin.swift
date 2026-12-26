import CoreMedia
import Foundation

/// A clip put by in the project's clip bin until it is used: a stretch of
/// one media file, in the file's original time, as a `MediaPiece` is. It
/// goes to a timeline whole (docs/clip-bin.md).
struct BinClip: Identifiable, Equatable, Sendable {
    let id: UUID
    let assetID: UUID
    let start: CMTime
    let end: CMTime

    init(id: UUID = UUID(), assetID: UUID, start: CMTime, end: CMTime) {
        self.id = id
        self.assetID = assetID
        self.start = start
        self.end = end
    }

    /// What it puts on a timeline: all of it.
    var piece: MediaPiece { MediaPiece(assetID: assetID, start: start, end: end) }
    var duration: CMTime { end - start }
}

extension EditingProject {
    /// Whether `piece` can go in the bin, there already or not: a stretch
    /// of a media file of the project. Timelines can't.
    func canStow(_ piece: MediaPiece) -> Bool {
        !piece.isTimeline && piece.start.isNumeric && piece.end.isNumeric && piece.end > piece.start && mediaClip(id: piece.assetID) != nil
    }

    /// The clip of the bin that is `piece`: the same stretch of the same
    /// file, give or take half a frame at each end, which is how far apart
    /// two ways of picking one scene can put its edges. A stretch only
    /// overlapping another's is a clip of its own.
    func binClip(matching piece: MediaPiece) -> BinClip? {
        guard !piece.isTimeline, let media = mediaClip(id: piece.assetID) else { return nil }
        let slack = media.keywordSlack
        return clipBin.first {
            $0.assetID == piece.assetID
                && CMTimeAbsoluteValue($0.start - piece.start) <= slack
                && CMTimeAbsoluteValue($0.end - piece.end) <= slack
        }
    }

    /// Puts pieces in the bin, each a clip of its own. Those there already
    /// (`binClip(matching:)`), or that can't go in it, are passed over.
    /// Returns the clips made, in the pieces' order.
    @discardableResult
    mutating func stow(_ pieces: [MediaPiece]) -> [UUID] {
        var added: [UUID] = []
        for piece in pieces where canStow(piece) && binClip(matching: piece) == nil {
            let clip = BinClip(assetID: piece.assetID, start: piece.start, end: piece.end)
            clipBin.append(clip)
            added.append(clip.id)
        }
        return added
    }

    /// Takes clips out of the bin: used on a timeline, or removed.
    mutating func takeFromBin(_ ids: some Sequence<UUID>) {
        let taken = Set(ids)
        guard !taken.isEmpty, clipBin.contains(where: { taken.contains($0.id) }) else { return }
        clipBin.removeAll { taken.contains($0.id) }
    }

    /// The bin in the order it is shown and placed in: that of the media it
    /// is from (by series, season and episode, then by name, as the
    /// browser's Series order has it), then where in the file each clip
    /// starts. Worked out rather than stored, so clips move to their place
    /// when a file's season or episode is corrected.
    var orderedClipBin: [BinClip] {
        guard clipBin.count > 1 else { return clipBin }
        let binned = Set(clipBin.map(\.assetID))
        let files = BrowserSort.episode.ordered(clips.filter { binned.contains($0.id) })
        let places = Dictionary(uniqueKeysWithValues: files.enumerated().map { ($0.element.id, $0.offset) })
        return clipBin.enumerated().sorted { a, b in
            let (x, y) = (places[a.element.assetID] ?? .max, places[b.element.assetID] ?? .max)
            if x != y { return x < y }
            if a.element.start != b.element.start { return a.element.start < b.element.start }
            if a.element.end != b.element.end { return a.element.end < b.element.end }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// The pieces the bin's clips `ids` put on a timeline, in the bin's
    /// order whatever order they were picked in.
    func binPieces(_ ids: some Sequence<UUID>) -> [MediaPiece] {
        let wanted = Set(ids)
        return orderedClipBin.filter { wanted.contains($0.id) }.map(\.piece)
    }
}
