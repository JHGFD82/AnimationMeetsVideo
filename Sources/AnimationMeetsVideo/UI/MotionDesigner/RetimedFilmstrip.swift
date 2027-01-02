import CoreMedia
import SwiftUI

/// The run's footage, each frame shown where it plays: frames are taken at
/// even steps of the footage and placed by the draft, so a stretch played
/// slowly spreads them apart, with the lane showing between, and one played
/// fast crowds them into slivers. At 100% they just touch. Dragging a clip
/// moves it, either edge snapping, unless a locked marker holds it: then it
/// follows the pointer a few points and springs back, saying why. Dragging
/// its edge trims it, as far as its scene's footage goes, which a bracket
/// marks once reached. The layer's other clips are beside them, faded: they
/// are what a clip that won't go further has come up against.
struct RetimedFilmstrip: View {
    let session: MotionDesignSession
    let width: CGFloat
    let height: CGFloat

    /// How far a clip held by a locked marker follows the pointer before it springs
    /// back.
    static let tugReach: CGFloat = 6
    /// A held clip pulled with the pointer, and how far.
    @State private var tug: (id: UUID, offset: CGFloat)?
    /// Whether the held clip being pulled has sprung back already, so the
    /// rest of that drag leaves it be.
    @State private var tugSprang = false
    /// The press a move or trim follows (`follows`).
    @State private var press = DragPress()

    /// The tiles' height, inside the lane's padding.
    private var tileHeight: CGFloat { height - 10 }
    private var tileWidth: CGFloat { (tileHeight * 16 / 9).rounded() }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(session.neighbours) { neighbour($0) }
            ForEach(session.run.pieces) { piece in
                pieceStrip(piece)
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .clipped()
        .background(Design.Surface.sunken.color)
        // A sheet over the panel takes a move's or trim's release.
        .onDraftCardSheet { if session.isDragging { session.cancelDrag() } }
    }

    /// One of the layer's other clips, which only shows.
    @ViewBuilder
    private func neighbour(_ clip: TimelineClip) -> some View {
        let x0 = session.x(of: clip.startOffset.seconds), x1 = session.x(of: clip.endOffset.seconds)
        if x1 > 0, x0 < width {
            let info = session.project.resolvedInfo(for: clip.source)
            let name = session.project.clipName(clip.id, in: session.timeline.id)
            let tone = clip.color.map(Design.color) ?? Design.ClipTone.of(info, streams: clip.streams).color
            // The part of it in the lane: a long clip is mostly outside.
            let from = max(x0, -tileWidth), to = min(x1, width + tileWidth)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: Design.Radius.chip)
                    .fill(tone.opacity(0.22))
                if case .media(let media) = info, let url = media.url {
                    ForEach(neighbourTiles(of: clip, x0: x0, x1: x1), id: \.index) { tile in
                        if let time = clip.fileTime(in: media, forSourceTime: tile.source) {
                            FilmstripTile(url: url, time: time, height: tileHeight)
                                .frame(width: tile.width, height: tileHeight, alignment: .leading)
                                .clipped()
                                .offset(x: tile.x - from, y: 5)
                        }
                    }
                }
                Text(name)
                    .font(Design.Typeface.tag)
                    .foregroundStyle(Design.textPrimary)
                    .lineLimit(1)
                    .padding(Design.Space.tight)
                    .offset(x: max(0, max(0, x0) - from))
                RoundedRectangle(cornerRadius: Design.Radius.chip)
                    .strokeBorder(tone, lineWidth: 1)
            }
            .frame(width: max(1, to - from), height: height)
            .clipped()
            .saturation(0.4)
            .overlay(alignment: .bottomLeading) { renderBar(clip.id, x0: from, x1: to) }
            .opacity(0.4)
            .help("\(name), another clip on this layer")
            .offset(x: from)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(name), another clip on this layer")
            .accessibilityValue("From \(session.timecode(clip.startOffset)) to \(session.timecode(clip.endOffset))")
        }
    }

    /// Its frames in the lane, a tile's width apart from its start, whichever
    /// way and however often it plays its footage.
    private func neighbourTiles(of clip: TimelineClip, x0: CGFloat, x1: CGFloat) -> [Tile] {
        let first = max(0, Int((-x0 / tileWidth).rounded(.down))), last = Int(((min(x1, width) - x0) / tileWidth).rounded(.up))
        guard first < last else { return [] }
        return (first..<last).map { index in
            let x = x0 + CGFloat(index) * tileWidth
            let time = CMTime(seconds: session.seconds(atX: x), preferredTimescale: ClipTimeMap.timescale)
            let source = clip.shownSourceTime(atTimelineTime: time, frame: session.timeline.frameDuration).seconds
            return Tile(
                index: index, source: CMTime(seconds: (source * 10).rounded(.down) / 10, preferredTimescale: 600), x: x, width: min(tileWidth, max(1, x1 - x))
            )
        }
    }

    @ViewBuilder
    private func pieceStrip(_ piece: MotionRun.Piece) -> some View {
        let drafted = session.drafted(piece)
        let x0 = session.x(of: drafted.startOffset.seconds), x1 = session.x(of: drafted.endOffset.seconds)
        let info = session.project.resolvedInfo(for: piece.clip.source)
        let tone = piece.clip.color.map(Design.color) ?? Design.ClipTone.of(info, streams: piece.clip.streams).color
        let isSelected = session.selectedPieceID == piece.id && session.selectedPointID == nil
        if x1 > 0, x0 < width {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: Design.Radius.chip)
                    .fill(tone.opacity(0.22))
                if case .media(let media) = info, let url = media.url {
                    let played = session.played(piece)
                    ForEach(piece.turn == nil ? tiles(of: drafted, x0: x0) : neighbourTiles(of: played, x0: x0, x1: x1), id: \.index) { tile in
                        if let time = played.fileTime(in: media, forSourceTime: tile.source) {
                            FilmstripTile(url: url, time: time, height: tileHeight)
                                .frame(width: tile.width, height: tileHeight, alignment: .leading)
                                .clipped()
                                .offset(x: tile.x - x0, y: 5)
                        }
                    }
                }
                Text(info?.name ?? "Clip")
                    .font(Design.Typeface.tag)
                    // On its own fill, the tone at 85% (below).
                    .foregroundStyle(Design.ink(on: piece.clip.color, selected: false, over: .track, fillOpacity: 0.85))
                    .lineLimit(1)
                    .padding(.horizontal, Design.Space.tight)
                    .background(tone.opacity(0.85), in: RoundedRectangle(cornerRadius: Design.Radius.chip))
                    .padding(Design.Space.tight)
                    // Clear of a scene bracket at the start.
                    .padding(.leading, piece.isAtFootageEdge(.start) ? Design.Space.close : 0)
                RoundedRectangle(cornerRadius: Design.Radius.chip)
                    .strokeBorder(isSelected ? Design.accent : tone, lineWidth: isSelected ? 2 : 1)
                    .allowsHitTesting(false)
                footageBracket(piece, edge: .start)
                footageBracket(piece, edge: .end)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(width: max(1, x1 - x0), height: height)
            .clipped()
            .overlay(alignment: .bottomLeading) { renderBar(piece.id, x0: x0, x1: x1) }
            .overlay(alignment: .leading) { edgeHandle(piece, edge: .start) }
            .overlay(alignment: .trailing) { edgeHandle(piece, edge: .end) }
            // The shape before the offset, so the clip is grabbed where it
            // is drawn: after it, the shape stayed at the strip's start.
            .contentShape(Rectangle())
            .gesture(moveGesture(piece))
            .onTapGesture {
                session.selectedPieceID = piece.id
                session.select(point: nil)
            }
            .offset(x: x0 + (tug?.id == piece.id ? tug?.offset ?? 0 : 0))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(info?.name ?? "Clip"), clip")
            .accessibilityValue("From \(session.timecode(drafted.startOffset)) to \(session.timecode(drafted.endOffset))")
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { session.select(point: nil); session.selectedPieceID = piece.id }
            .accessibilityActions {
                Button("Move a frame earlier") { session.selectedPieceID = piece.id; session.nudgeSelectedPiece(byFrames: -1) }
                Button("Move a frame later") { session.selectedPieceID = piece.id; session.nudgeSelectedPiece(byFrames: 1) }
                Button("Start a frame earlier") { session.selectedPieceID = piece.id; session.trimSelectedPiece(.start, byFrames: -1) }
                Button("Start a frame later") { session.selectedPieceID = piece.id; session.trimSelectedPiece(.start, byFrames: 1) }
                Button("End a frame earlier") { session.selectedPieceID = piece.id; session.trimSelectedPiece(.end, byFrames: -1) }
                Button("End a frame later") { session.selectedPieceID = piece.id; session.trimSelectedPiece(.end, byFrames: 1) }
            }
        }
    }

    /// A clip's render bar along what shows of it, which runs from `x0` to
    /// `x1` across.
    private func renderBar(_ clipID: UUID, x0: CGFloat, x1: CGFloat) -> some View {
        let from = max(x0, 0), to = min(x1, width)
        return ClipRenderBar(clipID: clipID)
            .frame(width: max(1, to - from))
            .offset(x: from - x0)
    }

    private struct Tile {
        var index: Int
        var source: CMTime
        var x: CGFloat
        var width: CGFloat
    }

    /// The frames on screen: one every tile's width of footage at 100%,
    /// each as wide as the room before the next, up to a whole tile.
    private func tiles(of clip: TimelineClip, x0: CGFloat) -> [Tile] {
        let step = Double(tileWidth) * session.secondsPerPoint
        guard step > 0 else { return [] }
        // The grid belongs to the file, so a changing trim doesn't change
        // every thumbnail. Include the partial tile at either edge.
        let first = Int((clip.trimStart.seconds / step).rounded(.down))
        let last = Int((clip.trimEnd.seconds / step).rounded(.up))
        var result: [Tile] = []
        var previous: (index: Int, source: CMTime, x: CGFloat)?
        // Footage times on a tenth-second grid, so a frame drawn once is
        // found again as the zoom changes.
        for index in first...last {
            let seconds = Double(index) * step
            let source = CMTime(seconds: (seconds * 10).rounded(.down) / 10, preferredTimescale: 600)
            let x = session.x(of: clip.timelineTime(forSourceTime: CMTime(seconds: seconds, preferredTimescale: 600)).seconds)
            if let previous, previous.x < width, x > 0 {
                result.append(Tile(index: previous.index, source: previous.source, x: previous.x, width: min(tileWidth, max(1, x - previous.x))))
            }
            previous = (index, source, x)
        }
        return result
    }

    /// A bracket at an edge whose trim has reached the end of its scene's
    /// footage: there is no more to reveal that way.
    @ViewBuilder
    private func footageBracket(_ piece: MotionRun.Piece, edge: MotionRun.Edge) -> some View {
        if piece.isAtFootageEdge(edge) {
            Path { path in
                let w: CGFloat = 5
                let outer: CGFloat = edge == .start ? 0 : w
                let inner: CGFloat = edge == .start ? w : 0
                path.move(to: CGPoint(x: inner, y: 3))
                path.addLine(to: CGPoint(x: outer, y: 3))
                path.addLine(to: CGPoint(x: outer, y: height - 3))
                path.addLine(to: CGPoint(x: inner, y: height - 3))
            }
            .stroke(Design.textPrimary, lineWidth: 2)
            .frame(width: 5, height: height)
            .padding(.horizontal, 1)
            .help((edge == .start) == (piece.turn == nil) ? "The start of this clip's scene" : "The end of this clip's scene")
            .allowsHitTesting(false)
        }
    }

    /// The strip at a clip's edge that trims it, revealing or hiding
    /// footage; it snaps like a point.
    private func edgeHandle(_ piece: MotionRun.Piece, edge: MotionRun.Edge) -> some View {
        Color.clear
            .frame(width: 7, height: height)
            .contentShape(Rectangle())
            .hoverCursor(.resizeLeftRight)
            .highPriorityGesture(DragGesture(minimumDistance: 1)
                .onChanged { drag in
                    guard follows(drag) else { return }
                    session.selectedPieceID = piece.id
                    session.select(point: nil)
                    let from = (edge == .start ? piece.span.start : piece.span.end).seconds
                    let target = from + Double(press.translation(drag).width) * session.secondsPerPoint
                    let snapped = session.snapped(target, tolerance: 8 * session.secondsPerPoint, excluding: piece.id)
                    session.dragTrim(piece.id, edge: edge, to: snapped ?? target)
                }
                .onEnded { _ in
                    session.endDrag("Trim Clip")
                    press.end()
                })
            .accessibilityHidden(true)
    }

    private func moveGesture(_ piece: MotionRun.Piece) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { drag in
                guard follows(drag) else { return }
                if session.selectedPieceID != piece.id || session.selectedPointID != nil {
                    session.selectedPieceID = piece.id
                    session.select(point: nil)
                }
                let pull = press.translation(drag).width
                guard session.run.canMove(piece.id) else {
                    // Held by a locked marker: it gives a little, then springs back.
                    guard !tugSprang else { return }
                    if abs(pull) <= Self.tugReach { tug = (piece.id, pull) } else { springBack(piece.id) }
                    return
                }
                let delta = Double(pull) * session.secondsPerPoint
                session.dragPiece(
                    piece.id, by: CMTime(seconds: delta, preferredTimescale: ClipTimeMap.timescale),
                    snapTolerance: 8 * session.secondsPerPoint
                )
            }
            .onEnded { _ in
                if !session.run.canMove(piece.id), !tugSprang { springBack(piece.id) }
                tugSprang = false
                session.endDrag("Move Clip")
                press.end()
            }
    }

    /// Whether a move or trim follows this change of its drag: the drag
    /// begins once, at the first change of its press, and once Escape has
    /// cancelled it (or a sheet over the panel let go of it), the rest of
    /// that press is ignored rather than beginning it again from where the
    /// draft went back to.
    private func follows(_ drag: DragGesture.Value) -> Bool {        if press.begins(drag) {
            // A press whose release went unheard leaves nothing behind.
            session.cancelDrag()
            tugSprang = false
            session.beginDrag()
        }
        return session.isDragging
    }

    /// Lets a held clip go back to its place with a small bounce, and says
    /// why it can't move.
    private func springBack(_ id: UUID) {
        tugSprang = true
        withAnimation(Design.Motion.respecting(Design.Motion.springBack)) { tug = (id, 0) }
        session.explainHeldPiece()
    }
}

/// One frame of the strip, from the shared thumbnail cache.
private struct FilmstripTile: View {
    let url: URL
    let time: CMTime
    let height: CGFloat
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let shown = image ?? FrameThumbnails.nearestCached(url: url, time: time, height: height) {
                Image(nsImage: shown)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Design.Surface.raised.color
            }
        }
        .task(id: time) {
            let read = await FrameThumbnails.image(url: url, time: time, height: height)
            // Not one that arrives after the tile went on to another time.
            if !Task.isCancelled { image = read }
        }
        .accessibilityHidden(true)
    }
}
