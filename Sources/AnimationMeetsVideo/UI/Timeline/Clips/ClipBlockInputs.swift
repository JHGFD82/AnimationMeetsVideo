import CoreMedia
import SwiftUI

/// Everything a clip block draws from: the values `ClipBlockView.==`
/// compares, so a block whose clip, size and state are unchanged isn't
/// drawn again when its row is (another clip on the layer moved, the
/// selection went to another clip, a drag pushed its neighbours aside).
struct ClipBlockModel: Equatable {
    var clip: TimelineClip
    /// The timeline's rate: VoiceOver reads times as its timecode, and moves
    /// and trims by its frames.
    var frameRate: Double
    var info: ResolvedClipInfo?
    var typeColor: Color
    /// Shows a sound badge, and offers to detach the sound.
    var hasLinkedAudio: Bool
    /// Draws the clip's sound behind its label when the layer is tall
    /// enough; for clips that are sound alone.
    var showsWaveform: Bool
    /// Draws the waveform's channels apart, at any height.
    var splitsChannels: Bool
    /// Marks where the clip's song is sung, to be corrected there; for
    /// clips on a Music layer, unless turned off in View Options.
    var marksSinging = false
    /// Which transitions dropped from the panel it takes: of pictures, or
    /// of sound on a clip that only makes sound.
    var transitionsTaken: TransitionsTaken
    /// Set when the clip's way in joins it to the clip before: that
    /// transition is drawn over the cut by the row instead.
    var joinedLead: CMTime?
    var isSelected: Bool
    /// Whether the clip is one of several picked together with a lasso, which
    /// draw as selected and are copied, deleted and nested as one.
    var isInGroup = false
    /// Whether the clips picked together are on more than one layer, which
    /// the motion designer can't open on.
    var groupSpansLayers = false
    /// Whether the clip is open in the motion designer, which alone may
    /// change it meanwhile: the block shows a lock, and offers no move,
    /// trim, blade, drop or edit (`ProjectState.lock`).
    var isLocked = false
    /// Whether it is on a pattern's timeline, where a double-click opens
    /// nothing.
    var isInPattern = false
    /// Whether that pattern is one frame long (`Timeline.isOnePicture`): the
    /// clip has no time to move, trim, retime or loop in.
    var hasNoTime = false
    /// The transition selected on this clip, which shows its curve's points
    /// when there is room.
    var selectedTransition: TransitionEdge?
    var pixelsPerSecond: CGFloat
    var height: CGFloat
    /// The part of the row on screen, endless on a side where the view
    /// doesn't cut the clip (`LayerClipRow.cut`).
    var visibleX: ClosedRange<CGFloat>
    /// Arrow moves and trims, blade splits where clicked, slip changes the
    /// footage a clip plays, retime and loop what dragging an edge does.
    var tool: TimelineTool
    /// Whether the clip meets another at each edge, where the Trim tool
    /// rolls; told only while that tool is out.
    var cuts = ClipCuts()
    /// Clips with pictures take effects dragged from the effects panel.
    var acceptsEffects: Bool
    /// Clips with sound take sound effects.
    var acceptsSoundEffects = false
    /// How many effects are in the clip's stacks, picture and sound, for
    /// its badge.
    var effectCount: Int
    /// Draws the clip's volume as a line across it.
    var showsVolumeLine: Bool
    /// How the clip goes on past its source's end; nil for one that ends.
    var fold: SourceFold?
    /// Whether the Loop tool can repeat it, for VoiceOver's actions; false
    /// for a clip with nothing to repeat too, which the tool only trims.
    var canLoop = false
    /// Whether it places a pattern whose picture never changes.
    var isStillPattern = false
    /// Whether it places a pattern.
    var isPattern: Bool { clip.patternPlacement != nil }
    /// For a nested clip: whether its layers are drawn into the timeline it
    /// is placed in.
    var passesThrough: Bool
    /// Whether an effect of the clip has paste changes left to resolve.
    var hasPasteChanges: Bool
    /// Whether the clip makes sound, which a retimed clip's sound choice is for.
    var playsSound: Bool
    /// For a song: the timeline times the selected clips are tied to it at,
    /// marked on it to show what their music points hold on to.
    var musicMarks: [CMTime] = []
    /// For an adjustment clip: what it reaches, and the choices.
    var reach: ReachMenu?
}

/// The edges of a clip where it meets another.
struct ClipCuts: Equatable {
    var leading = false
    var trailing = false
}

/// What a clip block does: the closures its gestures, drops, menus and
/// VoiceOver actions call. Not compared, so a block that isn't drawn again
/// keeps the gestures it installed when it last was; they reach these
/// through `LiveClipHandlers`, which its row renews every time it is
/// drawn, so they always act with what the row last saw. A closure here
/// must not hold anything the row doesn't redraw for (see
/// `LayerClipRow.==`): what it needs beyond that it reads as it runs,
/// through reference-type stores (`liveSnap`, the host's `readProject`).
struct ClipBlockHandlers {
    /// Adds the clip to the clips picked together, or takes it out: the way to
    /// pick several without a lasso.
    var onToggleInGroup: () -> Void
    /// Shift-click: picks the clips from the one last clicked to this one.
    var onSelectRange: () -> Void
    /// Where the clips picked with this one go dragged by a time, the
    /// pointer at a point in window coordinates, or nil to keep them on
    /// their layers: whole frames, none before zero.
    var resolveGroupMove: (CMTime, CGPoint?) -> GroupMovePreview
    /// Hears where the clips picked together are being dragged, and nil
    /// when the drag ends.
    var onGroupMovePreview: (GroupMovePreview?) -> Void
    /// Moves the clips picked together by a time, and across layers with a
    /// shift.
    var onMoveGroup: (CMTime, LayerShift?) -> Bool
    /// Copies the clips picked together by a time, and across layers with
    /// a shift, leaving them where they are: an Option-drag of them.
    var onCopyGroup: (CMTime, LayerShift?) -> Void = { _, _ in }
    /// Moves the clip, or the clips picked together, a layer up (-1) or
    /// down (1).
    var onMoveLayers: (Int) -> Void = { _ in }
    /// For a nested timeline's clip: goes into the timeline it plays (a
    /// double-click, the menu's Open Timeline); `ClipDoubleClick` has what
    /// one opens on other clips.
    var onOpenNested: (() -> Void)?
    var resolveMove: (CMTime, CGPoint) -> ClipMovePreview?
    var resolveTrimStart: (CMTime) -> TimelineClip?
    var resolveTrimEnd: (CMTime) -> TimelineClip?
    /// Where the clip's footage runs out past its leading edge (true) or
    /// trailing edge, on the timeline (`EditingProject.footageLimit`); nil
    /// for none. A trim drag held there draws its edge red.
    var footageLimit: (Bool) -> CMTime? = { _ in nil }
    var onSelect: () -> Void
    // The edits a drag lets go of say whether they were made: one that
    // wasn't (it was refused) springs back at once, and says so.
    var onMove: (CMTime, UUID?) -> Bool
    /// Onto a new layer, starting at a time.
    var onMoveToNewLayer: (NewLayerPlace, CMTime) -> Bool
    var onDragging: (Bool) -> Void
    /// Hears where a move drag will land, and nil when it ends.
    var onMovePreview: (ClipMovePreview?) -> Void
    var onTrimStart: (CMTime) -> Bool
    var onTrimEnd: (CMTime) -> Bool
    /// Hears each trim draft with the edge being dragged, for the viewer
    /// to show the frame there, then nil when the drag ends.
    var onTrimPreview: (TimelineClip?, TrimPreviewFrames) -> Void
    var onSetTransition: (TransitionKind, TransitionEdge) -> Void
    /// A transition dragged over an end of the clip, or off it for nil;
    /// whether it can go there.
    var onHoverTransition: (TransitionKind, TransitionEdge?) -> Bool = { _, _ in true }
    var onRemoveTransition: (TransitionEdge) -> Void
    var onSelectTransition: (TransitionEdge) -> Void
    var onSetTransitionCurve: (TransitionEdge, TransitionCurve) -> Void
    var onDetachAudio: (() -> Void)?
    var snap: (CMTime) -> CMTime
    /// Splits the clip at a timeline time, from the blade.
    var onBlade: (CMTime) -> Void
    /// The clip after slipping by a time (positive plays later footage).
    var resolveSlip: (CMTime) -> TimelineClip?
    var onSlip: (CMTime) -> Bool
    /// Hears each slip draft, then nil when the drag ends (with whether the
    /// slip is being committed).
    var onSlipDraft: (TimelineClip?, Bool) -> Void
    /// The snap target near a timeline time, if snapping is on.
    var snapTime: (CMTime) -> CMTime?
    /// Where a moved clip starting at a time and lasting a duration snaps
    /// to, by whichever end is nearer a target, and that target.
    var snapSpan: (CMTime, CMTime) -> (start: CMTime, target: CMTime)?
    var onSnapIndicator: (CMTime?) -> Void
    /// Sets a transition's length, from dragging its inner side.
    var onSetTransitionDuration: (TransitionEdge, CMTime) -> Void
    var onAddEffect: (EffectKind) -> Void
    var onApplyPreset: (String) -> Void
    var onPasteEffects: () -> Void
    var onClipboard: (ClipboardCommand) -> Void
    /// An Option-drag: a copy goes where the drag would have moved the
    /// clip (its start, and the layer if another, or a new layer's place).
    var onCopy: (CMTime, UUID?, NewLayerPlace?) -> Void
    /// Files from the Finder dropped on the clip go onto its layer there.
    var onDropFiles: ([URL], CMTime) -> Void
    /// A generator (text or a shape) from the browser dropped on a clip
    /// that isn't one, and the time it lands at: it makes a clip of its
    /// own on a new layer above, since it can't go into this clip.
    var onDropGenerator: (EffectKind, CMTime) -> Void
    /// One of the project's shapes dropped on the clip goes over it.
    var onDropShape: (ShapeDragPayload, CMTime) -> Void = { _, _ in }
    var onSetPassThrough: (Bool) -> Void
    var onEditTime: ((inout ClipTime) -> Void) -> Void
    var onEditClip: ((inout TimelineClip) -> Void) -> Void
    /// Sets how far down an adjustment clip reaches: to a layer, or every
    /// layer below for nil.
    var onSetReach: (UUID?) -> Void = { _ in }
    /// Opens the beat match panel for the clip's song; nil for clips that
    /// aren't on a Music layer.
    var onBeatMatch: (() -> Void)?
    /// Removes the song's beat map; nil unless the clip's song has one.
    var onRemoveBeats: (() -> Void)?
    /// Corrects where the clip's song is sung, in seconds of its file; nil
    /// goes back to what listening finds.
    var onCorrectSinging: (SungRanges?) -> Void = { _ in }
    /// The same at the playhead, from the menu and VoiceOver.
    var onSingingCommand: (SingingCommand) -> Void = { _ in }
    /// Ties the clip to the music at the playhead; nil for clips on a Music
    /// layer, which are the music.
    var onAttachToMusic: (() -> Void)?
    /// Ties the frame playing at a timeline time inside the clip to the
    /// music there, from dragging its music point; nil where
    /// `onAttachToMusic` is.
    var onSetMusicPoint: ((CMTime) -> Void)?
    /// Opens the motion designer on the clip, or on the clips picked with
    /// it; nil for songs and clips that play backwards.
    var onMotionDesign: (() -> Void)?
    var onMaskDesign: (() -> Void)?
    /// Keeps the frame of this clip at the playhead as a still; nil for
    /// clips without frames of their own.
    var onAddFreezeFrame: (() -> Void)?
    /// The designers that have an effect of the clip's to open on, and
    /// opening one.
    var effectDesigners: [EffectDesignerKind] = []
    var onDesignEffect: (EffectDesignerKind) -> Void = { _ in }
    /// Opens the Transition Designer on the transition at an end of the
    /// clip, or for nil the one there is.
    var onDesignTransition: (TransitionEdge?) -> Void = { _ in }
    /// Opens it on the transition where the pointer was as the clip's menu
    /// opened, or the nearest to that.
    var onDesignTransitionAtPointer: () -> Void = {}
    /// Gives the timeline the clip's frame size, frame rate and colour
    /// space; nil for clips without pictures of their own.
    var onConformTimeline: (() -> Void)?
    /// Other… in the Color menu: the Mac's color picker, recoloring the
    /// clip and those picked with it (`BarColorPanel`).
    var onPickColor: () -> Void = {}
    /// Sets what an animated picture plays past its end, on the clip and
    /// those picked with it.
    var onSetAfterItsEnd: (AfterItsEnd) -> Void = { _ in }
    /// Reimport as Video, for a still of an animated picture: the item's
    /// title, nil for any other file, and what it does.
    var reimportTitle: (MediaClip) -> String? = { _ in nil }
    var onReimportAsVideo: (UUID) -> Void = { _ in }
    /// The clip after the Retime tool drags an edge to a timeline time
    /// (`EditingProject.resolvedRetime`).
    var resolveRetime: (ClipEdge, CMTime) -> TimelineClip? = { _, _ in nil }
    /// Retimes the clip by moving an edge to a timeline time.
    var onRetime: (ClipEdge, CMTime) -> Bool = { _, _ in false }
    /// The clip after the Loop tool drags an edge to a timeline time
    /// (`EditingProject.resolvedLoopEdge`).
    var resolveLoop: (ClipEdge, CMTime) -> TimelineClip? = { _, _ in nil }
    /// Repeats the clip more or fewer times, by moving an edge to a
    /// timeline time.
    var onLoop: (ClipEdge, CMTime) -> Bool = { _, _ in false }
    /// The clip after the Loop tool drags a loop point, counted from 1, to
    /// a timeline time (`EditingProject.resolvedLoopPoint`).
    var resolveLoopPoint: (Int, CMTime) -> IterationEdit? = { _, _ in nil }
    /// Gives every iteration of a looped clip a length.
    var onSetIteration: (CMTime) -> Bool = { _ in false }
    /// A looped clip after the Arrow drags an edge to a timeline time, and
    /// the iteration it breaks off, given that one's ID
    /// (`EditingProject.resolvedLoopTrim`).
    var resolveLoopTrim: (ClipEdge, CMTime, UUID) -> LoopTrim? = { _, _, _ in nil }
    /// Makes every iteration of a looped clip, and of the looped clips
    /// picked with it, a clip.
    var onBreakApartLoop: () -> Void = {}
    /// Leaves one iteration of the same clips.
    var onRemoveLoop: () -> Void = {}
    /// Where an iteration of this clip would end near a timeline time, if
    /// snapping is on: what a Loop drag snaps to besides `snapTime`.
    var snapIteration: (CMTime) -> CMTime? = { _ in nil }
    /// Why the clip can't have what a tool's drag does; nil when it can.
    var refusal: (ClipToolEdit) -> String? = { _ in nil }
    /// What an edit of the Trim tool's by a time comes to
    /// (`EditingProject.resolvedTrimEdit`).
    var resolveTrimEdit: (TrimEdit, CMTime) -> TrimEditResult? = { _, _ in nil }
    /// Makes one.
    var onTrimEdit: (TrimEdit, CMTime) -> Bool = { _, _ in false }
    /// Hears what one comes to as it is dragged, for the row to draw the
    /// clips beside and after this one, and nil when it is dropped.
    var onTrimEditDraft: (TrimEdit, TrimEditResult?) -> Void = { _, _ in }
    /// Why the clip can't have one; nil when it can.
    var trimEditRefusal: (TrimEdit) -> String? = { _ in nil }
    /// A click with the Trim tool on an edge or a cut: picks it, for the
    /// keys to move.
    var onPickEditPoint: (TrimEdit) -> Void = { _ in }
    /// What the flags of the clip's markers do.
    var markers = MarkerActions()
    /// The clip beside this one whose facing edge shares the trim handle
    /// at an edge (`EdgeDragRelay.adjoining`); nil for none.
    var adjoiningClip: (ClipEdge) -> UUID? = { _ in nil }
    /// Where the block hands an edge drag to the clip beside it, and takes
    /// one handed to it; nil where blocks aren't on a row together.
    var edgeRelay: EdgeDragRelay?

    /// Which of the optional actions are there. They change what the block
    /// draws and offers (its menu, its music point, its VoiceOver actions),
    /// so `ClipBlockView.==` compares this along with the model.
    struct Offered: Equatable {
        var openNested: Bool
        var beatMatch: Bool
        var removeBeats: Bool
        var attachToMusic: Bool
        var setMusicPoint: Bool
        var motionDesign: Bool
        var conformTimeline: Bool
        var addFreezeFrame: Bool
    }

    var offered: Offered {
        Offered(
            openNested: onOpenNested != nil, beatMatch: onBeatMatch != nil, removeBeats: onRemoveBeats != nil,
            attachToMusic: onAttachToMusic != nil, setMusicPoint: onSetMusicPoint != nil,
            motionDesign: onMotionDesign != nil, conformTimeline: onConformTimeline != nil,
            addFreezeFrame: onAddFreezeFrame != nil
        )
    }
}

/// A clip block's handlers in a box that stays the same for the clip's
/// life in its row: the row puts in it how to make them each time it is
/// drawn, and the block reads them from it when a gesture or menu item
/// runs, so a block that wasn't drawn again still acts with what the row
/// last saw. Writing it doesn't redraw anything.
///
/// They are made when first read, not as the row is drawn: each of their
/// closures holds a copy of the row, and making and letting go of them for
/// every clip was a sixth of an arrow key's nudge on a layer of hundreds
/// (F187 in docs/code-review-notes.md), when only the clip under the
/// pointer ever runs any.
@MainActor
final class LiveClipHandlers {
    /// Which optional actions the handlers have, known without making them.
    private(set) var offered: ClipBlockHandlers.Offered
    private var make: () -> ClipBlockHandlers
    private var made: ClipBlockHandlers?

    init(offering offered: ClipBlockHandlers.Offered, _ make: @escaping () -> ClipBlockHandlers) {
        self.offered = offered
        self.make = make
    }

    var current: ClipBlockHandlers {
        if let made { return made }
        let handlers = make()
        assert(handlers.offered == offered, "The row says it offers other actions than its handlers have")
        made = handlers
        return handlers
    }

    func replace(offering offered: ClipBlockHandlers.Offered, _ make: @escaping () -> ClipBlockHandlers) {
        self.offered = offered
        self.make = make
        made = nil
    }
}

/// A row's `LiveClipHandlers`, by clip.
@MainActor
final class LiveClipHandlerStore {
    private var boxes: [UUID: LiveClipHandlers] = [:]

    /// The clip's box, making its handlers with `make` from now on.
    func box(
        for clipID: UUID, offering offered: ClipBlockHandlers.Offered, _ make: @escaping () -> ClipBlockHandlers
    ) -> LiveClipHandlers {
        if let box = boxes[clipID] {
            box.replace(offering: offered, make)
            return box
        }
        let box = LiveClipHandlers(offering: offered, make)
        boxes[clipID] = box
        return box
    }

    /// Lets go of the boxes of clips no longer on the row.
    func keep(only clipIDs: Set<UUID>) {
        boxes = boxes.filter { clipIDs.contains($0.key) }
    }
}
