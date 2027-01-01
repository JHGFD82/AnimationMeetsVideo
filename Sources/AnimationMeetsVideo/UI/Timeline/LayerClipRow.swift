import CoreMedia
import SwiftUI

/// Where a clip being dragged will land, and what moves aside for it.
struct ClipMovePreview: Equatable {
    var start: CMTime
    /// Nil when it stays on its own layer.
    var layerID: UUID?
    /// How far the target layer's row is below the clip's own.
    var offsetY: CGFloat
    /// The clips on the target layer moving right to make room, by id.
    var pushed: [UUID: PushedClip] = [:]
    /// Set while the pointer is over the layer names (the clip keeps its
    /// time) or past the layers of an area (it starts at `start`): the
    /// clip goes onto a new layer there.
    var newLayer: NewLayerPlace?
    /// Whether the new layer's row is drawn, past the layers, and the clip
    /// on it, `offsetY` down; over the names it follows the pointer.
    var newLayerHasRow = false
    /// The edge of the layers the pointer is past, if it is.
    var edge: LayerEdgePull?
    /// How far the clip is drawn off its row while that edge holds it.
    var pulled: CGFloat = 0
}

/// Where clips picked together will land as one of them is dragged.
struct GroupMovePreview: Equatable {
    /// A layer the clips of one go to, and how far its row is below.
    struct Target: Equatable {
        var layerID: UUID
        var offsetY: CGFloat
    }

    var delta: CMTime
    /// Up or down across layers; nil while they stay on their own.
    var shift: LayerShift?
    /// Where the dragged clip goes, when to another layer.
    var target: Target?
    /// Where each layer's picked clips go, by layer, when to another.
    var targets: [UUID: Target] = [:]
    /// The edge of the layers the pointer is past, if it is.
    var edge: LayerEdgePull?
}

struct LayerClipRow: View {
    @Environment(BeatMatchController.self) private var beatMatch: BeatMatchController?
    /// Scrolls the area while media from the browser is held at its edge.
    @Environment(TimelineAutoScroll.self) private var autoScroll: TimelineAutoScroll?
    /// How much of the page turned to next, playing, is built.
    @Environment(TimelinePageAhead.self) private var pageAhead: TimelinePageAhead?
    let layer: TimelineLayer
    /// The layer's name as the timeline shows it, for VoiceOver.
    let name: String
    let frameRate: Double
    let project: EditingProject
    /// `project.structure` without the timeline's clips, worked out once for
    /// every row: what the row reads beyond its own layer (see `==`).
    let structure: EditingProject
    let timelineID: UUID
    let selection: TimelineSelection?
    /// This layer's clips picked together with a lasso.
    let groupSelected: Set<UUID>
    /// Adds a clip to the clips picked together, or takes it out.
    let onToggleGroup: (UUID) -> Void
    /// Shift-click on a clip: picks the clips from the one last clicked.
    let onSelectRange: (UUID) -> Void
    /// Whether the clips picked together are on more than one layer.
    var groupSpansLayers = false
    /// This layer's clips open in the motion designer, which draw as
    /// locked and take no edit (`ProjectState.lockedClipIDs`).
    var locked: Set<UUID> = []
    /// Whether the timeline is a pattern of one frame, whose clips have no
    /// time to be changed.
    var isOnePicture = false
    /// How far the clips picked together are being dragged, given only to
    /// rows that hold some of them.
    var groupMove: CMTime? = nil
    /// How far below this row they are drawn, going to another layer.
    var groupOffsetY: CGFloat = 0
    /// Where the clips picked together would land dragged by a time, with
    /// one of this layer's at a point in window coordinates.
    let resolveGroupMove: (CMTime, CGPoint?) -> GroupMovePreview
    /// Hears where the clips picked together are being dragged.
    let onGroupMovePreview: (GroupMovePreview?) -> Void
    /// Moves the clips picked together by a time, and across layers.
    let onMoveGroup: (CMTime, LayerShift?) -> Bool
    /// Copies the clips picked together by a time, and across layers.
    var onCopyGroup: (CMTime, LayerShift?) -> Void = { _, _ in }
    /// Moves a clip, with those picked with it, up or down layers.
    let onMoveLayers: (UUID, Int) -> Void
    /// Goes into a nested timeline.
    let onOpenTimeline: (_ timeline: UUID, _ clip: UUID) -> Void
    let pixelsPerSecond: CGFloat
    let width: CGFloat
    let height: CGFloat
    /// Draws each channel of sound clips' waveforms in a band of its own.
    let showsChannels: Bool
    /// The on-screen part of the row, in its own x coordinates.
    let visibleX: ClosedRange<CGFloat>
    /// Whether the row is in or near its area's view before that has been
    /// laid out, after which the row goes by where it is (`isNearView`).
    var startsNearView = true
    /// The incoming clip of the joining transition whose footage is open,
    /// drawn even out of view.
    var expandedJoint: UUID? = nil
    let onSelectClip: (TimelineClip) -> Void
    /// Where a clip dragged with the pointer at a point in window
    /// coordinates, and asked to start at a time, lands.
    let resolveMove: (TimelineClip, CGPoint, CMTime) -> ClipMovePreview?
    // The clip edits a drag ends in say whether they were made.
    /// Moves a clip to a start time, and to another layer when given.
    let onMoveClip: (UUID, UUID?, CMTime) -> Bool
    /// Moves a clip onto a new layer, above or below those of its kind.
    let onMoveClipToNewLayer: (UUID, NewLayerPlace, CMTime) -> Bool
    let onDraggingClip: (Bool) -> Void
    /// Clips on this layer moving aside for a clip being dragged, drawn
    /// where they will go until the move lands.
    let pushed: [UUID: PushedClip]
    /// Hears where a drag in progress will land, and nil when it ends.
    let onMovePreview: (ClipMovePreview?) -> Void
    let onDropScenes: ([MediaDragPayload], CMTime) -> Bool
    /// Shapes, generators and files dropped off the clips.
    var onDropObjects: ([ClipDropPayload], CMTime) -> Void = { _, _ in }
    let onEditJoint: (UUID) -> Void
    let onTrimClipStart: (UUID, CMTime) -> Bool
    let onTrimClipEnd: (UUID, CMTime) -> Bool
    /// Retimes a clip by moving an edge to a timeline time (the Retime tool).
    let onRetimeClip: (UUID, ClipEdge, CMTime) -> Bool
    /// Repeats a clip by moving an edge to a timeline time (the Loop tool).
    let onLoopClip: (UUID, ClipEdge, CMTime) -> Bool
    /// Gives every iteration of a looped clip a length.
    let onSetIteration: (UUID, CMTime) -> Bool
    /// The assets' scene scores, read as a trim is dragged (not compared
    /// in `==`), so its edge stops at a cut.
    let sceneTracks: () -> [UUID: ChangeScoreTrack]
    let onSetTransition: (UUID, TransitionKind, TransitionEdge) -> Void
    let onRemoveTransition: (UUID, TransitionEdge) -> Void
    let onSelectTransition: (TimelineClip, TransitionEdge) -> Void
    let onSetTransitionCurve: (UUID, TransitionEdge, TransitionCurve) -> Void
    /// Nil in a pattern, which has no layers of sound.
    let onDetachAudio: ((UUID) -> Void)?
    let tool: TimelineTool
    /// Rounds a time onto the timeline's frames.
    let snap: (CMTime) -> CMTime
    let onBlade: (UUID, CMTime) -> Void
    /// Slips a clip's footage by a time (positive plays later footage).
    let onSlip: (UUID, CMTime) -> Bool
    /// Ripples, rolls or slides a clip by a time (the Trim tool).
    var onTrimEdit: (UUID, TrimEdit, CMTime) -> Bool = { _, _, _ in false }
    /// The clips either side of what the Trim tool is moving, for the viewer.
    var onCutPreview: (TimelineClip?, TimelineClip?) -> Void = { _, _ in }
    /// A click with the Trim tool on a clip's edge, or on a cut.
    var onPickEditPoint: (TimelineClip, TrimEdit) -> Void = { _, _ in }
    /// The edge or cut picked on this layer, for the keys to move.
    var editPoint: EditPoint?
    /// What edges snap to, or nil with snapping off, read as a drag snaps
    /// (not compared in `==`, since it holds where every layer's clips are),
    /// and how close they must come.
    let liveSnap: LiveSnapTargets
    let snapTolerance: CMTime
    /// Where a drag snapped, to draw; nil when it didn't or ended.
    let onSnapIndicator: (CMTime?) -> Void
    let onTrimPreview: (TimelineClip?, TrimPreviewFrames) -> Void
    /// An edit of the joint at the start of a clip.
    let onApplyJointEdit: (UUID, JointEdit) -> Void
    let onSetTransitionDuration: (UUID, TransitionEdge, CMTime) -> Void
    /// Adds an effect to the end of a clip's stack.
    let onAddEffect: (UUID, EffectKind) -> Void
    /// Puts the preset with this ID on the clip, below its stack.
    let onApplyPreset: (UUID, String) -> Void
    /// Adds the copied clip's (or effect's) effects to the clip, and takes
    /// over the copied clip's time and shutter.
    let onPasteEffects: (UUID) -> Void
    /// Cut, Copy, Paste or Duplicate from a clip's context menu.
    let onClipboard: (UUID, ClipboardCommand) -> Void
    /// A clip Option-dragged: its copy's start, and the layer it goes onto
    /// if another, or the new layer.
    let onCopyClip: (UUID, CMTime, UUID?, NewLayerPlace?) -> Void
    /// Files from the Finder dropped on a clip, and the time they land at.
    let onDropFiles: ([URL], CMTime) -> Void
    /// A generator dropped on a clip that can't take it, and where.
    let onDropGenerator: (EffectKind, CMTime) -> Void
    var onDropShape: (ShapeDragPayload, CMTime) -> Void = { _, _ in }
    /// Sets whether a nested clip passes through.
    let onSetPassThrough: (UUID, Bool) -> Void
    /// Draws each clip's volume as a line across it.
    let showsVolumeLines: Bool
    /// Applies a change to a clip's time settings (see `editTime`), or to
    /// the clip itself.
    let onEditTime: (UUID, (inout ClipTime) -> Void) -> Void
    let onEditClip: (UUID, (inout TimelineClip) -> Void) -> Void
    /// Sets what an animated picture plays past its end.
    var onSetAfterItsEnd: (UUID, AfterItsEnd) -> Void = { _, _ in }
    /// Makes every iteration of a looped clip a clip, or leaves only one.
    var onBreakApartLoop: (UUID) -> Void = { _ in }
    var onRemoveLoop: (UUID) -> Void = { _ in }
    /// Sets how far down an adjustment clip reaches: to a layer, or every
    /// layer below for nil.
    let onSetReach: (UUID, UUID?) -> Void
    /// Corrects where a song's clip is sung, or at the playhead (see
    /// `ClipBlockHandlers.onCorrectSinging`).
    var onCorrectSinging: (TimelineClip, SungRanges?) -> Void = { _, _ in }
    var onSingingCommand: (TimelineClip, SingingCommand) -> Void = { _, _ in }
    /// Ties a clip to the music at a timeline time inside it, or at the
    /// playhead for nil.
    let onAttachToMusic: (UUID, CMTime?) -> Void
    /// On a Music layer: by song clip, the timeline times the selected
    /// clips are tied to it at.
    var musicMarks: [UUID: [CMTime]] = [:]
    /// Opens the motion designer on a clip, with the clips picked with it.
    let onMotionDesign: (UUID) -> Void
    let onMaskDesign: (UUID) -> Void
    /// Keeps a clip's frame at the playhead as a still.
    var onAddFreezeFrame: (UUID) -> Void = { _ in }
    /// Opens the Text Designer, or another that works on one effect.
    var onDesignEffect: (EffectDesignerKind, UUID) -> Void = { _, _ in }
    /// Opens the Transition Designer on a clip's transition: the one at an
    /// end of it, or for nil the one there is.
    var onDesignTransition: (UUID, TransitionEdge?) -> Void = { _, _ in }
    /// Gives the timeline a clip's frame size, frame rate and colour space.
    let onConformTimeline: (TimelineClip) -> Void
    /// Other… in a clip's Color menu: the color picker on it and the
    /// clips picked with it.
    var onPickColor: (UUID) -> Void = { _ in }
    var stillReimport: StillReimport?
    /// What the flags of the clips' markers do.
    var markers = MarkerActions()

    /// How far into a clip its markers are, to snap by as it is moved.
    private func markerOffsets(of clip: TimelineClip) -> [CMTime] {
        clip.placedMarkers(frame: Timeline.frameDuration(for: frameRate)).map { CMTimeSubtract($0.time, clip.startOffset) }
    }

    /// While a slip shortens a clip: how far the clips after it move in.
    private struct FollowerShift: Equatable {
        var clipID: UUID
        var after: CMTime
        /// Where a clip tied to the music holds still.
        var before: CMTime
        var shift: CMTime

        func moves(_ clip: TimelineClip) -> Bool { clip.startOffset >= after && clip.startOffset < before }
    }

    /// Whether the row is in or near its area's view, which scrolls up and
    /// down; nil until it is laid out.
    @State private var isNearView: Bool?
    @AppStorage(Preferences.marksSinging) private var marksSinging = true
    /// VoiceOver goes through every layer's clips, in view or not.
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var followerShift: FollowerShift?
    /// What a drag of the Trim tool's comes to: the clips beside the dragged
    /// one are drawn as it leaves them, until the edit arrives.
    @State private var trimDraft: TrimEditResult?
    /// Where the clips were as that drag began: once the edit arrives they
    /// are where they go, and shifting them again would show it twice.
    @State private var trimDraftStarts: [UUID: CMTime] = [:]
    /// The clip being moved or trimmed: drawn above its neighbors, and
    /// drawn wherever it is, so a drag scrolled away from it goes on.
    @State private var liftedClipID: UUID?
    /// Each clip's handlers, which its block reads as it acts.
    @State private var handlerStore = LiveClipHandlerStore()
    /// Passes a drag pressed on one clip's edge to the clip beside it
    /// when it moves that way (`EdgeDragRelay`).
    @State private var edgeRelay = EdgeDragRelay()
    /// The mouse over the clips too narrow for a block (`ClipSlivers`).
    @State private var sliverActions = SliverActions()
    /// The clip last under the pointer. Read so the row is drawn again when
    /// it changes; which clip is under the pointer is worked out from
    /// where that is, which a zoom changes too.
    @State private var hoveredClipID: UUID?

    /// Clips moving aside for media dragged from the browser over this
    /// layer. Only the layer under the drag reads where the pointer is, so
    /// the others don't redraw as it moves.
    private var browserPushed: [UUID: PushedClip] {
        let session = MediaDragSession.shared
        guard session.targetLayerID == layer.id else { return [:] }
        return project.pushedByPieces(session.pieces, onLayer: layer.id, in: timelineID, at: session.targetTime)
    }

    /// Where a clip is in time as drawn, start plus any shift, rounded so
    /// that the arithmetic of zooming doesn't read as a move.
    private func placeInTime(of clip: TimelineClip) -> Double {
        let shifted = clip.startOffset.seconds + Double(shiftX(of: clip) / max(pixelsPerSecond, 0.0001))
        return (shifted * 100_000).rounded() / 100_000
    }

    private func shiftX(of clip: TimelineClip) -> CGFloat {
        // A push applies only while the clip is still where it was: once
        // the move lands it is already there, and shifting it again would
        // show it twice as far for a frame.
        if let push = pushed[clip.id] ?? browserPushed[clip.id], clip.startOffset == push.from {
            return CMTimeSubtract(push.to, push.from).seconds * pixelsPerSecond
        }
        // The clips picked with a clip being dragged go along with it; the
        // dragged one draws its own place.
        if let groupMove, groupSelected.contains(clip.id), clip.id != liftedClipID {
            return groupMove.seconds * pixelsPerSecond
        }
        if let following = trimDraft?.following {
            guard clip.id != liftedClipID, clip.startOffset >= following.after, clip.startOffset < following.before, trimDraftStarts[clip.id] == clip.startOffset else { return 0 }
            return following.by.seconds * pixelsPerSecond
        }
        guard let followerShift, clip.id != followerShift.clipID, followerShift.moves(clip) else { return 0 }
        return followerShift.shift.seconds * pixelsPerSecond
    }

    /// How far below its row a clip is drawn: one going to another layer
    /// with the clip being dragged, which draws its own place.
    private func shiftY(of clip: TimelineClip) -> CGFloat {
        groupMove != nil && groupSelected.contains(clip.id) && clip.id != liftedClipID ? groupOffsetY : 0
    }

    /// A slip drag's draft: the viewer shows its first and last frames, and
    /// when it shortens the clip the clips after it follow on screen until
    /// the edit arrives.
    private func slipDraft(of clip: TimelineClip, _ draft: TimelineClip?, committing: Bool) {
        if let draft {
            let held = project.timeline(id: timelineID).flatMap { project.rippleRoom(after: clip, among: layer.clips, in: $0)?.held }
            followerShift = FollowerShift(
                clipID: clip.id, after: clip.endOffset, before: held ?? .positiveInfinity, shift: CMTimeSubtract(draft.endOffset, clip.endOffset)
            )
            onTrimPreview(draft, .both)
        } else {
            onTrimPreview(nil, .both)
            if !committing { followerShift = nil }
        }
    }

    /// A drag of the Trim tool's: those after a ripple follow it, those it
    /// trims are drawn trimmed, and the viewer shows the frames at the cut.
    /// Nil when it was dropped with nothing edited.
    private func trimEditDraft(of clip: TimelineClip, _ edit: TrimEdit, _ draft: TrimEditResult?) {
        if trimDraft == nil, draft != nil {
            trimDraftStarts = Dictionary(uniqueKeysWithValues: layer.clips.map { ($0.id, $0.startOffset) })
        }
        trimDraft = draft
        guard let draft else { return onTrimPreview(nil, .both) }
        let beside = project.clipsBeside(edit, of: clip.id, among: draft.layer.clips)
        onCutPreview(beside.outgoing, beside.incoming)
    }

    /// The clip as a drag of the Trim tool's beside it leaves it. The one
    /// dragged draws its own preview. One that follows a ripple too is
    /// moved by `shiftX`, as those that only follow are.
    private func drafted(_ clip: TimelineClip) -> TimelineClip {
        guard let trimDraft, clip.id != liftedClipID, var draft = trimDraft.clip(clip.id) else { return clip }
        if trimDraft.following != nil { draft.startOffset = clip.startOffset }
        return draft
    }

    /// How far either side of the view clips are still drawn, so a scroll
    /// or a rubber band's stretch doesn't show one arriving late.
    nonisolated static let cullMargin: CGFloat = 200

    /// Whether any of the clip is on screen, or nearly: `visibleX` is the
    /// on-screen part of a row laid out at `pixelsPerSecond`, in the row's
    /// own (unscrolled) coordinates.
    nonisolated static func isVisible(_ clip: TimelineClip, pixelsPerSecond: CGFloat, in visibleX: ClosedRange<CGFloat>) -> Bool {
        let start = CGFloat(clip.startOffset.seconds) * pixelsPerSecond
        let end = CGFloat(clip.endOffset.seconds) * pixelsPerSecond
        return end >= visibleX.lowerBound - cullMargin && start <= visibleX.upperBound + cullMargin
    }

    /// The part of the row a clip's block is told is on screen: `visibleX`,
    /// but without an end on a side where the view doesn't cut the clip.
    /// A clip wholly in view is so told the same wherever the timeline is
    /// scrolled, and isn't drawn again for it. An end left out never hides
    /// anything: a drag that takes the block past the view there only draws
    /// the part outside too. A clip far out of view, drawn since it is
    /// dragged or selected, gets both ends, as its block may be far from it.
    nonisolated static func cut(of clip: TimelineClip, pixelsPerSecond: CGFloat, by visibleX: ClosedRange<CGFloat>) -> ClosedRange<CGFloat> {
        let start = CGFloat(clip.startOffset.seconds) * pixelsPerSecond
        let end = CGFloat(clip.endOffset.seconds) * pixelsPerSecond
        guard isVisible(clip, pixelsPerSecond: pixelsPerSecond, in: visibleX) else { return visibleX }
        if end < visibleX.lowerBound || start > visibleX.upperBound { return -.infinity ... .infinity }
        return (start >= visibleX.lowerBound ? -.infinity : visibleX.lowerBound)...(end <= visibleX.upperBound ? .infinity : visibleX.upperBound)
    }

    /// Whether a row `height` tall is in view, or nearly, where `view` is
    /// what its area shows, in the row's own coordinates.
    nonisolated static func isNear(height: CGFloat, view: CGRect) -> Bool {
        view.maxY + cullMargin >= 0 && view.minY - cullMargin <= height
    }

    /// What is built of the page playing turns to next.
    private var ahead: TimelinePageAhead.Built? { pageAhead?.past(visibleX, pixelsPerSecond: pixelsPerSecond) }

    /// The clips drawn: those in view, sideways and up and down, those the
    /// next page will show, as far as it is built, and wherever they are, those being
    /// moved (dragged, pushed aside, following a slip), the one pressed
    /// for a drag handed to its neighbour, whose gesture still feeds it,
    /// the open joint's and the selected one, which the keyboard and
    /// VoiceOver may be on.
    /// A long timeline zoomed in has far more clips than show, and each is
    /// a large view; a tall stack of layers may have as many.
    private var shownClips: [TimelineClip] {
        let rowShows = voiceOver || isNearView ?? startsNearView
        let browser = browserPushed
        let selected = selection?.layerID == layer.id ? selection?.timelineClipID : nil
        var built = visibleX
        if let ahead { built = built.lowerBound...max(built.upperBound, ahead.limit - Self.cullMargin) }
        return layer.clips.filter { clip in
            (rowShows && Self.isVisible(clip, pixelsPerSecond: pixelsPerSecond, in: built)) || clip.id == liftedClipID || clip.id == edgeRelay.pressedClipID || clip.id == expandedJoint || clip.id == selected
                || pushed[clip.id] != nil || browser[clip.id] != nil
                || (groupMove != nil && groupSelected.contains(clip.id))
                || followerShift?.moves(clip) == true
                || trimDraft.map { $0.clip(clip.id) != nil || $0.following.map { clip.startOffset >= $0.after && clip.startOffset < $0.before } == true } == true
        }
    }

    // MARK: Narrow clips

    /// Whether a clip is too narrow on screen to press on its own.
    nonisolated static func isNarrow(_ clip: TimelineClip, pixelsPerSecond: CGFloat) -> Bool {
        CGFloat(clip.placedDuration.seconds) * pixelsPerSecond < ClipBlockView.minimumHitWidth
    }

    /// The clip at `x` in the row, or the nearest within a press's reach.
    nonisolated static func clipID(atX x: CGFloat, among clips: [TimelineClip], pixelsPerSecond: CGFloat) -> UUID? {
        var nearest: (id: UUID, distance: CGFloat)?
        for clip in clips {
            let start = CGFloat(clip.startOffset.seconds) * pixelsPerSecond
            let end = CGFloat(clip.endOffset.seconds) * pixelsPerSecond
            if x >= start, x < end { return clip.id }
            let distance = x < start ? start - x : x - end
            if distance <= ClipBlockView.minimumHitWidth / 2, distance < nearest?.distance ?? .infinity { nearest = (clip.id, distance) }
        }
        return nearest?.id
    }

    /// The clips that have blocks however narrow they are: `inUse`, and
    /// those before and after each, which a drag of its edge can go to
    /// (`EdgeDragRelay`).
    nonisolated static func wholeClipIDs(_ inUse: Set<UUID>, among clips: [TimelineClip]) -> Set<UUID> {
        guard !inUse.isEmpty else { return [] }
        var whole = inUse
        for index in clips.indices where inUse.contains(clips[index].id) {
            if index > clips.startIndex { whole.insert(clips[index - 1].id) }
            if index + 1 < clips.endIndex { whole.insert(clips[index + 1].id) }
        }
        return whole
    }

    /// The clips shown, parted into those with a block of their own and
    /// those drawn together, too narrow to press. With VoiceOver on, which
    /// goes through the clips one by one, every clip has its block. Also
    /// the narrow row's clip under the pointer, to lie over those beside
    /// it: each takes presses wider than it is, and the later one would
    /// take this one's.
    private func parted(_ clips: [TimelineClip]) -> (blocks: [TimelineClip], slivers: [TimelineClip], hovered: UUID?) {
        _ = hoveredClipID
        guard clips.contains(where: { Self.isNarrow($0, pixelsPerSecond: pixelsPerSecond) }) else { return (clips, [], nil) }
        let hovered = sliverActions.pointerViewX.flatMap {
            Self.clipID(atX: visibleX.lowerBound + $0, among: layer.clips, pixelsPerSecond: pixelsPerSecond)
        }
        if voiceOver { return (clips, [], hovered) }
        let selected = selection?.layerID == layer.id ? selection?.timelineClipID : nil
        let inUse = [hovered, selected, liftedClipID, edgeRelay.pressedClipID, expandedJoint, followerShift?.clipID].compactMap { $0 }
        let whole = Self.wholeClipIDs(Set(inUse), among: layer.clips)
        let goesToAnotherLayer = groupMove != nil && groupOffsetY != 0
        var blocks: [TimelineClip] = [], slivers: [TimelineClip] = []
        for clip in clips {
            let drawnTogether = Self.isNarrow(clip, pixelsPerSecond: pixelsPerSecond) && !whole.contains(clip.id)
                && !locked.contains(clip.id) && musicMarks[clip.id] == nil
                && !(goesToAnotherLayer && groupSelected.contains(clip.id))
            if drawnTogether { slivers.append(clip) } else { blocks.append(clip) }
        }
        return (blocks, slivers, hovered)
    }

    private func sliver(_ clip: TimelineClip) -> ClipSlivers.Sliver {
        let shift = shiftX(of: clip)
        let music = tiesToMusic ? clip.music.map { clip.timelineTime(forSourceTime: clip.musicFrame($0.frame)) } : nil
        return ClipSlivers.Sliver(
            clipID: clip.id,
            x: CGFloat(clip.startOffset.seconds) * pixelsPerSecond + shift,
            width: max(2, CGFloat(clip.placedDuration.seconds) * pixelsPerSecond),
            tone: Design.tone(of: clip, info: project.resolvedInfo(for: clip), on: layer.kind),
            isSelected: groupSelected.contains(clip.id), isEnabled: clip.enabled,
            musicX: music.map { CGFloat($0.seconds) * pixelsPerSecond + shift }
        )
    }

    /// Notes the pointer at `x` in the row, drawing the row again when it
    /// has come over another clip.
    private func pointerMoved(toX x: CGFloat) {
        sliverActions.pointerViewX = x - visibleX.lowerBound
        let clipID = Self.clipID(atX: x, among: layer.clips, pixelsPerSecond: pixelsPerSecond)
        if hoveredClipID != clipID { hoveredClipID = clipID }
    }

    /// Opens the Transition Designer from a clip's menu: on the transition
    /// the menu was opened over or nearest to, not the clip's first, which
    /// was the one to its left when it was opened over the right one.
    private func designTransitionAtPointer(on clip: TimelineClip) {
        let time = sliverActions.pointerViewX.map {
            CMTime(seconds: Double((visibleX.lowerBound + $0) / pixelsPerSecond), preferredTimescale: EditingProject.audioPlacementTimescale)
        }
        if let time, let there = project.designedTransition(at: time, onClip: clip.id, in: timelineID) {
            onDesignTransition(there.clipID, there.edge)
        } else {
            onDesignTransition(clip.id, nil)
        }
    }

    /// A click on a clip that has no block yet: what its block would do.
    private func clickedSliver(atX x: CGFloat) {
        guard let id = Self.clipID(atX: x, among: layer.clips, pixelsPerSecond: pixelsPerSecond), let clip = layer.clips.first(id: id) else { return }
        pointerMoved(toX: x)
        if tool == .blade {
            let time = snap(CMTime(seconds: Double(max(0, x) / pixelsPerSecond), preferredTimescale: EditingProject.audioPlacementTimescale))
            if time > clip.startOffset, time < clip.endOffset { onBlade(id, time) }
            return
        }
        switch SelectClick.current {
        case .toggle: onToggleGroup(id)
        case .extend: onSelectRange(id)
        case .only: onSelectClip(clip)
        }
    }

    /// Conform Timeline to Clip, for clips showing pictures of a file.
    private func conformAction(for clip: TimelineClip, info: ResolvedClipInfo?) -> (() -> Void)? {
        guard case .media(let media)? = info, media.kind.hasPictures, clip.streams != .audio else { return nil }
        return { onConformTimeline(clip) }
    }

    /// What opening a nested timeline's clip does; nil for any other clip.
    private func nestedOpener(for clip: TimelineClip) -> (() -> Void)? {
        guard case .timeline(let nestedID) = clip.source else { return nil }
        return { onOpenTimeline(nestedID, clip.id) }
    }

    /// Whether the layer's clips can be tied to the music: not songs, nor
    /// footage in a nested timeline, which its clip carries.
    private var tiesToMusic: Bool {
        layer.kind != .music && project.timeline(id: timelineID)?.tiesFootageToMusic ?? true
    }

    /// Music is beat matched; the panel works on the clip's song.
    private func beatMatchAction(for clip: TimelineClip) -> (() -> Void)? {
        guard layer.kind == .music, case .media(let assetID) = clip.source,
              project.mediaClip(id: assetID)?.url != nil, let beatMatch
        else { return nil }
        return { [project] in beatMatch.open(assetID: assetID, in: project) }
    }

    /// Takes the song's beat map off a Music clip's song; nil when it has
    /// none, as the timeline then shows the detected beats already.
    private func removeBeatsAction(for clip: TimelineClip) -> (() -> Void)? {
        guard layer.kind == .music, case .media(let assetID) = clip.source,
              project.mediaClip(id: assetID)?.beatMap.isEmpty == false, let beatMatch
        else { return nil }
        return { beatMatch.removeBeats(assetID: assetID) }
    }

    /// An adjustment clip's reach choices: every layer below its layer, or
    /// down to any video layer below. Nil for other clips.
    private func reachMenu(for clip: TimelineClip) -> ReachMenu? {
        guard clip.source == .adjustment, let timeline = project.timeline(id: timelineID) else { return nil }
        return ReachMenu(
            current: clip.reach,
            options: project.reachOptions(below: layer, in: timeline).map { .init(id: $0.id, name: project.displayName(of: $0, in: timeline)) },
            summary: project.reachDescription(of: clip, in: timeline)
        )
    }

    /// The view a clip's block is cut to: this one, or for a clip that only
    /// the page after it shows, that, so that turning to it draws nothing
    /// again.
    private func view(for clip: TimelineClip) -> ClosedRange<CGFloat> {
        guard let ahead, CGFloat(clip.startOffset.seconds) * pixelsPerSecond > visibleX.upperBound else { return visibleX }
        return ahead.page
    }

    /// What a clip's block draws from, which decides whether it is drawn
    /// again (`ClipBlockView.==`).
    private func blockModel(for clip: TimelineClip) -> ClipBlockModel {
        let isSelected = selection?.layerID == layer.id && selection?.timelineClipID == clip.id
        let isInGroup = groupSelected.contains(clip.id)
        let info = project.resolvedInfo(for: clip)
        return ClipBlockModel(
            clip: clip,
            frameRate: frameRate,
            info: info,
            typeColor: Design.tone(of: clip, info: info, on: layer.kind),
            hasLinkedAudio: project.canDetachAudio(clip),
            showsWaveform: project.isAudioOnly(clip),
            splitsChannels: showsChannels,
            marksSinging: layer.kind == .music && marksSinging,
            transitionsTaken: project.transitionsTaken(by: clip),
            joinedLead: project.joinedLead(of: clip, among: trimDraft?.layer.clips ?? layer.clips),
            isSelected: isSelected || isInGroup,
            isInGroup: isInGroup,
            groupSpansLayers: isInGroup && groupSpansLayers,
            isLocked: locked.contains(clip.id),
            isInPattern: isInPattern,
            hasNoTime: isOnePicture,
            selectedTransition: isSelected ? selection?.transitionEdge : nil,
            pixelsPerSecond: pixelsPerSecond,
            height: height,
            visibleX: Self.cut(of: clip, pixelsPerSecond: pixelsPerSecond, by: view(for: clip)),
            tool: tool,
            cuts: tool != .trim ? ClipCuts() : ClipCuts(
                leading: project.neighbour(of: clip, at: .leading, among: layer.clips) != nil,
                trailing: project.neighbour(of: clip, at: .trailing, among: layer.clips) != nil
            ),
            acceptsEffects: project.hasEffectStack(clip),
            acceptsSoundEffects: project.playsAudio(clip),
            effectCount: clip.effects.count { $0.part == nil && $0.kind != .patternClip } + clip.audioEffects.count,
            showsVolumeLine: showsVolumeLines && project.playsAudio(clip),
            fold: project.sourceFold(of: clip),
            canLoop: project.hasFootageToRepeat(clip) && project.refusal(of: .loop, for: clip, on: layer.kind) == nil,
            isStillPattern: project.isStillPattern(clip),
            passesThrough: clip.passThrough,
            hasPasteChanges: project.hasUnresolvedPasteChanges(clip),
            playsSound: project.playsAudio(clip),
            musicMarks: musicMarks[clip.id] ?? [],
            reach: reachMenu(for: clip)
        )
    }

    /// Has the layer show where a transition dragged over an end of a clip
    /// would go, or stop for nil; whether it can go there.
    private func hoverTransition(_ kind: TransitionKind, over clipID: UUID, _ edge: TransitionEdge?, isJoint: Bool = false) -> Bool {
        let session = TransitionDragSession.shared
        guard let edge else {
            session.leave(clipID, isJoint: isJoint)
            return true
        }
        session.hover(.init(clipID: clipID, edge: edge, isJoint: isJoint), layer: layer.id) {
            project.landing(ofTransition: kind, at: edge, of: clipID, in: timelineID, layer: layer.id, sceneTracks: sceneTracks())
        }
        if case .placed? = session.target?.landing { return true }
        return false
    }

    /// Which of the optional actions `blockHandlers(for:)` gives a clip,
    /// worked out without making them: every clip needs this each time the
    /// row is drawn, and almost none needs the handlers.
    private func offered(for clip: TimelineClip) -> ClipBlockHandlers.Offered {
        ClipBlockHandlers.Offered(
            openNested: nestedOpener(for: clip) != nil,
            beatMatch: beatMatchAction(for: clip) != nil,
            removeBeats: removeBeatsAction(for: clip) != nil,
            attachToMusic: tiesToMusic,
            setMusicPoint: tiesToMusic,
            motionDesign: offersMotionDesign(for: clip),
            conformTimeline: conformAction(for: clip, info: project.resolvedInfo(for: clip)) != nil,
            addFreezeFrame: project.canFreeze(clip)
        )
    }

    /// Songs and clips that play backwards don't open in the motion designer,
    /// nor do those of a pattern of one frame.
    private func offersMotionDesign(for clip: TimelineClip) -> Bool {
        layer.kind != .music && !clip.isReversed && !isOnePicture
    }

    private var isInPattern: Bool { project.timeline(id: timelineID)?.isPattern == true }

    /// What a clip's block does, made when the block first acts after the
    /// row is drawn (`LiveClipHandlers`), from the row as it was then, so
    /// these act with what the row last saw even when the block itself
    /// wasn't drawn again.
    private func blockHandlers(for clip: TimelineClip) -> ClipBlockHandlers {
        ClipBlockHandlers(
            onToggleInGroup: { onToggleGroup(clip.id) },
            onSelectRange: { onSelectRange(clip.id) },
            resolveGroupMove: resolveGroupMove,
            onGroupMovePreview: onGroupMovePreview,
            onMoveGroup: onMoveGroup,
            onCopyGroup: onCopyGroup,
            onMoveLayers: { onMoveLayers(clip.id, $0) },
            onOpenNested: nestedOpener(for: clip),
            resolveMove: { start, pointer in resolveMove(clip, pointer, start) },
            resolveTrimStart: {
                project.resolvedTrimStart(of: clip.id, in: timelineID, layer: layer.id, to: $0, sceneTracks: sceneTracks())
            },
            resolveTrimEnd: {
                project.resolvedTrimEnd(of: clip.id, in: timelineID, layer: layer.id, to: $0, sceneTracks: sceneTracks())
            },
            footageLimit: {
                project.footageLimit(of: clip.id, in: timelineID, layer: layer.id, atStart: $0, sceneTracks: sceneTracks())
            },
            onSelect: { onSelectClip(clip) },
            onMove: { newStart, targetLayerID in onMoveClip(clip.id, targetLayerID, newStart) },
            onMoveToNewLayer: { place, start in onMoveClipToNewLayer(clip.id, place, start) },
            onDragging: { dragging in
                liftedClipID = dragging ? clip.id : nil
                onDraggingClip(dragging)
            },
            onMovePreview: onMovePreview,
            onTrimStart: { newTrimStart in onTrimClipStart(clip.id, newTrimStart) },
            onTrimEnd: { newTrimEnd in onTrimClipEnd(clip.id, newTrimEnd) },
            onTrimPreview: onTrimPreview,
            onSetTransition: { kind, edge in onSetTransition(clip.id, kind, edge) },
            onHoverTransition: { kind, edge in hoverTransition(kind, over: clip.id, edge) },
            onRemoveTransition: { edge in onRemoveTransition(clip.id, edge) },
            onSelectTransition: { edge in onSelectTransition(clip, edge) },
            onSetTransitionCurve: { edge, curve in onSetTransitionCurve(clip.id, edge, curve) },
            onDetachAudio: onDetachAudio.map { detach in { detach(clip.id) } },
            snap: snap,
            onBlade: { time in onBlade(clip.id, time) },
            resolveSlip: { project.resolvedSlip(of: clip.id, in: timelineID, layer: layer.id, by: $0, sceneTracks: sceneTracks()) },
            onSlip: { delta in onSlip(clip.id, delta) },
            onSlipDraft: { draft, committing in slipDraft(of: clip, draft, committing: committing) },
            // For what leaves the clip's footage where it is, so its own
            // markers count.
            snapTime: {
                liveSnap.targets?.nearest(to: $0, within: snapTolerance, excluding: clip.id, ownMarkers: true, framed: project.isFrameLocked(clip))
            },
            snapSpan: { start, duration in
                liveSnap.targets?.snappedStart(
                    start, duration: duration, marks: markerOffsets(of: clip), within: snapTolerance, excluding: clip.id,
                    framed: project.isFrameLocked(clip)
                )
            },
            onSnapIndicator: onSnapIndicator,
            onSetTransitionDuration: { edge, duration in onSetTransitionDuration(clip.id, edge, duration) },
            onAddEffect: { kind in onAddEffect(clip.id, kind) },
            onApplyPreset: { onApplyPreset(clip.id, $0) },
            onPasteEffects: { onPasteEffects(clip.id) },
            onClipboard: { onClipboard(clip.id, $0) },
            onCopy: { start, target, place in onCopyClip(clip.id, start, target, place) },
            onDropFiles: onDropFiles,
            onDropGenerator: onDropGenerator, onDropShape: onDropShape,
            onSetPassThrough: { onSetPassThrough(clip.id, $0) },
            onEditTime: { change in onEditTime(clip.id, change) },
            onEditClip: { change in onEditClip(clip.id, change) },
            onSetReach: { bottom in onSetReach(clip.id, bottom) },
            onBeatMatch: beatMatchAction(for: clip),
            onRemoveBeats: removeBeatsAction(for: clip),
            onCorrectSinging: { onCorrectSinging(clip, $0) },
            onSingingCommand: { onSingingCommand(clip, $0) },
            onAttachToMusic: !tiesToMusic ? nil : { onAttachToMusic(clip.id, nil) },
            onSetMusicPoint: !tiesToMusic ? nil : { time in onAttachToMusic(clip.id, time) },
            onMotionDesign: !offersMotionDesign(for: clip) ? nil : { onMotionDesign(clip.id) },
            onMaskDesign: project.hasEffectStack(clip) ? { onMaskDesign(clip.id) } : nil,
            onAddFreezeFrame: project.canFreeze(clip) ? { onAddFreezeFrame(clip.id) } : nil,
            effectDesigners: project.hasEffectStack(clip) ? EffectDesignerKind.offered(for: clip) : [],
            onDesignEffect: { onDesignEffect($0, clip.id) },
            onDesignTransition: { onDesignTransition(clip.id, $0) },
            onDesignTransitionAtPointer: { designTransitionAtPointer(on: clip) },
            onConformTimeline: conformAction(for: clip, info: project.resolvedInfo(for: clip)),
            onPickColor: { onPickColor(clip.id) },
            onSetAfterItsEnd: { onSetAfterItsEnd(clip.id, $0) },
            reimportTitle: { media in StillReimport.title(for: media) { project.clipCount(ofAsset: media.id) } },
            onReimportAsVideo: { stillReimport?.run($0) },
            resolveRetime: { edge, time in project.resolvedRetime(of: clip.id, in: timelineID, layer: layer.id, edge: edge, to: time) },
            onRetime: { edge, time in onRetimeClip(clip.id, edge, time) },
            resolveLoop: { edge, time in project.resolvedLoopEdge(of: clip.id, in: timelineID, layer: layer.id, edge: edge, to: time) },
            onLoop: { edge, time in onLoopClip(clip.id, edge, time) },
            resolveLoopPoint: { index, time in
                project.resolvedLoopPoint(of: clip.id, in: timelineID, layer: layer.id, index: index, to: time, sceneTracks: sceneTracks())
            },
            onSetIteration: { onSetIteration(clip.id, $0) },
            resolveLoopTrim: { edge, time, pieceID in
                project.resolvedLoopTrim(
                    of: clip.id, in: timelineID, layer: layer.id, edge: edge, to: time, pieceID: pieceID, sceneTracks: sceneTracks()
                )
            },
            onBreakApartLoop: { onBreakApartLoop(clip.id) },
            onRemoveLoop: { onRemoveLoop(clip.id) },
            snapIteration: { time in
                guard liveSnap.targets != nil, project.hasFootageToRepeat(clip), let end = clip.iterationEnd(nearest: time),
                      abs(CMTimeSubtract(end, time).seconds) <= snapTolerance.seconds
                else { return nil }
                return end
            },
            refusal: { project.refusal(of: $0, for: clip, on: layer.kind) },
            resolveTrimEdit: { edit, delta in
                project.resolvedTrimEdit(edit, of: clip.id, in: timelineID, layer: layer.id, by: delta, sceneTracks: sceneTracks())
            },
            onTrimEdit: { edit, delta in onTrimEdit(clip.id, edit, delta) },
            onTrimEditDraft: { edit, draft in trimEditDraft(of: clip, edit, draft) },
            trimEditRefusal: { project.refusal(of: $0, to: clip.id, in: timelineID, layer: layer.id) },
            onPickEditPoint: { onPickEditPoint(clip, $0) },
            markers: markers,
            adjoiningClip: { edge in
                EdgeDragRelay.adjoining(clip, at: edge, among: layer.clips, pixelsPerSecond: pixelsPerSecond)
            },
            edgeRelay: edgeRelay
        )
    }

    /// The project with the layer as a drag of the Trim tool's leaves it,
    /// for where its transitions are drawn.
    private var draftedProject: EditingProject {
        guard let trimDraft else { return project }
        var copy = project
        copy.updateLayer(layer.id, in: timelineID) { $0.clips = trimDraft.layer.clips }
        return copy
    }

    var body: some View {
        let clips = shownClips
        let (blocks, narrow, hovered) = parted(clips)
        let _ = sliverActions.onClick = { clickedSliver(atX: $0) }
        let _ = sliverActions.onDropHover = { pointerMoved(toX: $0) }
        // One copy of the row for every clip's handlers to be made from.
        let makeHandlers = blockHandlers
        let shownProject = draftedProject
        ZStack(alignment: .topLeading) {
            if !narrow.isEmpty {
                ClipSlivers(slivers: narrow.map(sliver), height: height, actions: sliverActions)
                    .equatable()
                    .opacity(layer.isHidden ? 0.4 : 1)
            }
            ForEach(blocks) { clip in
                ClipBlockView(
                    model: blockModel(for: drafted(clip)),
                    handlers: handlerStore.box(for: clip.id, offering: offered(for: clip)) { makeHandlers(clip) }
                )
                .equatable()
                .offset(x: shiftX(of: clip), y: shiftY(of: clip))
                // Clips glide to where they are put, in whichever layer
                // they are: aside as a drag makes room, and along as an
                // edit moves them. What is animated is the place in time,
                // start plus the shift, so zooming doesn't move it, and
                // when a move lands the shift and the new start cancel out
                // and nothing glides twice. Under the Trim tool they keep
                // up with the edge they follow instead.
                .animation(
                    Design.Motion.respecting(Design.Motion.glide), value: trimDraft == nil ? placeInTime(of: clip) : clip.startOffset.seconds
                )
                .zIndex(liftedClipID == clip.id ? 1 : hovered == clip.id ? 0.5 : 0)
                // A hidden layer's clips are faded, as a turned-off clip
                // is, though their own look says nothing changed.
                .opacity(layer.isHidden ? 0.4 : 1)
            }
            // Transitions joining two clips sit over the cut, on top of both.
            ForEach(clips.filter { $0.transitionIn != nil }) { clip in
                if let joint = shownProject.joint(at: clip.id, in: timelineID, layer: layer.id) {
                    let isSelected = selection?.layerID == layer.id && selection?.timelineClipID == clip.id
                        && selection?.transitionEdge == .leading
                    JoinedTransitionBridge(
                        joint: joint,
                        isSelected: isSelected,
                        pixelsPerSecond: pixelsPerSecond,
                        height: height,
                        onSelect: { onSelectTransition(clip, .leading) },
                        onEdit: { onEditJoint(clip.id) },
                        onSetKind: { kind in
                            TransitionDragSession.shared.end()
                            onSetTransition(clip.id, kind, .leading)
                        },
                        onHoverTransition: { over in
                            guard let kind = TransitionDragSession.shared.dragged else { return true }
                            return hoverTransition(kind, over: clip.id, over ? .leading : nil, isJoint: true)
                        },
                        onSetCurve: { curve in onSetTransitionCurve(clip.id, .leading, curve) },
                        onRemove: { onRemoveTransition(clip.id, .leading) },
                        onDesign: { onDesignTransition(clip.id, .leading) },
                        opensOnDoubleClick: !isInPattern,
                        previewResize: { edit in
                            var copy = project
                            copy.applyJointEdit(edit, at: clip.id, in: timelineID, layer: layer.id, sceneTracks: sceneTracks())
                            return copy.joint(at: clip.id, in: timelineID, layer: layer.id)
                        },
                        onResize: { edit in onApplyJointEdit(clip.id, edit) }
                    )
                    // The edges it covers are what the trim, retime and
                    // loop tools drag.
                    .allowsHitTesting(!tool.reachesUnderTransitions)
                    // Already where a drag of the Trim tool's has it.
                    .offset(x: trimDraft == nil ? shiftX(of: clip) : 0, y: shiftY(of: clip))
                }
            }
            if let editPoint, tool == .trim, let clip = (trimDraft?.layer ?? layer).clips.first(id: editPoint.clipID) {
                EditPointMark(edit: editPoint.edit, height: height)
                    .offset(x: EditPointMark.x(of: editPoint.edit, on: clip, pixelsPerSecond: pixelsPerSecond))
            }
        }
        .onChange(of: layer.clips) { _, clips in
            followerShift = nil
            trimDraft = nil
            handlerStore.keep(only: Set(clips.map(\.id)))
        }
        // offset() shifts rendering without changing the size a view reports
        // to its parent, so without an explicit width here the row would
        // size itself to its (un-offset) widest clip rather than spanning
        // the full timeline — leaving every clip's absolute x-position
        // anchored to the wrong origin instead of true timeline time 0.
        .frame(width: width, height: height, alignment: .topLeading)
        .onGeometryChange(for: Bool.self) { proxy in
            proxy.bounds(of: .scrollView(axis: .vertical)).map { Self.isNear(height: proxy.size.height, view: $0) } ?? true
        } action: { near in
            isNearView = near
        }
        .contentShape(Rectangle())
        .timelinePointer(.tool(tool), .track)
        // The clip under the pointer has its block, ready for a press. Once
        // the pointer leaves, the last one keeps it: its menu may be open.
        .onContinuousHover { phase in
            if case .active(let location) = phase { pointerMoved(toX: location.x) }
        }
        // While media from the browser is over the layer, it is drawn where
        // it would land; dropped, it goes there.
        .overlay(alignment: .topLeading) {
            LayerDropPreview(project: project, timelineID: timelineID, layerID: layer.id, pixelsPerSecond: pixelsPerSecond, height: height)
        }
        // And a transition from the panel, over a clip's end.
        .overlay(alignment: .topLeading) {
            if let timeline = project.timeline(id: timelineID) {
                TransitionDropPreview(layerID: layer.id, frameDuration: timeline.frameDuration, pixelsPerSecond: pixelsPerSecond, height: height)
            }
        }
        .onDrop(of: [.text, .url], delegate: LayerMediaDropDelegate(
            layerID: layer.id,
            pixelsPerSecond: pixelsPerSecond,
            fits: { [project, timelineID, layerID = layer.id] time in
                project.landing(of: MediaDragSession.shared.pieces, onLayer: layerID, in: timelineID, at: time) != nil
            },
            onDrop: onDropScenes,
            onDropObjects: onDropObjects,
            onHover: { [autoScroll, kind = layer.kind] in autoScroll?.trackVertically(in: kind) }
        ))
        // VoiceOver goes through the layers, then into each one's clips.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }
}

extension LayerClipRow: Equatable {
    /// Whether the row would draw and act the same, so it needn't be redrawn
    /// (the timeline marks it `.equatable()`): its own layer is the same, as
    /// are its sizes, selection, tool and snap tolerance, and the project's
    /// structure without the clips (the media, other timelines, the layers'
    /// order, kinds and names). Where other layers' clips are is read as an
    /// action runs (`liveSnap`, `TimelineView.resolveMove`), so moving a
    /// clip, or dragging a value, on another layer changes none of these.
    /// The closures aren't compared; they are made from the same inputs.
    nonisolated static func == (lhs: LayerClipRow, rhs: LayerClipRow) -> Bool {
        MainActor.assumeIsolated {
            lhs.layer == rhs.layer && lhs.name == rhs.name && lhs.frameRate == rhs.frameRate
                && lhs.timelineID == rhs.timelineID && lhs.selection == rhs.selection
                && lhs.groupSelected == rhs.groupSelected && lhs.groupSpansLayers == rhs.groupSpansLayers
                && lhs.locked == rhs.locked && lhs.isOnePicture == rhs.isOnePicture
                && lhs.groupMove == rhs.groupMove && lhs.groupOffsetY == rhs.groupOffsetY
                && lhs.pixelsPerSecond == rhs.pixelsPerSecond && lhs.width == rhs.width && lhs.height == rhs.height
                && lhs.showsChannels == rhs.showsChannels && lhs.visibleX == rhs.visibleX
                && lhs.expandedJoint == rhs.expandedJoint
                && lhs.pushed == rhs.pushed && lhs.tool == rhs.tool && lhs.editPoint == rhs.editPoint
                && lhs.snapTolerance == rhs.snapTolerance
                && lhs.showsVolumeLines == rhs.showsVolumeLines
                && lhs.structure == rhs.structure && lhs.musicMarks == rhs.musicMarks
        }
    }
}
