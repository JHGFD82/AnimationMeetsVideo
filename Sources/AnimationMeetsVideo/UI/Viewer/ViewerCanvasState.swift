import CoreGraphics
import CoreMedia
import Foundation
import Observation
import SwiftUI

/// What the viewer's canvases keep besides the project (see
/// docs/viewer-handles.md, "State"): the tool, what the arrow keys change,
/// and the drag in progress, which the handles are drawn from while the
/// project holds the drag to one side. The editor owns it and hands it to
/// its surface's viewer and to the synced external display, so a drag on
/// one display is drawn on both.
@MainActor
@Observable
final class ViewerCanvasState {
    var tool = ViewerTool.arrow
    /// What the pen keeps between presses: Shape or Mask, the path it
    /// works on, and what its draw added (see docs/pen-tool.md).
    var pen = PenState()
    /// Whether the pen shows where a path's points go from the keyframe
    /// before (Show Matches), and the points paired by hand there, which
    /// pairing another leaves be.
    var showsMatches = false
    @ObservationIgnored var matchPins: (effectID: UUID, time: CMTime, points: Set<UUID>)?
    /// A press of the pen is under way, which goes on as a pinch or a
    /// scroll moves the picture under it.
    var isPenPressed = false
    /// A stroke of the brush is under way, which a pinch or a scroll
    /// leaves alone, as it does a handle's drag.
    var isBrushPressed = false
    /// What the Trace tool has found, and whether a press of it is under
    /// way, which goes on as the picture moves, as the pen's does.
    let trace = TraceModel()
    /// The ProRes copies as they are now, which pictures measured or traced
    /// here are read from.
    @ObservationIgnored var copies: () -> ViewerCopyIndex? = { nil } {
        didSet { trace.copies = copies }
    }
    var isTracePressed = false
    /// Snap Mask to Lines asked for by a tool's options, for the canvas to
    /// do (`LineSnapRequests`).
    var snapRequest: LineSnapModel.Extent?
    /// How a mask drawn (Trace, Marquee, Lasso, the pen) joins the one
    /// picked, set beside the tools: nil replaces its shape. Shift and
    /// Option as a drag begins say otherwise for that one.
    var maskJoin: MaskCombining? {
        didSet { if pen.join != maskJoin ?? .add { pen.join = maskJoin ?? .add } }
    }
    var marquee = TraceTool.Marquee.Shape.rectangle
    /// A drag of Marquee or Lasso is under way, which a pinch or a scroll
    /// leaves alone too.
    var isMaskPressed = false
    /// What the Shape tool draws, one of `ShapeDrawing.kinds`.
    var drawnShape = EffectKind.rectangle
    /// The same for a drag of the Shape tool.
    var isShapePressed = false
    /// A press of any tool, or a drag of a handle, is under way. Not by its
    /// flag alone: one left up by a press that never ended would keep
    /// scrolling and pinching off for good.
    var isPressed: Bool {
        (drag != nil || isPenPressed || isBrushPressed || isTracePressed || isMaskPressed || isShapePressed) && isButtonDown()
    }
    /// Whether the picture stays where it is for such a press: for all but
    /// the pen's and Trace's, which follow it (`PenOverlay.pictureMoved`).
    var holdsPicture: Bool { (drag != nil || isBrushPressed || isMaskPressed || isShapePressed) && isButtonDown() }
    /// Whether the mouse's button is down, which a test says for itself.
    @ObservationIgnored var isButtonDown: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }
    /// What the brush's strokes do, picked with the ⊕ and ⊖ under the
    /// viewer: add to the subject unless told otherwise.
    var brushMode = SubjectBrush.Mode.add
    /// Option is held in the viewer's window, which turns the brush the
    /// other way for as long as it is (`brushPaints`).
    var isBrushFlipped = false
    /// A color is being picked from the picture, whatever the tool: the
    /// next click takes it (`ColorPickOverlay`).
    var colorPick: ColorPick?
    /// A point on the picture a designer has a handle for, whatever the
    /// tool (`PointHandleOverlay`): a transition's center.
    var pointHandle: PointHandle?
    /// Space is held over the picture: the canvas is a hand, which drags
    /// the picture in the well, whatever the tool (`ViewerCanvas`).
    var isHandHeld = false

    /// What a stroke started now does: the mode picked, the other way
    /// while Option is held.
    var brushPaints: SubjectBrush.Mode { isBrushFlipped ? brushMode.flipped : brushMode }
    /// A drawn path's clip, selected in the timeline: the one place the
    /// viewer changes the selection, to what it has just made. Set by the
    /// surface that owns the selection while it is shown.
    var select: ((TimelineSelection) -> Void)?
    /// What the arrows change while the canvas has the keys (Tab): one of
    /// the handle sets' `keyTargets`, by its handle; the first when this
    /// isn't among them.
    var picked: HandleID = .move
    /// A path's points picked together (⌘-click with the arrow, ⌘A with
    /// the pen), which a drag of one of them and the arrows move as one.
    /// `picked` names the one whose tangents show.
    var pointSelection: PathPointSelection?
    /// The shapes picked together in the Shape Designer, in its list or on
    /// the picture; the effects panel's pick is one of them.
    var shapePicks = BrowserSelection<UUID>()
    var drag: Drag?
    /// What a drag that isn't a handle's has caught on: the pen's point, a
    /// guide. A handle's are in `drag`.
    var snapMarks: [SnapMark] = []
    /// Footage's and stills' sizes as shown, read from their files.
    var pictureSizes: [ShownPicture: CGSize] = [:]
    /// The cell of the pattern whose clip's Contents are picked, where it
    /// follows its art.
    let contentsGauge = PatternGauge()
    /// Media whose size was looked for and couldn't be read (no file, no
    /// picture).
    var unmeasurable: Set<ShownPicture> = []
    /// A guide the View menu made, which takes the keys once it is drawn.
    var newGuideID: UUID?
    /// The editor surface's parked playhead and effects panel, which a
    /// canvas outside the surface (the external display's) shows the
    /// handles at and picks the Transform by. Set by the surface while it
    /// is shown.
    private(set) var playhead: PlayheadState?
    private(set) var effects: EffectsPanelState?
    /// Where what is drawn goes in the timeline.
    @ObservationIgnored var newObjects: NewObjects?

    /// Where the main viewer's picture is, in its window.
    var pictureFrame = CGRect.null
    /// The external display shows the picture too.
    var isOnExternalDisplay = false
    /// Where to look for what a designer makes, left lit while the rest of
    /// the editor is dimmed; none with the picture on the external display,
    /// where it is seen better.
    var previewFrame: CGRect { isOnExternalDisplay ? .null : pictureFrame }

    /// What the surface's designers have its viewer do, which another
    /// canvas of its timeline does as well.
    var designing = ViewerDesigning() {
        didSet { if designing != oldValue { designingChanged(from: oldValue) } }
    }
    /// How a mask drawn joined the one picked, and what the pen made,
    /// before the Mask Designer opened.
    @ObservationIgnored private var beforeMaskDesigner: (join: MaskCombining?, pen: PenState.Mode)?
    /// The path of the Mask Designer's mask that the next outline traced or
    /// lassoed is the shape of, on the frame at `time` (Redraw). Not a
    /// marquee, which can't keep the path's other shapes.
    var redrawing: Redrawing?
    /// Whether the tool picked can redraw a path.
    var toolRedraws: Bool { tool == .trace || tool == .lasso }

    struct Redrawing: Equatable {
        var effectID: UUID
        var time: CMTime
    }

    /// The pen and Trace draw over many clicks, between which a hand rests on
    /// Space for the hand that moves the picture: while either is picked
    /// Space never plays the timeline, only stops it.
    var keepsSpaceFromPlaying: Bool { tool == .pen || tool == .trace }

    /// Whether `tool` does anything now. With the Mask Designer open, only
    /// those that make a part of its mask or change one do: the brush is
    /// for a Subject Mask, with one picked.
    func offers(_ tool: ViewerTool) -> Bool {
        guard designing.mask != nil else { return true }
        return switch tool {
        case .arrow, .pen, .trace, .marquee, .lasso: true
        case .brush: designing.brushesMask
        case .shape, .tape: false
        }
    }

    /// In the Mask Designer the pen draws masks, and a shape drawn is a new
    /// part unless told otherwise, not one that takes the place of the last.
    /// Closed, they are as they were.
    private func designingChanged(from old: ViewerDesigning) {
        if designing.mask != nil, old.mask == nil {
            beforeMaskDesigner = (maskJoin, pen.mode)
            maskJoin = .add
            pen.mode = .mask
        } else if designing.mask == nil, old.mask != nil {
            if let before = beforeMaskDesigner {
                maskJoin = before.join
                pen.mode = before.pen
            }
            beforeMaskDesigner = nil
            redrawing = nil
            returnToArrow()
        }
        if !offers(tool) { tool = .arrow }
    }

    /// The surface showing `playhead` and `effects` is the one other
    /// canvases follow; `select` selects a clip in its timeline.
    func follow(playhead: PlayheadState, effects: EffectsPanelState, select: ((TimelineSelection) -> Void)? = nil) {
        if self.playhead !== playhead { self.playhead = playhead }
        if self.effects !== effects { self.effects = effects }
        if let select { self.select = select }
    }

    /// Picks the pen to draw or edit the path of `effectID` (a Path or a
    /// Path Mask) on `clipID`: a draw under way on another path ends, so
    /// the pen works on this one, the one selected in the effects panel.
    func drawWithPen(_ effectID: UUID, kind: EffectKind, onClip clipID: UUID) {
        pick(.pen, mode: kind == .pathMask || kind == .subjectMask ? .mask : .shape)
        if pen.target?.effectID != effectID {
            pen.target = PenTarget(clipID: clipID, effectID: effectID)
            pen.ended = true
            pen.added = nil
        }
    }

    /// Picks the brush to paint the fixes of the Subject Mask selected. In
    /// the Mask Designer its matte shows over the picture from then on, so
    /// what is painted is seen.
    func paintWithBrush() {
        pick(.brush)
        if tool == .brush, designing.brushesMask { designing.design?.view = .overlay }
    }

    /// Reads the sizes of those of `pictures` not looked for yet.
    func measure(_ pictures: some Sequence<ShownPicture>, in project: EditingProject) async {
        for picture in pictures where pictureSizes[picture] == nil && !unmeasurable.contains(picture) {
            guard let media = project.mediaClip(id: picture.mediaID) else {
                unmeasurable.insert(picture)
                continue
            }
            if let size = await MediaFile.pictureSize(of: media, page: picture.page) {
                pictureSizes[picture] = size
            } else if Task.isCancelled {
                return
            } else {
                unmeasurable.insert(picture)
            }
        }
    }

    /// The points picked together on the path of `effectID`, while it still
    /// has `count` points; none otherwise, since the indices would name
    /// other points.
    func pickedPoints(of effectID: UUID, count: Int) -> Set<Int> {
        guard let selection = pointSelection, selection.effectID == effectID, selection.count == count else { return [] }
        return selection.points
    }

    /// Picks `points` of the path of `effectID`, which has `count`; one
    /// point or none clears the selection, `picked` saying the one.
    func pickPoints(_ points: Set<Int>, of effectID: UUID, count: Int) {
        let next = points.count > 1 ? PathPointSelection(effectID: effectID, count: count, points: points) : nil
        if pointSelection != next { pointSelection = next }
    }

    /// Picks `tool`, if it does anything now; the pen set to `mode` when
    /// given.
    func pick(_ tool: ViewerTool, mode: PenState.Mode? = nil) {
        guard offers(tool) else { return }
        if self.tool != tool { self.tool = tool }
        if let mode, pen.mode != mode { pen.mode = mode }
    }

    /// Goes back to the arrow, the tool there is unless another is asked
    /// for, once what one was picked for is over. The Tape Scrubber's stays:
    /// it is no way of drawing, and the picture takes the arrow with it.
    func returnToArrow() {
        if tool != .tape { pick(.arrow) }
    }

    /// That surface is gone.
    func stopFollowing(_ playhead: PlayheadState) {
        guard self.playhead === playhead else { return }
        self.playhead = nil
        effects = nil
        designing = ViewerDesigning()
        select = nil
    }

    /// What a color is picked from the picture for.
    struct ColorPick {
        /// What to click.
        var prompt: String
        /// Takes the spot, in fractions of the frame from its top left.
        var take: @MainActor (CGPoint) -> Void
    }

    /// A point a designer has dragged on the picture.
    struct PointHandle {
        /// "Center".
        var name: String
        /// Where it is, in fractions of the frame from its top left; nil
        /// while there is nothing to drag.
        var at: @MainActor () -> CGPoint?
        /// A drag's step, to a place in the same fractions.
        var drag: @MainActor (CGPoint) -> Void
        /// The end of the drag.
        var end: @MainActor () -> Void
        /// Moves it there at once, from the keyboard.
        var set: @MainActor (CGPoint) -> Void
    }

    /// A drag on a handle so far.
    struct Drag {
        var handle: HandleID
        var clipID: UUID
        /// The clip as the drag has made it, which the handles are drawn
        /// from: the project shows the clip from before the drag until it
        /// ends.
        var clip: TimelineClip
        /// The value reached, as the readout says it.
        var readout: String
        /// Where the pointer is, in view points.
        var pointer: CGPoint
        /// What the drag has caught on.
        var marks: [SnapMark] = []
        /// The loupe, while a held press has opened it.
        var loupe: Loupe?
    }

    /// What the loupe shows (see `FineDrag`).
    struct Loupe: Equatable {
        /// The spot the drag has reached, in the frame's pixels, which the
        /// loupe is centered on.
        var center: CGPoint
        /// Whether Option slows it further.
        var isFiner: Bool
        /// Whether Option scales from the middle instead.
        var optionCenters = false
    }
}

/// What the designers open in an editor surface have its viewer do, on every
/// display that shows it.
struct ViewerDesigning: Equatable {
    /// The Mask Designer's mask, while it is open: what a shape drawn on
    /// its clip goes into.
    var mask: PenTool.DesignedMask?
    /// Whether a Subject Mask in it is picked, which the brush paints.
    var brushesMask = false
    /// The Mask Designer's own settings of what the viewer shows.
    var design: MaskDesign?
    /// Whether a designer that works by the handles is open, which shows
    /// them whatever Show Handles says.
    var needsHandles = false
    /// Whether the Shape Designer is open: a click on a shape picks it, a
    /// Shift-click adds it to those picked or takes it out.
    var picksShapes = false
    /// The Pattern Designer, while the timeline is the pattern open in it:
    /// its cell's handles show with no clip selected, and its Offset's over
    /// the finished pattern.
    var pattern: PatternDesignController?

    static func == (a: Self, b: Self) -> Bool {
        a.mask == b.mask && a.brushesMask == b.brushesMask && a.design === b.design && a.needsHandles == b.needsHandles && a.picksShapes == b.picksShapes && a.pattern === b.pattern
    }
}

/// What the viewer's handles are drawn from and edit, given by the editor's
/// surface. Absent in viewers that edit nothing.
struct ViewerHandlesSource {
    var project: Binding<EditingProject>
    var timelineID: UUID
    var selection: TimelineSelection?
    var effectsState: EffectsPanelState
    var playhead: PlayheadState
    var state: ViewerCanvasState
    var designing = ViewerDesigning()

    var designedMask: PenTool.DesignedMask? { designing.mask }
    /// How a mask drawn now joins the one picked: the way set beside the
    /// tools, or in its place after Redraw.
    @MainActor var maskJoin: MaskCombining? {
        guard state.toolRedraws, let redrawing = state.redrawing, redrawing.effectID == effectsState.selectedEffectID, redrawing.time == playhead.time
        else { return state.maskJoin }
        return nil
    }
    var needsHandles: Bool { designing.needsHandles }
    var picksShapes: Bool { designing.picksShapes }
    var design: PatternDesignController? { designing.pattern }

    /// Where the pattern's layout is at `time`, as it is drawn.
    @MainActor func plane(in project: EditingProject, at time: CMTime) -> PatternPlane? {
        project.timeline(id: timelineID)?.patternPlane(at: time, followed: design?.gauge.followedCell(of: timelineID))
    }

    /// What a drag of `handle` can catch on in a pattern beside what it can
    /// anywhere, and the instances its own images are in.
    @MainActor func patternTargets(for handle: HandleID, _ context: HandleContext, at time: CMTime) -> ([SnapFeature], [SnapImage]) {
        let project = project.wrappedValue
        // The Offset's and Contents' drags move the finished pattern.
        guard let design, design.view != .pattern, let plane = plane(in: project, at: time) else { return ([], []) }
        let art = design.gauge.art(of: timelineID, at: time)
        func name(_ id: UUID) -> String? { project.clipName(id, in: timelineID) }
        if context.clip.id == timelineID { return (PatternSnapTargets.art(art, name: name), []) }
        var located: PathHandles.Located?, moving: Set<Int> = []
        if case .vertex(let index)? = PathHandles.Part(handle), let effectID = context.selectedEffectID {
            located = PathHandles.locate(effectID, context)
            let picked = located.map { PathHandles.selected(context, in: $0.path) } ?? []
            moving = picked.contains(index) ? picked : [index]
        }
        return (
            PatternSnapTargets.gather(plane, art: art, dragging: context.clip.id, moving: moving, path: located, name: name), PatternSnapTargets.images(plane)
        )
    }

    /// The same for a point the pen places on a clip's path. The first of a
    /// new one has no clip in the project yet, and catches as any other.
    @MainActor func patternTargets(placingOn clipID: UUID, _ effectID: UUID?, at time: CMTime) -> ([SnapFeature], [SnapImage]) {
        let project = project.wrappedValue
        guard let design, design.view != .pattern, let plane = plane(in: project, at: time), let timeline = project.timeline(id: timelineID)
        else { return ([], []) }
        let context = project.clipAndLayer(clipID, in: timelineID).map { found in
            HandleContext(
                clip: found.clip, sourceTime: found.clip.shownSourceTime(atTimelineTime: time, frame: timeline.frameDuration),
                frameSize: timeline.frameSize, pictureRect: .zero, plane: plane
            )
        }
        return (
            PatternSnapTargets.gather(
                plane, art: design.gauge.art(of: timelineID, at: time), dragging: clipID, moving: [],
                path: context.flatMap { context in effectID.flatMap { PathHandles.locate($0, context) } }
            ) { project.clipName($0, in: timelineID) },
            []
        )
    }
}

/// Points of one path picked together (`ViewerCanvasState.pointSelection`).
struct PathPointSelection: Equatable {
    var effectID: UUID
    /// How many points the path had: a point added or removed shifts the
    /// indices, which then pick nothing.
    var count: Int
    var points: Set<Int>
}
