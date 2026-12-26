import CoreMedia
import CoreTransferable
import Foundation

/// Media being dragged from the browser: pieces of one or more assets (whole
/// clips, scenes or a picked range), or of timelines, in the order they go
/// down. Clips dragged out of the clip bin say so (`binClipIDs`), for the
/// drop to take them out of it. It travels
/// as plain text so it works without a registered content type (this app
/// runs unbundled).
struct MediaDragPayload: Transferable, Equatable {
    private struct Wire: Codable {
        struct Piece: Codable {
            var assetID: UUID
            var startValue: Int64
            var startScale: Int32
            var endValue: Int64
            var endScale: Int32
            /// Present, and true, for a stretch of a timeline.
            var timeline: Bool?
        }

        var pieces: [Piece]
        /// Present for clips of the clip bin.
        var bin: [UUID]?
    }

    private static let prefix = "amv-media:"

    /// Whether `text` is a payload's, without reading the rest of it.
    static func isPayloadText(_ text: String) -> Bool {
        text.hasPrefix(prefix)
    }

    /// The first asset of the drag in progress, set as a drag begins. A drop
    /// target can't read the payload until it is dropped, and the timeline
    /// needs to know sooner whether it is sound, to offer the right kind of
    /// new layer. Left set after the drag; only read during one.
    @MainActor static var draggedAssetID: UUID?

    /// The payload for a drag starting now, noting its first asset and
    /// what it carries (`MediaDragSession`), and with `binClipIDs` that it
    /// is of clips from the clip bin.
    @MainActor static func beginDrag(_ pieces: [MediaPiece], binClipIDs: [UUID] = []) -> MediaDragPayload {
        draggedAssetID = pieces.first?.assetID
        MediaDragSession.shared.begin(pieces, isFromBin: !binClipIDs.isEmpty)
        return MediaDragPayload(pieces: pieces, binClipIDs: binClipIDs)
    }

    var pieces: [MediaPiece]
    /// The clips of the clip bin the pieces are, which leave it once they
    /// are on a timeline; empty for a drag from anywhere else.
    var binClipIDs: [UUID] = []

    init(pieces: [MediaPiece], binClipIDs: [UUID] = []) {
        self.pieces = pieces
        self.binClipIDs = binClipIDs
    }

    /// Several dropped together, as one.
    init(_ payloads: [MediaDragPayload]) {
        self.init(pieces: payloads.flatMap(\.pieces), binClipIDs: payloads.flatMap(\.binClipIDs))
    }

    init?(text: String) {
        guard text.hasPrefix(Self.prefix),
              let wire = try? JSONDecoder().decode(Wire.self, from: Data(text.dropFirst(Self.prefix.count).utf8)),
              !wire.pieces.isEmpty,
              wire.pieces.allSatisfy({ $0.startScale > 0 && $0.endScale > 0 })
        else { return nil }
        pieces = wire.pieces.map {
            MediaPiece(
                assetID: $0.assetID,
                start: CMTime(value: $0.startValue, timescale: $0.startScale),
                end: CMTime(value: $0.endValue, timescale: $0.endScale),
                isTimeline: $0.timeline == true
            )
        }
        binClipIDs = wire.bin ?? []
    }

    var text: String {
        let wire = Wire(pieces: pieces.map {
            Wire.Piece(
                assetID: $0.assetID, startValue: $0.start.value, startScale: $0.start.timescale,
                endValue: $0.end.value, endScale: $0.end.timescale,
                timeline: $0.isTimeline ? true : nil
            )
        }, bin: binClipIDs.isEmpty ? nil : binClipIDs)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = (try? encoder.encode(wire)) ?? Data()
        return Self.prefix + String(decoding: data, as: UTF8.self)
    }

    /// The payload as `onDrag` hands it over, as text, read back by
    /// `loadTransferable` and `dropDestination` like `draggable`'s.
    func itemProvider() -> NSItemProvider {
        NSItemProvider(object: text as NSString)
    }

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: { $0.text }, importing: { text in
            guard let payload = MediaDragPayload(text: text) else { throw CocoaError(.coderInvalidValue) }
            return payload
        })
    }
}
