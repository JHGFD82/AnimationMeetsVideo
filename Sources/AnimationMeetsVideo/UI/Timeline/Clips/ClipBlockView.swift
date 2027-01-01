import CoreMedia
import SwiftUI

// Clips are coloured by what they are — see `Design.ClipTone`, which keeps
// the three tones at matched lightness so a mixed timeline reads as one
// material in three tints rather than as three competing colours. Image and
// text layers will slot into that same enum once they exist.

/// A single clip block, positioned by absolute offset (not sequential flow)
/// so a clip's on-screen position always matches its `startOffset`.
/// Draggable in its middle to move it in time, and draggable at either edge
/// to non-destructively trim `trimStart`/`trimEnd`. While dragging, the
/// block shows where the drop will land (on a frame, clear of its
/// neighbors) rather than following the pointer freely, and trimming adds
/// a translucent, outlined ghost of the clip's extent before the trim.
struct ClipBlockView: View {
    let model: ClipBlockModel
    /// Read as the block acts, not as it is drawn: see `ClipBlockHandlers`.
    private let live: LiveClipHandlers
    /// Which optional actions there were when this value was made, which
    /// `==` compares; `live` already has the newest handlers by then.
    private let offered: ClipBlockHandlers.Offered

    init(model: ClipBlockModel, handlers: LiveClipHandlers) {
        self.model = model
        live = handlers
        offered = handlers.offered
    }

    var handlers: ClipBlockHandlers { live.current }

    /// The clip as it will be if the current drag ends now. After a drop
    /// it stays up until the edited clip comes back down from the project:
    /// the edit travels up to the app's state and back through the window,
    /// which can take a display frame longer than this view's own state,
    /// and clearing it at once showed the clip's old place for that frame.
    @State var preview: TimelineClip?
    /// While moving: the layer the clip will land on, if not its own, and
    /// how far down that layer is.
    @State private var previewTarget: ClipMovePreview?
    /// Counts drops; nil when no drop is waiting for its edit to come back
    /// down from the project.
    @State private var pendingDrop: Int?
    @State private var dropCount = 0
    @State var isTrimming = false
    /// The edge a trim drag holds at the end of the clip's footage (its
    /// file's or its scene's), drawn red; nil while there is more.
    @State var footageStop: ClipEdge?
    /// The iteration an Arrow drag has broken off a looped clip, drawn
    /// beside `preview`, which is the rest of it.
    @State private var loopPiece: TimelineClip?
    /// Where a loop point dragged to the end of the footage is held, drawn
    /// red as `footageStop` is; nil while there is more.
    @State var loopPointStop: CMTime?
    /// Picked up by a move drag: drawn raised off the track, with an
    /// outline left where it came from.
    @State private var isLifted = false
    /// How far it leans into the move, in degrees (`ClipLean`).
    @State private var lean = 0.0
    /// Whether Option is held during the move, which copies the clip.
    @State private var isCopying = false
    /// While moving over the place a new layer would go, how far up or down
    /// the block is drawn from its row, so it stays under the pointer;
    /// anywhere else it is drawn where it will land and this is zero. On
    /// release it goes to zero, and the block settles into its place.
    @State private var carry: CGSize = .zero
    /// The block's laid-out frame in window coordinates (the row's, without
    /// the offsets it is drawn at), kept for it to leave from, or arrive
    /// at, when a move changes its layer (`ClipFlights`).
    @State private var frameBox = FrameBox()
    /// How far the block is drawn from its place while it arrives from where
    /// the same clip was let go on another layer.
    @State private var arrival: CGSize = .zero
    @State private var isDropTarget = false
    /// Where the blade would cut, in the row's coordinates, while hovering.
    @State private var bladeX: CGFloat?
    /// The drag in progress, and what it last sent up, kept where writing
    /// it doesn't redraw the block.
    @State var drag = ClipDragBook()
    /// The timecodes VoiceOver reads, made again only when they change
    /// (`accessibilityDescription`).
    @State var timecodes = ClipTimecodeCache()
    /// Where the music point is being dragged to, until the edit lands.
    @State var musicPointDraft: CMTime?
    /// The song's singing while a drag corrects it.
    @State var sungDraft: SungRanges?
    /// A transition's length while its inner side is dragged.
    @State var transitionDraft: (edge: TransitionEdge, duration: CMTime)?
    /// Escape during a drag of a transition's side or the music point,
    /// which have no part in the block's own drag (`drag`).
    @State var handleDrag = EscapableDrag()
    /// Counts drops the block has flashed for: an edit that has come back
    /// down from the project, or one that was refused. See `ConfirmFlash`.
    @State private var flashCount = 0
    /// Whether the last flash was for a refused edit, which flashes in the
    /// warning colour.
    @State private var flashRefused = false
    @Environment(RenderScheduler.self) private var renderer: RenderScheduler?
    /// Scrolls the timeline while a move or trim holds the pointer at an edge.
    @Environment(TimelineAutoScroll.self) var autoScroll: TimelineAutoScroll?
    /// The timecode over the pointer while the block, one of its edges or
    /// a mark on it is dragged.
    @Environment(DragTimecodeReadout.self) var readout: DragTimecodeReadout?

    /// How wide the trim handles are. They are centered on the clip's
    /// edges, so half of each is outside the block, where the timeline must
    /// not take a press for the start of a lasso.
    nonisolated static let trimHandleWidth: CGFloat = 8
    /// The band along the top of a clip showing pictures that holds its name.
    private static let labelBand: CGFloat = 18
    /// Narrower than this on screen, a clip is only its fill and outline:
    /// its name, pictures, sound and marks couldn't be read.
    static let detailWidth: CGFloat = 24
    let space = "clipBlock"

    /// The clip as drawn: the drag preview, with any transition being resized.
    private var shownClip: TimelineClip {
        var shown = preview ?? model.clip
        if let transitionDraft, var transition = shown.transition(at: transitionDraft.edge) {
            transition.duration = transitionDraft.duration
            shown.setTransition(transition, at: transitionDraft.edge)
        }
        return shown
    }

    /// The nearer end of the clip gets a transition.
    private func transitionEnd(nearest x: CGFloat, liveX: CGFloat, liveWidth: CGFloat) -> TransitionEdge {
        x - liveX < liveWidth / 2 ? .leading : .trailing
    }

    /// A drag from the panels or the Finder over the block, or off it for
    /// nil; whether the clip can take it. A transition shows where it
    /// would go instead of lighting the clip. What anything else is isn't
    /// known until the drop, so the clip lights for any drag it could
    /// take, but not while it is the block being dragged.
    private func hover(_ location: CGPoint?, liveX: CGFloat, liveWidth: CGFloat, drawnX: CGFloat) -> Bool {
        if let kind = TransitionDragSession.shared.dragged {
            if isDropTarget { isDropTarget = false }
            guard let location else { return handlers.onHoverTransition(kind, nil) }
            // One the clip doesn't take is asked about too, to show why.
            guard !model.isLocked else { return false }
            return handlers.onHoverTransition(kind, transitionEnd(nearest: drawnX + location.x, liveX: liveX, liveWidth: liveWidth))
        }
        let lit = location != nil && !isLifted && !isTrimming && !model.isLocked
            && (model.transitionsTaken != .none || model.acceptsEffects || model.acceptsSoundEffects)
        if isDropTarget != lit { isDropTarget = lit }
        return !model.isLocked
    }

    /// Takes what was dropped on the block at `x` in the row.
    private func drop(_ payloads: [ClipDropPayload], atX x: CGFloat, liveX: CGFloat, liveWidth: CGFloat) {
        guard !model.isLocked, let payload = payloads.first else { return }
        let time = CMTime(seconds: max(0, Double(x / model.pixelsPerSecond)), preferredTimescale: 600)
        let files = payloads.compactMap(\.file)
        if !files.isEmpty {
            handlers.onDropFiles(files, time)
            return
        }
        if let shape = payload.shape {
            handlers.onDropShape(shape, time)
            return
        }
        if let generator = payload.generator, model.clip.source != .graphic {
            handlers.onDropGenerator(generator.kind, time)
            return
        }
        if let transition = payload.transition, model.transitionsTaken.takes(transition.kind) {
            handlers.onSetTransition(transition.kind, transitionEnd(nearest: x, liveX: liveX, liveWidth: liveWidth))
        } else if let effect = payload.effect, effect.kind.isAudio ? model.acceptsSoundEffects : model.acceptsEffects {
            handlers.onAddEffect(effect.kind)
        } else if let generator = payload.generator {
            // Joins a text or shape clip, below what it draws, so text can
            // follow the path of a shape above it.
            handlers.onAddEffect(generator.kind)
        } else if let preset = payload.preset, model.acceptsEffects || model.acceptsSoundEffects {
            handlers.onApplyPreset(preset.presetID)
        } else {
            return
        }
        handlers.onSelect()
    }

    var body: some View {
        let shown = shownClip
        let baseX = model.clip.startOffset.seconds * model.pixelsPerSecond
        let baseWidth = max(2, model.clip.placedDuration.seconds * model.pixelsPerSecond)
        let liveX = shown.startOffset.seconds * model.pixelsPerSecond
        let liveWidth = max(2, shown.placedDuration.seconds * model.pixelsPerSecond)
        let unionMinX = min(baseX, liveX)
        let unionMaxX = max(baseX + baseWidth, liveX + liveWidth)
        // Only the on-screen part of the block is drawn (with a little
        // spare so its clipped ends stay off-screen): zoomed far in, a clip
        // can be millions of points wide, and its name stays in view.
        let drawnMinX = max(liveX, model.visibleX.lowerBound - 4)
        let drawnMaxX = min(liveX + liveWidth, model.visibleX.upperBound + 4)
        let drawnX = drawnMaxX > drawnMinX ? drawnMinX : liveX
        let drawnWidth = drawnMaxX > drawnMinX ? drawnMaxX - drawnMinX : liveWidth
        // Only the ends that are really the clip's ends are rounded: a
        // clip zoomed wider than the window is drawn as a slice, and a
        // rounded slice would put a corner in the middle of the clip.
        let shape = blockShape(drawnX: drawnX, drawnWidth: drawnWidth, liveX: liveX, liveWidth: liveWidth)
        // A video or nested clip on a layer tall enough shows its footage
        // under a band of its colour that holds its name, so the name keeps
        // its contrast.
        let pictures: ClipThumbnails.Footage? = {
            guard model.height - Self.labelBand >= ClipThumbnails.minimumHeight else { return nil }
            switch model.info {
            case .media(let media)? where media.kind.hasPictures: return .file(media)
            case .timeline(let timeline)?: return .timeline(
                timeline.id, frame: timeline.frameDuration, isStill: model.isStillPattern, size: timeline.shownSize
            )
            default: return nil
            }
        }()
        let showsDetail = drawnWidth >= Self.detailWidth
        // Turned off: still where it is, drawn faded and grey, since it
        // plays as a gap. The outline is outside the clip shape, which
        // bounds the wash that greys what is on the block.
        let tone = model.clip.enabled ? model.typeColor : model.typeColor.greyed()

        ZStack(alignment: .topLeading) {
            if isTrimming {
                // Where the clip was before this trim: an outline, so the
                // distance you have taken off is readable as you drag.
                RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous)
                    .fill(model.typeColor.opacity(0.16))
                    .overlay {
                        RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous)
                            .strokeBorder(model.typeColor.opacity(0.9), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                    }
                    .frame(width: max(2, unionMaxX - unionMinX), height: model.height)
                    .offset(x: unionMinX)
                    .allowsHitTesting(false)
            }
            if isLifted, isCopying {
                // Option-dragged: the clip stays where it was, and a copy
                // goes where the drag ends. Held at its own row while the
                // block is drawn over another.
                RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous)
                    .fill(model.typeColor.opacity(0.35))
                    .overlay {
                        RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous)
                            .strokeBorder(model.typeColor.opacity(0.9), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                    }
                    .frame(width: baseWidth, height: model.height)
                    .offset(x: baseX, y: -(previewTarget?.offsetY ?? 0))
                    .allowsHitTesting(false)
            }
            if isLifted, previewTarget?.newLayer == nil || previewTarget?.newLayerHasRow == true {
                // Where the clip will start: the drop line, a little taller
                // than the row so it reads past the clips around it.
                InsertionLine(axis: .vertical)
                    .frame(height: model.height + 6)
                    .offset(x: liveX - 3.5, y: -3)
                    .zIndex(1)
            }
            if let footageStop {
                // The trimmed edge at the end of its footage: a red bar
                // on it, a little taller than the clip, as the snap line
                // stands out past the row.
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(Design.footageLimit)
                    .frame(width: 3, height: model.height + 4)
                    .offset(x: stopX(footageStop, of: loopPiece ?? shown) - 1.5, y: -2)
                    .zIndex(2)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }

            ZStack(alignment: .topLeading) {
                if showsDetail {
                    label(of: shown, drawnX: drawnX, liveX: liveX, drawnWidth: drawnWidth)
                        .padding(.leading, drawnX > liveX ? Design.Space.step : Design.Space.close)
                        .padding(.top, pictures == nil ? 0 : 2)
                }
            }
            .frame(width: drawnWidth, height: model.height, alignment: pictures == nil ? .leading : .topLeading)
            .background {
                Design.clipFill(model.typeColor, selected: model.isSelected, enabled: model.clip.enabled)
                    .overlay(alignment: .bottomLeading) {
                        if showsDetail, let pictures {
                            ClipThumbnails(
                                clip: shown, footage: pictures, fold: fold(of: shown), pixelsPerSecond: model.pixelsPerSecond,
                                liveX: liveX, drawnX: drawnX, width: drawnWidth, height: model.height - Self.labelBand,
                                loads: !isLifted && !isTrimming
                            )
                        }
                    }
                    .overlay(alignment: .leading) {
                        if showsDetail { waveform(of: shown, drawnX: drawnX, liveX: liveX, width: drawnWidth) }
                    }
                    .overlay(alignment: .leading) {
                        if showsDetail { volumeLine(of: shown, drawnX: drawnX, liveX: liveX, width: drawnWidth) }
                    }
                    .overlay(alignment: .bottomLeading) {
                        if showsDetail { sungMarks(of: shown, drawnX: drawnX, liveX: liveX, width: drawnWidth) }
                    }
            }
            .overlay(alignment: .topLeading) {
                if showsDetail { transitionMarks(of: shown, liveX: liveX, drawnX: drawnX, drawnWidth: drawnWidth) }
            }
            .overlay(alignment: .bottomLeading) {
                if let renderer {
                    ClipRenderProgressView(cell: renderer.progressCell(forClip: model.clip.id))
                }
            }
            // Turned off: what is drawn on the block, pictures, badges and
            // marks, loses its colour, as it plays as a gap (the fill and
            // outline are drawn grey already); white text keeps its
            // lightness, so it stays readable. A saturation blend, there
            // only while the clip is off, rather than a filter on every
            // block; the clip shape bounds it, so no compositing group.
            .overlay {
                if !model.clip.enabled {
                    Rectangle().fill(.gray).blendMode(.saturation)
                        .frame(width: drawnWidth, height: model.height)
                        .allowsHitTesting(false)
                }
            }
            // Open in the motion designer: marked as locked, and nothing
            // here moves, trims, splits or takes a drop on it meanwhile.
            .overlay(alignment: .topTrailing) {
                if model.isLocked {
                    LockedClipMark(compact: drawnWidth < 130, height: model.height)
                        .frame(width: drawnWidth, height: model.height)
                }
            }
            .clipShape(shape)
            // The outline, and the bevel inside it: lit along the top,
            // shaded along the bottom, so a clip reads as a block sitting
            // in the track rather than as a coloured rectangle painted on
            // it.
            .overlay {
                ZStack {
                    shape.strokeBorder(
                        isDropTarget ? Design.accent : model.isSelected ? Design.textOnColor.opacity(0.95) : tone.opacity(0.85),
                        lineWidth: isDropTarget ? 2 : model.isSelected ? 1.5 : 1
                    )
                    // The gradient cut to the rim, not the rim stroked with
                    // the gradient: that is shaded on the CPU over the whole
                    // block, again at each new width, which was a third of
                    // the time a zoom took with 300 clips (F185 in
                    // docs/code-review-notes.md).
                    Design.bevelEdgeStrong.mask { shape.strokeBorder(.white, lineWidth: 1) }
                }
            }
            // Only a selected or picked-up clip casts a shadow, drawn from
            // its outline alone (see `BlockShadow`), behind it: a shadow
            // modifier on the block would draw all of it, pictures and
            // sound included, offscreen to cast one, on every clip,
            // whether it showed or not. Picked up, it is raised and casts
            // a longer one on the track, at its own size, so where it sits
            // is exactly where it will land.
            .background {
                if model.isSelected || isLifted {
                    BlockShadow(shape: shape, lifted: isLifted)
                }
            }
            // The blade's line follows the pointer. Watched only with the
            // blade out: tracking the pointer over every clip would run on
            // each move across the timeline for nothing.
            .overlay {
                if model.tool == .blade, !model.isLocked {
                    Color.clear
                        .contentShape(Rectangle())
                        .onContinuousHover(coordinateSpace: .named(space)) { phase in
                            guard case .active(let location) = phase else {
                                setBladeX(nil)
                                return
                            }
                            let time = bladeTime(atX: location.x)
                            setBladeX(time > model.clip.startOffset && time < model.clip.endOffset ? time.seconds * model.pixelsPerSecond : nil)
                        }
                }
            }
            .opacity(model.clip.enabled ? 1 : 0.45)
            .modifier(ClipLean(isLifted: isLifted, degrees: lean))
            // A refusal flashes even with Reduce Motion on, when the clip
            // goes back without moving: a rim fading is a colour, not a
            // movement, and with the alert sound it is all that says so.
            .confirmFlash(token: flashCount, color: flashRefused ? Design.statusWarning : Design.textOnColor, evenWithReducedMotion: flashRefused)
            .editorAnimation(Design.Motion.select, value: model.isSelected)
            .editorAnimation(Design.Motion.select, value: ClipLean(isLifted: isLifted, degrees: lean))
            .onDrop(of: [.url], delegate: ClipDropDelegate(
                onHover: { hover($0, liveX: liveX, liveWidth: liveWidth, drawnX: drawnX) },
                onDropTransition: { kind, location in
                    guard !model.isLocked, model.transitionsTaken.takes(kind) else { return false }
                    let edge = transitionEnd(nearest: drawnX + location.x, liveX: liveX, liveWidth: liveWidth)
                    guard handlers.onHoverTransition(kind, edge) else {
                        _ = handlers.onHoverTransition(kind, nil)
                        return false
                    }
                    _ = handlers.onHoverTransition(kind, nil)
                    handlers.onSetTransition(kind, edge)
                    handlers.onSelect()
                    return true
                },
                onDrop: { drop($0, atX: drawnX + $1.x, liveX: liveX, liveWidth: liveWidth) }
            ))
            .contextMenu { ClipMenuHost(block: self, key: menuKey).equatable() }
            // However short the clip, a press within a few points of it
            // lands on it, to select or move it.
            .contentShape(MinimumWidthRectangle(minWidth: Self.minimumHitWidth))
            .timelinePointer(pointer, .clip)
            .offset(x: drawnX)
            .offset(carry)
            .offset(arrival)
            // The arrow, retime and loop tools move the clip; the trim tool
            // slips its footage under it, like film under a window: right brings earlier
            // frames in, or with Option slides the clip. One gesture for all, which only begins past
            // three points, so a click is left to the taps below and
            // doesn't end a drag that never began. Measured in window
            // coordinates: the block moves (and resizes) as the preview
            // changes, so in its own coordinates every one-frame step
            // would shrink the translation by a frame and bounce the
            // preview back to where it was.
            .gesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .global)
                    .onChanged { value in dragChanged(value) }
                    .onEnded { _ in dragEnded(liveX: liveX) },
                including: model.isLocked ? .none : ClipDragBook.gestureMask(for: model.tool)
            )
            // A double-click opens the designer of what is under it, or
            // goes into a nested timeline (`ClipDoubleClick`).
            .simultaneousGesture(
                SpatialTapGesture(count: 2, coordinateSpace: .named(space)).onEnded { value in
                    doubleClicked(over: transitionEdge(atX: value.location.x, liveX: liveX))
                },
                including: Self.doubleClickMask(for: model.tool)
            )
            // A click selects the clip, or the transition under it.
            .simultaneousGesture(SpatialTapGesture(coordinateSpace: .named(space)).onEnded { value in
                if model.tool == .blade, model.isLocked {
                    // No blade line was shown; the click says why.
                    ClipLockRefusal.signal()
                } else if model.tool == .blade {
                    let time = bladeTime(atX: value.location.x)
                    if time > model.clip.startOffset && time < model.clip.endOffset { handlers.onBlade(time) }
                } else if SelectClick.current == .only,
                          let edge = transitionEdge(atX: value.location.x, liveX: liveX) {
                    handlers.onSelectTransition(edge)
                } else {
                    clicked()
                }
            })

            // Under the edges' handles, which win at the clip's ends.
            if showsDetail { sungEditor(of: shown, drawnX: drawnX, liveX: liveX, width: drawnWidth) }

            // Under the edges' handles, which win over a flag at an end.
            markerFlags(of: shown)

            // Edge handles are layered on top so grabbing within a few
            // points of either side trims that edge instead of moving the
            // whole clip (SwiftUI resolves overlapping gestures to the
            // topmost hit-testable view at the touch point). The retime
            // tool drags the same edges to change the clip's speed, and the
            // loop tool to repeat it.
            if model.tool.dragsEdges, !model.isLocked, !model.hasNoTime {
                // Under the edges' handles, which win where they are close.
                if model.tool == .loop { loopPointHandles(of: shown, fold: fold(of: shown), liveX: liveX, liveWidth: liveWidth) }
                trimHandle(edge: .leading, liveX: liveX, liveWidth: liveWidth)
                trimHandle(edge: .trailing, liveX: liveX, liveWidth: liveWidth)
                if model.tool == .arrow { transitionSideHandles(of: shown, liveX: liveX) }
            }
            if model.tool == .trim, !model.isLocked, !model.hasNoTime { trimParts(liveX: liveX, liveWidth: liveWidth) }
            musicLinkMarks(of: shown)
            if let loopPiece { brokenOff(loopPiece) }
            if model.tool == .blade, let bladeX {
                Rectangle()
                    .fill(Design.skim)
                    .frame(width: 1.5, height: model.height)
                    .shadow(color: .black.opacity(0.5), radius: 1.5)
                    .offset(x: bladeX - 0.75)
                    .allowsHitTesting(false)
            }
        }
        .frame(height: model.height, alignment: .topLeading)
        .offset(y: previewTarget?.offsetY ?? 0)
        // The block's frame is wanted once, to arrive from where a move
        // from another layer let go of it, and while it is picked up, to
        // leave from; not as the timeline scrolls, which moves every
        // block's frame on every step. `frameBox` is a box, so recording
        // it, and that the block has arrived, redraws nothing: as a state,
        // the latter drew every block twice as it came into view (F189).
        .onGeometryChange(for: CGRect.self, of: { [isLifted, arrived = frameBox.arrived] proxy in
            isLifted || !arrived.isSet ? proxy.frame(in: .global) : .null
        }) { frame in
            guard frame != .null else { return }
            frameBox.frame = frame
            // A clip moved here from another layer arrives from where it
            // was let go, as the block that was dragged is gone by now.
            guard !frameBox.arrived.isSet else { return }
            frameBox.arrived.set()
            if let from = ClipFlights.shared.arrive(model.clip.id) {
                let start = model.clip.startOffset.seconds * model.pixelsPerSecond
                arrival = CGSize(width: from.x - (frame.minX + start), height: from.y - frame.minY)
                DispatchQueue.main.async {
                    withAnimation(Design.Motion.respecting(Design.Motion.glide)) { arrival = .zero }
                }
            }
        }
        .coordinateSpace(.named(space))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityName)
        .accessibilityValue(accessibilityDescription)
        .accessibilityAddTraits(model.isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint("Selects the clip. Its actions move, trim, retime and loop it by a frame.")
        .accessibilityAction { handlers.onSelect() }
        .accessibilityActions { accessibilityEditActions }
        .onChange(of: model.clip.music) { _, _ in musicPointDraft = nil }
        .onChange(of: model.tool) { _, _ in setBladeX(nil) }
        .onAppear { registerForHandedDrags() }
        .onChange(of: model) { _, _ in registerForHandedDrags() }
        // A block taken away mid-drag (its clip deleted or undone) never
        // hears its gesture end: the drag is dropped as Escape drops it,
        // taking down every preview it sent up, which would otherwise
        // stay on screen. One it handed on is dropped by the clip it went to.
        .onDisappear {
            handlers.edgeRelay?.unregister(model.clip.id)
            if let handed = drag.edgeHandedTo {
                drag.edgeHandedTo = nil
                drag.edgeDirection = nil
                handlers.edgeRelay?.send(.abandoned, edge: handed.edge, from: model.clip.id, to: handed.clipID)
            }
            guard drag.kind != nil else { return }
            if !drag.isCancelledDrag { cancelDrag() }
            drag.finish()
        }
        .onChange(of: model.clip) { _, _ in
            if pendingDrop != nil {
                endDrop()
                // The edit you let go of has arrived: acknowledge it.
                flash(refused: false)
            }
        }
    }

    /// Where a trimmed edge of `clip` is in the row.
    private func stopX(_ edge: Edge, of clip: TimelineClip) -> CGFloat {
        CGFloat((edge == .leading ? clip.startOffset : clip.endOffset).seconds) * model.pixelsPerSecond
    }

    /// The iteration being broken off a looped clip, drawn as the block it
    /// will be. Type-erased, as a block can't have its own type inside it.
    private func brokenOff(_ piece: TimelineClip) -> AnyView {
        var beside = model
        beside.clip = piece
        beside.fold = SourceFold.changing(model.fold, to: nil)
        beside.isSelected = false
        beside.selectedTransition = nil
        if piece.transitionIn == nil { beside.joinedLead = nil }
        return AnyView(
            ClipBlockView(model: beside, handlers: live)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        )
    }

    /// How the source of the clip as it is drawn goes on past its end: the
    /// project's answer, but for a drag that loops it, or loops it no more.
    private func fold(of shown: TimelineClip) -> SourceFold? {
        shown.loop == model.clip.loop ? model.fold : SourceFold.changing(model.fold, to: shown.loop)
    }

    /// The clip's name and badges, and a retimed clip's speeds along it.
    private func label(of shown: TimelineClip, drawnX: CGFloat, liveX: CGFloat, drawnWidth: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ClipLabelRow(
                name: model.info?.name ?? "Unknown",
                nestedSymbol: { if case .timeline = model.clip.source { model.info?.systemImage ?? "rectangle.stack" } else { nil } }(),
                isAudioStream: model.clip.streams == .audio,
                hasLinkedAudio: model.hasLinkedAudio,
                soundMuted: model.playsSound && model.clip.soundMuted,
                effectCount: model.effectCount,
                hasPasteChanges: model.hasPasteChanges,
                passesThrough: model.passesThrough,
                timeHelp: shown.time.isDefault ? nil
                    : shown.isRetimed ? "Retimed: plays at \(NumericExpression.format(shown.speed(atSource: shown.trimStart), maxFractionDigits: 1))%" : "Time settings",
                hasShutter: !shown.shutter.isOff,
                iterations: shown.iterationsText,
                ink: Design.ink(on: model.clip.color, selected: model.isSelected, enabled: model.clip.enabled, over: .track)
            )
            .equatable()
            // Where a retimed clip's speed is set, along the bar.
            RetimeStrip(
                marks: RetimeMark.marks(of: shown), pixelsPerSecond: model.pixelsPerSecond,
                inset: drawnX - liveX, width: drawnWidth
            )
            // The strip counts from the bar's edge, not the label's.
            .padding(.leading, -(drawnX > liveX ? Design.Space.step : Design.Space.close))
        }
    }

    /// The sound of the drawn part of the clip, faded, once the layer is
    /// tall enough to read it.
    @ViewBuilder
    private func waveform(of shown: TimelineClip, drawnX: CGFloat, liveX: CGFloat, width: CGFloat) -> some View {
        if model.showsWaveform, model.splitsChannels || ClipWaveform.strength(atHeight: model.height) > 0,
           case .media(let media) = model.info, let url = media.url {
            ClipWaveform(
                url: url,
                fileTimes: Self.waveformFileTimes(of: shown, media: media, pixelsPerSecond: model.pixelsPerSecond, inset: drawnX - liveX, width: width),
                width: width,
                height: model.height,
                splitsChannels: model.splitsChannels,
                // Not read under a drag; it is read once let go.
                loads: !isLifted && !isTrimming
            )
        }
    }

    /// Whether the clip's singing can be corrected on it: the clip alone is
    /// selected, with the arrow.
    private var editsSinging: Bool {
        model.marksSinging && model.isSelected && !model.isInGroup && model.tool == .arrow && !model.isLocked
    }

    /// Where the drawn part of the clip is sung, along its foot.
    @ViewBuilder
    private func sungMarks(of shown: TimelineClip, drawnX: CGFloat, liveX: CGFloat, width: CGFloat) -> some View {
        if model.marksSinging, case .media(let media) = model.info {
            ClipSungMarks(
                media: media,
                fileTimes: Self.waveformFileTimes(of: shown, media: media, pixelsPerSecond: model.pixelsPerSecond, inset: drawnX - liveX, width: width),
                width: width, height: ClipSungMarks.height(onClip: model.height, editable: editsSinging),
                draft: sungDraft, loads: !isLifted && !isTrimming
            )
        }
    }

    /// Takes the drags that correct them.
    @ViewBuilder
    private func sungEditor(of shown: TimelineClip, drawnX: CGFloat, liveX: CGFloat, width: CGFloat) -> some View {
        if editsSinging, !isLifted, !isTrimming, case .media(let media) = model.info {
            let height = ClipSungMarks.height(onClip: model.height, editable: true), scale = Double(model.pixelsPerSecond)
            ClipSungEditor(
                media: media,
                fileTimes: Self.waveformFileTimes(of: shown, media: media, pixelsPerSecond: model.pixelsPerSecond, inset: drawnX - liveX, width: width),
                width: width, height: height, draft: $sungDraft,
                timelineTime: { CMTime(seconds: max(0, Double(drawnX + $0) / scale), preferredTimescale: EditingProject.audioPlacementTimescale) },
                onEdit: { handlers.onCorrectSinging($0) }, onClick: { clicked() }
            ) {
                ClipMenuHost(block: self, key: menuKey).equatable()
            }
            .offset(x: drawnX, y: model.height - height)
        }
    }

    /// How far apart a clip whose speed changes is anchored to its file.
    nonisolated static let waveformAnchorStep: CGFloat = 16

    /// Which file time each point across the drawn part of `clip` plays,
    /// `inset` points after its start and `width` wide. At one speed it is
    /// a straight line; a clip whose speed changes along it (more than one
    /// retime mark) is anchored where each speed is set and every
    /// `waveformAnchorStep` points between, so its sound is drawn as far
    /// as it plays, not at its first speed throughout. A looped clip's goes
    /// back to the start of its iteration at each loop point.
    nonisolated static func waveformFileTimes(
        of clip: TimelineClip, media: MediaClip, pixelsPerSecond: CGFloat, inset: CGFloat, width: CGFloat
    ) -> WaveformFileTimes {
        func fileSeconds(atX x: CGFloat) -> Double {
            let along = CMTime(seconds: Double((inset + x) / pixelsPerSecond), preferredTimescale: 48_000)
            return media.fileTime(forSourceTime: clip.sourceTime(atTimelineTime: CMTimeAdd(clip.startOffset, along))).seconds
        }
        if let loop = clip.loop, loop.length > .zero, width > 0 {
            return loopedFileTimes(of: clip, loop: loop, media: media, pixelsPerSecond: pixelsPerSecond, inset: inset, width: width)
        }
        let marks = RetimeMark.marks(of: clip)
        guard marks.count > 1 else {
            // A retimed clip plays more or less of the file for each second
            // of the timeline.
            let speed = clip.speed(atSource: clip.trimStart) / 100
            return .linear(start: fileSeconds(atX: 0), secondsPerPoint: speed / Double(pixelsPerSecond))
        }
        var xs = Array(stride(from: CGFloat(0), to: width, by: waveformAnchorStep)) + [width]
        xs += marks.map { CGFloat($0.seconds) * pixelsPerSecond - inset }.filter { $0 > 0 && $0 < width }
        return WaveformFileTimes(anchors: xs.map { .init(x: $0, seconds: fileSeconds(atX: $0)) })
    }

    /// `waveformFileTimes` for a clip that repeats `loop`: a straight line
    /// for each iteration in view, or anchored along it where its speed
    /// changes. Where iterations are narrower than one
    /// of the waveform's bars, each bar reads a whole one.
    private nonisolated static func loopedFileTimes(
        of clip: TimelineClip, loop: ClipLoop, media: MediaClip, pixelsPerSecond: CGFloat, inset: CGFloat, width: CGFloat
    ) -> WaveformFileTimes {
        let bar = ClipWaveform.barStep
        let whole = [loop.range.start, loop.range.end].map { media.fileTime(forSourceTime: $0).seconds }
        let (first, last) = clip.isReversed ? (whole[1], whole[0]) : (whole[0], whole[1])
        guard CGFloat(clip.placedIteration.seconds) * pixelsPerSecond >= bar else {
            return WaveformFileTimes(anchors: stride(from: CGFloat(0), to: width, by: bar).flatMap { x -> [WaveformFileTimes.Anchor] in
                [.init(x: x, seconds: first), .init(x: x + bar, seconds: last)]
            })
        }
        let fold = loop.fold
        func source(atX x: CGFloat) -> CMTime {
            let along = CMTime(seconds: Double((inset + x) / pixelsPerSecond), preferredTimescale: 48_000)
            return clip.sourceTime(atTimelineTime: CMTimeAdd(clip.startOffset, along))
        }
        let rounds = [fold.round(at: source(atX: 0)), fold.round(at: source(atX: width))].sorted()
        let points = (rounds[0]...rounds[1] + 1).map { round in
            CGFloat(CMTimeSubtract(clip.timelineTime(forSourceTime: fold.start(ofRound: round)), clip.startOffset).seconds) * pixelsPerSecond - inset
        }
        let ends = [0] + points.filter { $0 > 0.01 && $0 < width - 0.01 }.sorted() + [width]
        // Where its speed changes, as for a clip that isn't looped.
        let marks = clip.time.speed.isAnimated ? RetimeMark.marks(of: clip).map { CGFloat($0.seconds) * pixelsPerSecond - inset } : []
        return WaveformFileTimes(anchors: zip(ends, ends.dropFirst()).flatMap { a, b -> [WaveformFileTimes.Anchor] in
            // The iteration the stretch is in, by its middle: its ends are
            // two iterations' at once.
            let into = CMTimeSubtract(fold.start(ofRound: fold.round(at: source(atX: (a + b) / 2))), loop.start)
            let between: [CGFloat] = marks.isEmpty ? [] : (Array(stride(from: a + waveformAnchorStep, to: b, by: waveformAnchorStep))
                + marks.filter { $0 > a + 0.01 && $0 < b - 0.01 }).sorted()
            return ([a] + between + [b]).map { x in
                .init(x: x, seconds: media.fileTime(forSourceTime: CMTimeSubtract(source(atX: x), into)).seconds)
            }
        })
    }

    /// The clip's volume as a line across the drawn part of the block.
    @ViewBuilder
    private func volumeLine(of shown: TimelineClip, drawnX: CGFloat, liveX: CGFloat, width: CGFloat) -> some View {
        if model.showsVolumeLine, width > 0 {
            VolumeLineView(
                volume: shown.volume,
                firstSeconds: shown.trimStart.seconds + Double((drawnX - liveX) / model.pixelsPerSecond),
                pixelsPerSecond: model.pixelsPerSecond,
                width: width,
                height: model.height
            )
            .equatable()
        }
    }

    /// The block's outline, rounded only at ends that are really the
    /// clip's ends. See the call site.
    private func blockShape(drawnX: CGFloat, drawnWidth: CGFloat, liveX: CGFloat, liveWidth: CGFloat) -> UnevenRoundedRectangle {
        let radius = Design.Radius.chip
        let startsAtEdge = drawnX <= liveX + 0.5
        let endsAtEdge = drawnX + drawnWidth >= liveX + liveWidth - 0.5
        return UnevenRoundedRectangle(
            topLeadingRadius: startsAtEdge ? radius : 0,
            bottomLeadingRadius: startsAtEdge ? radius : 0,
            bottomTrailingRadius: endsAtEdge ? radius : 0,
            topTrailingRadius: endsAtEdge ? radius : 0,
            style: .continuous
        )
    }

    /// The narrowest a clip is to a press: a shorter one takes presses a
    /// little either side of it.
    nonisolated static let minimumHitWidth: CGFloat = 6

    /// How wide each trim handle is on a clip `width` points wide: the
    /// full width while that leaves room between them to grab the clip
    /// and move it, and a quarter of the clip on a narrower one (two
    /// points at least), so its middle still moves it.
    static func trimHandleWidth(forClipWidth width: CGFloat) -> CGFloat {
        width >= 3 * trimHandleWidth ? trimHandleWidth : max(2, width / 4)
    }

    /// Whether the block watches for double-clicks: only with the tools
    /// they open something with. Off is `.subviews`, never `.none`, which
    /// would switch off the gestures inside the block too.
    static func doubleClickMask(for tool: TimelineTool) -> GestureMask {
        ClipDoubleClick.watches(tool) ? .all : .subviews
    }

    /// The pointer over the block, by the tool (`TimelinePointer.clip`),
    /// but for an Option-drag, which shows the copy pointer. The trim
    /// handles show their own.
    private var pointer: TimelinePointer? {
        // Nothing to grab on a clip open in the motion designer.
        if model.isLocked || isCopying { return nil }
        // Whichever the drag is, whatever the Option key does since.
        if drag.kind == .slip { return .trim(.slip) }
        if case .trimEdit(let edit) = drag.kind { return .trim(.init(edit)) }
        return .clip(model.tool, isCarried: isLifted)
    }

    private func setBladeX(_ x: CGFloat?) {
        if bladeX != x { bladeX = x }
    }

    /// A click on the clip: selects it; with Command adds it to the clips
    /// picked together or takes it out, with Shift picks the clips from the
    /// one last clicked to it.
    func clicked() {
        switch SelectClick.current {
        case .toggle: handlers.onToggleInGroup()
        case .extend: handlers.onSelectRange()
        case .only: handlers.onSelect()
        }
    }

    /// The second click of a double-click, over the transition at `edge` or
    /// the clip itself. With Command or Shift it goes on picking clips.
    func doubleClicked(over edge: TransitionEdge?) {
        guard SelectClick.current == .only, !model.isInPattern else { return }
        let handlers = handlers
        let opens = ClipDoubleClick.opening(
            model.clip, with: model.tool, over: edge, isLocked: model.isLocked, inPattern: model.isInPattern,
            offered: handlers.offered, designers: handlers.effectDesigners
        )
        switch opens {
        case .nested: handlers.onOpenNested?()
        case .beatMatch: handlers.onBeatMatch?()
        case .motion: handlers.onMotionDesign?()
        case .transition(let edge): handlers.onDesignTransition(edge)
        case .effect(let kind): handlers.onDesignEffect(kind)
        case nil:
            if model.isLocked { ClipLockRefusal.signal() }
            else if model.tool == .retime, model.clip.isReversed {
                RefusalNotice.shared.tell("A clip that plays backwards can\u{2019}t open in the Motion Designer.")
            }
        }
    }

    // MARK: Dragging

    /// The block's drag moved: begins a move or slip, by the tool, on its
    /// first move, then follows it. A move of a clip picked with others
    /// moves them all.
    private func dragChanged(_ value: DragGesture.Value) {
        if drag.kind == nil {
            guard let kind = ClipDragBook.Kind(tool: model.tool, isSliding: ClickKeys.current.contains(.option)) else { return }
            guard kind == .move || !model.hasNoTime else { return }
            drag.begin(kind) { cancelDrag() }
        }
        guard !drag.isCancelledDrag else { return }
        switch drag.kind {
        case .move where model.isInGroup: groupMoveChanged(value)
        case .move: moveChanged(value)
        case .slip: slipChanged(value)
        case .trimEdit(let edit): trimEditChanged(edit, translation: value.translation.width, pointer: value.location)
        case .trim, .retime, .loop, .loopPoint, nil: break
        }
    }

    private func dragEnded(liveX: CGFloat) {
        defer { drag.finish() }
        guard !drag.isCancelledDrag else { return }
        switch drag.kind {
        case .move where model.isInGroup: groupMoveEnded()
        case .move: moveEnded(liveX: liveX)
        case .slip: slipEnded()
        case .trimEdit(let edit): trimEditEnded(edit)
        case .trim, .retime, .loop, .loopPoint, nil: break
        }
    }

    /// Escape during a move, trim or slip: the drag is dropped, and the
    /// clip goes back to where it was with nothing edited. The button is
    /// still down; the rest of the drag is ignored.
    func cancelDrag() {
        drag.cancel()
        drag.slipDelta = nil
        drag.trimMoved = nil
        autoScroll?.end()
        CopyDragCursor.end()
        if isCopying { isCopying = false }
        if isLifted {
            isLifted = false
            lieFlat()
            handlers.onDragging(false)
        }
        if isTrimming {
            isTrimming = false
            handlers.onDragging(false)
        }
        readout?.hide()
        sendSnapIndicator(nil)
        sendTrimPreview(nil)
        footageStop = nil
        loopPointStop = nil
        sendSlipDraft(nil, committing: false)
        withAnimation(Design.Motion.respecting(Design.Motion.springBack)) {
            if carry != .zero { carry = .zero }
            endDrop()
            sendGroupMove(nil)
            sendTrimEditDraft(nil, of: drag.kind)
        }
    }

    private func moveChanged(_ value: DragGesture.Value) {
        if !isLifted {
            isLifted = true
            handlers.onDragging(true)
            autoScroll?.begin()
        }
        // Shift keeps the clip on its own layer: the pointer is taken to
        // be on the row the drag began on.
        let onOwnLayer = NSEvent.modifierFlags.contains(.shift)
        let pointer = onOwnLayer ? CGPoint(x: value.location.x, y: value.startLocation.y) : value.location
        let translation = onOwnLayer ? CGSize(width: value.translation.width, height: 0) : value.translation
        let preview = { previewMove(translation: translation, pointer: pointer, onOwnLayer: onOwnLayer, shownAt: value.location) }
        preview()
        leanInto(value.velocity.width)
        let copying = CopyDragCursor.update()
        if isCopying != copying { isCopying = copying }
        autoScroll?.track(pointerX: value.location.x) {
            if !drag.isCancelledDrag { preview() }
        }
        if !onOwnLayer {
            autoScroll?.trackVertically(pointer: value.location) {
                if !drag.isCancelledDrag { preview() }
            }
        }
    }

    /// Leans the clip the way it is dragged, until the pointer rests. An edge
    /// snapped to something lies on it, flat.
    private func leanInto(_ velocity: CGFloat) {
        let isHeld = drag.snap.value != nil || !ClipLean.isOn()
        let width = (preview ?? model.clip).placedDuration.seconds * model.pixelsPerSecond
        let degrees = isHeld ? 0 : ClipLean.degrees(velocity: velocity, width: width)
        if lean != degrees { lean = degrees }
        drag.whenStill(after: degrees == 0 ? nil : 0.08) { if lean != 0 { lean = 0 } }
    }

    private func lieFlat() {
        drag.whenStill(after: nil) {}
        if lean != 0 { lean = 0 }
    }

    private func moveEnded(liveX: CGFloat) {
        autoScroll?.end()
        // Already where it lands, except over the new layer place, from
        // where it settles. Into another layer it is a new block that
        // arrives, from where this one was let go (`ClipFlights`).
        if previewTarget?.layerID != nil || previewTarget?.newLayer != nil {
            ClipFlights.shared.depart(model.clip.id, from: drawnStart(liveX: liveX))
        }
        if carry != .zero {
            // Let go while the layers' edge held it, it springs back with
            // the edge.
            let motion = previewTarget?.newLayer == nil ? Design.Motion.springBack : Design.Motion.glide
            withAnimation(Design.Motion.respecting(motion)) { carry = .zero }
        }
        isLifted = false
        lieFlat()
        handlers.onDragging(false)
        readout?.hide()
        sendSnapIndicator(nil)
        let targetLayer = previewTarget?.layerID
        let copying = isCopying
        if isCopying { isCopying = false }
        CopyDragCursor.end()
        if copying {
            // The clip itself doesn't change, so there is no edit of it to
            // wait for.
            if let place = previewTarget?.newLayer, let start = previewTarget?.start {
                handlers.onCopy(start, nil, place)
            } else if let preview, preview.startOffset != model.clip.startOffset || targetLayer != nil {
                handlers.onCopy(preview.startOffset, targetLayer, nil)
            }
            endDrop()
        } else if let place = previewTarget?.newLayer, let start = previewTarget?.start {
            commitDrop { handlers.onMoveToNewLayer(place, start) }
        } else if let preview, preview.startOffset != model.clip.startOffset || targetLayer != nil {
            commitDrop { handlers.onMove(preview.startOffset, targetLayer) }
        } else {
            endDrop()
        }
    }

    /// A move of a clip picked with others: they all go by as much, as the
    /// dragged one snaps, and by as many layers up or down as it does.
    /// Shift keeps them on their own; Option copies them there instead.
    private func groupMoveChanged(_ value: DragGesture.Value) {
        if !isLifted {
            isLifted = true
            handlers.onDragging(true)
            autoScroll?.begin()
        }
        let onOwnLayers = NSEvent.modifierFlags.contains(.shift)
        let preview = {
            previewGroupMove(translation: value.translation.width, pointer: onOwnLayers ? nil : value.location, shownAt: value.location)
        }
        preview()
        leanInto(value.velocity.width)
        let copying = CopyDragCursor.update()
        if isCopying != copying { isCopying = copying }
        autoScroll?.track(pointerX: value.location.x) {
            if !drag.isCancelledDrag { preview() }
        }
        if !onOwnLayers {
            autoScroll?.trackVertically(pointer: value.location) {
                if !drag.isCancelledDrag { preview() }
            }
        }
    }

    private func previewGroupMove(translation: CGFloat, pointer: CGPoint?, shownAt: CGPoint) {
        let across = translation + (autoScroll?.scrolled ?? 0)
        var proposed = CMTimeAdd(model.clip.startOffset, timeDelta(across))
        let snapped = handlers.snapSpan(proposed, model.clip.placedDuration)
        if let snapped { proposed = snapped.start }
        sendSnapIndicator(snapped?.target)
        let move = handlers.resolveGroupMove(CMTimeSubtract(proposed, model.clip.startOffset), pointer)
        var moved = model.clip
        moved.startOffset = CMTimeAdd(model.clip.startOffset, move.delta)
        showPreview(moved)
        // Drawn on the row it goes to, as a clip moved alone is.
        let elsewhere = move.target.map { ClipMovePreview(start: moved.startOffset, layerID: $0.layerID, offsetY: $0.offsetY) }
        if previewTarget != elsewhere { previewTarget = elsewhere }
        readout?.show(moved.startOffset, from: model.clip.startOffset, pointer: shownAt)
        sendGroupMove(move)
    }

    private func groupMoveEnded() {
        autoScroll?.end()
        isLifted = false
        lieFlat()
        handlers.onDragging(false)
        readout?.hide()
        sendSnapIndicator(nil)
        let shift = drag.groupMove.value?.shift
        let copying = isCopying
        if isCopying { isCopying = false }
        CopyDragCursor.end()
        if let preview, preview.startOffset != model.clip.startOffset || shift != nil {
            let delta = CMTimeSubtract(preview.startOffset, model.clip.startOffset)
            if copying {
                // The clips themselves don't change: no edit of them to
                // wait for.
                handlers.onCopyGroup(delta, shift)
                endDrop()
            } else {
                commitDrop { handlers.onMoveGroup(delta, shift) }
            }
        } else {
            endDrop()
        }
        sendGroupMove(nil)
    }

    /// Says why the clip can't have what the drag in progress does, if it
    /// can't: it stays as it is meanwhile, since nothing resolves.
    func tellRefusal() {
        if let edit = drag.kind?.edit, let reason = handlers.refusal(edit) { RefusalNotice.shared.tell(reason) }
    }

    private func slipChanged(_ value: DragGesture.Value) {
        tellRefusal()
        let delta = timeDelta(-value.translation.width)
        let slipped = handlers.resolveSlip(delta) ?? model.clip
        drag.slipDelta = delta
        showPreview(slipped)
        sendSlipDraft(slipped, committing: false)
        // How far the footage moved, as the clip's in point shows it.
        readout?.showSlip(CMTimeSubtract(slipped.trimStart, model.clip.trimStart), pointer: value.location)
    }

    private func slipEnded() {
        readout?.hide()
        let changed = preview.map { $0 != model.clip } ?? false
        sendSlipDraft(nil, committing: changed)
        if changed, let slipDelta = drag.slipDelta {
            commitDrop {
                let made = handlers.onSlip(slipDelta)
                // Refused, the clips after it go back too.
                if !made { sendSlipDraft(nil, committing: false) }
                return made
            }
        } else {
            endDrop()
        }
        drag.slipDelta = nil
    }

    /// Shows where a move drag `translation` long, with the pointer at
    /// `pointer` in window coordinates, would put the clip, and keeps the
    /// block under the pointer. Counts what the timeline has scrolled
    /// under the drag. `onOwnLayer`, it doesn't go onto another layer, or
    /// a new one. The timecode it lands at shows over `shownAt`, where the
    /// pointer really is.
    private func previewMove(translation: CGSize, pointer: CGPoint, onOwnLayer: Bool, shownAt: CGPoint) {
        let across = translation.width + (autoScroll?.scrolled ?? 0)
        var proposed = CMTimeAdd(model.clip.startOffset, timeDelta(across))
        let snapped = handlers.snapSpan(proposed, model.clip.placedDuration)
        if let snapped { proposed = snapped.start }
        sendSnapIndicator(snapped?.target)
        var target = handlers.resolveMove(proposed, pointer)
        if onOwnLayer, target?.layerID != nil || target?.newLayer != nil { target = nil }
        var moved = model.clip
        moved.startOffset = target?.start ?? model.clip.startOffset
        showPreview(moved)
        readout?.show(moved.startOffset, from: model.clip.startOffset, pointer: shownAt)
        let elsewhere = target?.layerID == nil && target?.newLayer == nil ? nil : target
        if previewTarget != elsewhere { previewTarget = elsewhere }
        sendMovePreview(target)
        // The block is drawn where it will land, on a frame and on the
        // layer's row, stepping from frame to frame rather than floating
        // with the pointer. Only over the layer names, where the new layer
        // it would make has no row, does it follow the pointer up or down;
        // and past the outermost layer it gives a little, with the edge.
        let follows = target?.newLayer != nil && target?.newLayerHasRow != true
        let follow = CGSize(width: 0, height: follows ? translation.height : target?.pulled ?? 0)
        if carry != follow { carry = follow }
    }

    /// Where the clip's start is drawn, in window coordinates: the block's
    /// frame is the row's, at the row it was laid out in, and the place in
    /// time, the carry and the drop on another layer only move where it is
    /// drawn, so they are added to it.
    private func drawnStart(liveX: CGFloat) -> CGPoint {
        CGPoint(
            x: frameBox.frame.minX + liveX + carry.width,
            y: frameBox.frame.minY + (previewTarget?.offsetY ?? 0) + carry.height
        )
    }

    /// The timeline time the blade cuts at for `x` in the row: on a frame.
    private func bladeTime(atX x: CGFloat) -> CMTime {
        let time = CMTime(seconds: Double(max(0, x) / model.pixelsPerSecond), preferredTimescale: EditingProject.audioPlacementTimescale)
        return handlers.snap(handlers.snapTime(time) ?? time)
    }

    private typealias Edge = ClipEdge

    /// Sets the preview for a drag in progress.
    func showPreview(_ clip: TimelineClip) {
        if pendingDrop != nil { pendingDrop = nil }
        if preview != clip { preview = clip }
    }

    /// Commits a drop. Made, the preview stays up until the edited clip
    /// comes back down from the project (`onChange(of: model.clip)`).
    /// Refused, the clip springs back to where it was at once, flashing
    /// in the warning colour, with a note saying so (or why, where the
    /// edit said), so it is clear the edit didn't happen rather than that
    /// it was slow.
    func commitDrop(_ commit: () -> Bool) {
        dropCount += 1
        pendingDrop = dropCount
        guard commit() else {
            withAnimation(Design.Motion.respecting(Design.Motion.springBack)) { endDrop() }
            flash(refused: true)
            RefusalNotice.shared.tellUnlessJustTold("The clip can't go there, so it went back where it was.")
            return
        }
    }

    private func flash(refused: Bool) {
        if flashRefused != refused { flashRefused = refused }
        flashCount += 1
    }

    func endDrop() {
        if pendingDrop != nil { pendingDrop = nil }
        if preview != nil { preview = nil }
        if loopPiece != nil { loopPiece = nil }
        if previewTarget != nil { previewTarget = nil }
        sendMovePreview(nil)
    }

    // What a drag sends up, each only when it changed: these set state the
    // whole timeline reads, and a drag sends on every pointer move.

    func sendSnapIndicator(_ time: CMTime?) {
        if drag.snap.changes(to: time) { handlers.onSnapIndicator(time) }
    }

    private func sendGroupMove(_ move: GroupMovePreview?) {
        if drag.groupMove.changes(to: move) { handlers.onGroupMovePreview(move) }
    }

    private func sendMovePreview(_ target: ClipMovePreview?) {
        if drag.movePreview.changes(to: target) { handlers.onMovePreview(target) }
    }

    private func sendTrimPreview(_ clip: TimelineClip?, frames: TrimPreviewFrames = .both) {
        if drag.trimPreview.changes(to: clip.map { ClipDragBook.TrimDraft(clip: $0, frames: frames) }) {
            handlers.onTrimPreview(clip, frames)
        }
    }

    private func sendSlipDraft(_ clip: TimelineClip?, committing: Bool) {
        if drag.slipDraft.changes(to: ClipDragBook.SlipDraft(clip: clip, committing: committing)) {
            handlers.onSlipDraft(clip, committing)
        }
    }

    func timeDelta(_ translation: CGFloat) -> CMTime {
        CMTime(seconds: Double(translation / model.pixelsPerSecond), preferredTimescale: EditingProject.audioPlacementTimescale)
    }

    // MARK: Trimming

    /// A trim drag of `edge` moved by `translation` points, the pointer at
    /// `pointer`: previews it.
    private func trimChanged(_ edge: Edge, translation: CGFloat, pointer: CGPoint) {
        if !isTrimming {
            isTrimming = true
            // The row keeps drawing a clip being trimmed, so a trim that
            // scrolls its start out of view isn't culled and lost.
            handlers.onDragging(true)
        }
        tellRefusal()
        var delta = timeDelta(translation + (autoScroll?.scrolled ?? 0))
        let edgeTime = edge == .leading ? model.clip.startOffset : model.clip.endOffset
        let snapped = snappedEdge(CMTimeAdd(edgeTime, delta))
        if let snapped { delta = CMTimeSubtract(snapped, edgeTime) }
        sendSnapIndicator(snapped)
        let trimmed: TimelineClip
        /// What is left of a looped clip an iteration breaks off, and
        /// whether that one is out of footage.
        var broken: LoopTrim?
        if drag.kind == .trim, model.clip.loop != nil {
            broken = handlers.resolveLoopTrim(edge, CMTimeAdd(edgeTime, delta), drag.pieceID)
            trimmed = broken?.trimmed ?? model.clip
            sendTrimPreview(trimmed, frames: edge == .leading ? .first : .last)
        } else if drag.kind == .loop {
            trimmed = handlers.resolveLoop(edge, CMTimeAdd(edgeTime, delta)) ?? model.clip
            sendTrimPreview(trimmed, frames: edge == .leading ? .first : .last)
        } else if drag.kind == .retime {
            // A retime keeps the footage, so the frames at the edges stay
            // the same: the block shows the new length and speed.
            trimmed = handlers.resolveRetime(edge, CMTimeAdd(edgeTime, delta)) ?? model.clip
        } else {
            trimmed = switch edge {
            // The trim is in the source, which a retimed clip plays at its speed.
            case .leading: handlers.resolveTrimStart(model.clip.sourceTime(atTimelineTime: CMTimeAdd(model.clip.startOffset, delta))) ?? model.clip
            case .trailing: handlers.resolveTrimEnd(model.clip.sourceTime(atTimelineTime: CMTimeAdd(model.clip.endOffset, delta))) ?? model.clip
            }
            sendTrimPreview(trimmed, frames: edge == .leading ? .first : .last)
        }
        // Out of footage: the edge turns red while it is held there, as it
        // turns yellow where it snaps. A retime keeps the footage it has,
        // and a loop goes round it.
        let limit = drag.kind != .trim || model.clip.loop != nil ? nil : handlers.footageLimit(edge == .leading)
        let stopped = broken?.isOutOfFootage ?? limit.map { edge == .leading ? trimmed.startOffset <= $0 : trimmed.endOffset >= $0 } ?? false
        let stop: Edge? = stopped ? edge : nil
        if footageStop != stop { footageStop = stop }
        showPreview(broken?.rest ?? trimmed)
        if loopPiece != broken?.piece { loopPiece = broken?.piece }
        switch edge {
        case .leading: readout?.show(trimmed.startOffset, from: model.clip.startOffset, pointer: pointer)
        case .trailing: readout?.show(trimmed.endOffset, from: model.clip.endOffset, pointer: pointer)
        }
    }

    /// What an edge dragged to `time` snaps to: with the loop tool, the end
    /// of an iteration too, if nearer.
    private func snappedEdge(_ time: CMTime) -> CMTime? {
        let targets = [handlers.snapTime(time), drag.kind == .loop ? handlers.snapIteration(time) : nil]
        return targets.compactMap { $0 }.min { abs(CMTimeSubtract($0, time).seconds) < abs(CMTimeSubtract($1, time).seconds) }
    }

    /// A trim, retime or loop drag ended: commits it, or selects the clip
    /// when it was a click.
    private func trimEnded(_ edge: Edge) {
        readout?.hide()
        sendSnapIndicator(nil)
        sendTrimPreview(nil)
        footageStop = nil
        if let preview, preview != model.clip {
            let kind = drag.kind
            commitDrop {
                let dragged = loopPiece ?? preview
                let time = edge == .leading ? dragged.startOffset : dragged.endOffset
                if kind == .retime { return handlers.onRetime(edge, time) }
                if kind == .loop { return handlers.onLoop(edge, time) }
                // What plays at the edge, as the preview asked for it:
                // backwards, the start of the clip is the end of its trim.
                let source = model.clip.sourceTime(atTimelineTime: time)
                return edge == .leading ? handlers.onTrimStart(source) : handlers.onTrimEnd(source)
            }
        } else {
            if !isTrimming {
                clicked()
                // The edge's handle has the click, not the clip under it.
                if ClickKeys.clickCount == 2 {
                    let end: TransitionEdge = edge == .leading ? .leading : .trailing
                    let isJoined = edge == .leading && model.joinedLead != nil
                    doubleClicked(over: !isJoined && model.clip.transition(at: end) != nil ? end : nil)
                }
            }
            endDrop()
        }
        if isTrimming {
            isTrimming = false
            handlers.onDragging(false)
        }
    }

    /// A drag of `edge` moved `translation` sideways, the pointer at
    /// `pointer`: begins what the tool does with an edge, then follows it.
    private func edgeDragChanged(_ edge: Edge, translation: CGFloat, pointer: CGPoint) {
        if drag.kind == nil {
            drag.begin(ClipDragBook.Kind(edgeOf: model.tool) ?? .trim) { cancelDrag() }
            autoScroll?.begin()
        }
        guard !drag.isCancelledDrag else { return }
        trimChanged(edge, translation: translation, pointer: pointer)
        autoScroll?.track(pointerX: pointer.x) {
            if !drag.isCancelledDrag { trimChanged(edge, translation: translation, pointer: pointer) }
        }
    }

    /// The button came up on a drag of `edge`, or a click on it.
    private func edgeDragEnded(_ edge: Edge) {
        defer { drag.finish() }
        guard !drag.isCancelledDrag else { return }
        autoScroll?.end()
        trimEnded(edge)
    }

    /// Where this clip meets the one beside it at `edge`, both clips'
    /// handles lie there, and this block, on top, gets every press. The
    /// press's first sideways move says which was meant: toward the clip
    /// beside, this hands it the drag (`EdgeDragRelay`), to drag its own
    /// facing edge. Whether it took it.
    private func handEdgeDrag(_ edge: Edge, translation: CGFloat, location: CGPoint) -> Bool {
        let toward: CGFloat = edge == .leading ? -1 : 1
        guard drag.edgeDirection == toward, let relay = handlers.edgeRelay,
              let neighbour = handlers.adjoiningClip(edge)
        else { return false }
        let facing: Edge = edge == .leading ? .trailing : .leading
        guard relay.send(.changed(translation: translation, location: location), edge: facing, from: model.clip.id, to: neighbour)
        else { return false }
        drag.edgeHandedTo = (neighbour, facing)
        return true
    }

    /// Takes a drag of `edge` pressed on the clip beside this one
    /// (`handEdgeDrag` there), as if this block's own handle had been
    /// pressed. Refuses one it couldn't have begun itself: a locked clip,
    /// or a tool without edge drags.
    private func takeHandedEdgeDrag(_ edge: Edge, _ event: EdgeDragRelay.Event) -> Bool {
        switch event {
        case .changed(let translation, let location):
            if drag.kind == nil {
                guard model.tool.dragsEdges, !model.isLocked else { return false }
            }
            edgeDragChanged(edge, translation: translation, pointer: location)
        case .ended:
            if drag.kind != nil { edgeDragEnded(edge) }
        case .abandoned:
            guard drag.kind != nil else { break }
            if !drag.isCancelledDrag { cancelDrag() }
            drag.finish()
        }
        return true
    }

    /// Lets the clips beside this one hand it drags of its edges, with
    /// the block as it is now drawn.
    private func registerForHandedDrags() {
        handlers.edgeRelay?.register(model.clip.id) { edge, event in takeHandedEdgeDrag(edge, event) }
    }

    private func trimHandle(edge: Edge, liveX: CGFloat, liveWidth: CGFloat) -> some View {
        let width = Self.trimHandleWidth(forClipWidth: liveWidth)
        let handleX = edge == .leading ? liveX - width / 2 : liveX + liveWidth - width / 2
        return Color.clear
            .frame(width: width, height: model.height)
            .contentShape(Rectangle())
            .timelinePointer(.sideways(model.tool), .edge)
            .offset(x: handleX)
            .gesture(
                // From no distance, so a click on a handle still selects
                // the clip (`trimEnded`); a trim begins past three points.
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { value in
                        let dx = value.translation.width
                        if drag.edgeDirection == nil, dx != 0 { drag.edgeDirection = dx < 0 ? -1 : 1 }
                        guard hypot(value.translation.width, value.translation.height) >= 3 else { return }
                        if let handed = drag.edgeHandedTo {
                            handlers.edgeRelay?.send(
                                .changed(translation: dx, location: value.location),
                                edge: handed.edge, from: model.clip.id, to: handed.clipID
                            )
                        } else if drag.kind == nil, handEdgeDrag(edge, translation: dx, location: value.location) {
                            // The clip beside this one took the drag.
                        } else {
                            edgeDragChanged(edge, translation: dx, pointer: value.location)
                        }
                    }
                    .onEnded { _ in
                        drag.edgeDirection = nil
                        if let handed = drag.edgeHandedTo {
                            drag.edgeHandedTo = nil
                            handlers.edgeRelay?.send(.ended, edge: handed.edge, from: model.clip.id, to: handed.clipID)
                        } else {
                            edgeDragEnded(edge)
                        }
                    }
            )
    }
}

/// The frame's rectangle, widened about its middle to `minWidth` when it
/// is narrower: the area a press on a very short clip lands in.
private struct MinimumWidthRectangle: Shape {
    let minWidth: CGFloat

    func path(in rect: CGRect) -> Path {
        Path(rect.insetBy(dx: min(0, (rect.width - minWidth) / 2), dy: 0))
    }

}

extension ClipBlockView: Equatable {
    /// Whether the block would draw the same, so its row can skip drawing
    /// it again (the row marks it `.equatable()`): the same model, the same
    /// optional actions offered, the same handler box. The handlers
    /// themselves aren't compared; the box holds the row's newest ones,
    /// which the gestures of a block not drawn again read as they run.
    nonisolated static func == (lhs: ClipBlockView, rhs: ClipBlockView) -> Bool {
        MainActor.assumeIsolated {
            lhs.live === rhs.live && lhs.offered == rhs.offered && lhs.model == rhs.model
        }
    }
}

/// The shadow a selected or picked-up block casts on the track, outside
/// it only: cast by a solid copy of its outline whose inside is then
/// cleared, so the block's own translucent fill isn't darkened from below.
/// It composites two shapes, where a shadow on the block would draw the
/// whole block, its pictures and sound included, to cast one.
private struct BlockShadow<S: Shape>: View {
    let shape: S
    let lifted: Bool

    var body: some View {
        ZStack {
            shape.fill(.black.opacity(0.75))
                .shadow(color: .black.opacity(lifted ? 0.5 : 0.55), radius: lifted ? 10 : 6, y: lifted ? 7 : 1)
            shape.fill(.black).blendMode(.destinationOut)
        }
        .compositingGroup()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
