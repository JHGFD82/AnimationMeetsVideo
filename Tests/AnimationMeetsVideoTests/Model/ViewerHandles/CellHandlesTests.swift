import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The cell's handles and those of the Offset and Contents
/// (docs/pattern-designer.md, "Handles and keys").
struct CellHandlesTests {
    private static let frame = CGSize(width: 1000, height: 600)
    private static let sized: [ControlKind: [Double]] = [
        .cellSize: [300, 200], .cellSide: [240], .cellStagger: [25], .cellLean: [20], .cellPoint: [30], .cellCenter: [12, -8],
    ]

    private func context(_ layout: PatternLayout, _ values: [ControlKind: [Double]] = sized, _ change: (inout Effect) -> Void = { _ in }) -> HandleContext {
        var timeline = EditingProject.empty.timelines[0]
        timeline.frameSize = Self.frame
        var setup = PatternSetup(layout: layout)
        for (kind, numbers) in values { setup.cell.setNumbers(kind, numbers, at: .zero) }
        change(&setup.cell)
        timeline.pattern = setup
        return HandleContext(clip: timeline.cellClip!, sourceTime: .zero, frameSize: Self.frame, pictureRect: CGRect(origin: .zero, size: Self.frame))
    }

    private func cell(_ clip: TimelineClip, _ layout: PatternLayout) -> PatternCell { ResolvedPattern(layout: layout, cell: clip.effects[0], at: .zero).cell }

    private func dragged(_ handle: ViewerHandle, by delta: CGVector, _ set: some ViewerHandleSet, _ context: HandleContext, _ change: (inout HandleDrag) -> Void = { _ in }) -> HandleContext {
        var drag = HandleDrag(handle: handle.id, start: handle.place)
        drag.move(to: handle.place + delta, about: set.pivot(of: handle.id, context), holdingWithin: 0)
        change(&drag)
        var after = context
        if let edit = set.edit(drag, context) { after.clip = edit.applied(to: context.clip) }
        return after
    }

    // MARK: The cell

    /// Wherever a corner or a side can go, it stays under the pointer.
    @Test(arguments: PatternLayout.allCases) func aHandleStaysUnderThePointer(_ layout: PatternLayout) throws {
        let set = CellHandles(layout: layout), context = context(layout)
        let handles = set.handles(context).filter { $0.glyph == .square }
        #expect(handles.count >= PatternGeometry(layout, cell(context.clip, layout)).corners.count)
        for handle in handles {
            let after = dragged(handle, by: CGVector(dx: 17, dy: 11), set, context) { $0.exact = true }
            let there = try #require(set.handles(after).first { $0.id == handle.id })
            let moved = there.place - handle.place
            guard moved.length > 1e-9 else { Issue.record("\(handle.id) stood still"); continue }
            // As near the pointer as the line it can go along comes.
            let off = CGVector(dx: 17 - moved.dx, dy: 11 - moved.dy)
            let isCorner = handle.name.contains("Corner")
            if isCorner, !layout.hasSize, off.length > 1e-3 {
                #expect(abs(off.dx * moved.dx + off.dy * moved.dy) < 1e-3, "\(handle.id)")
            } else if isCorner {
                #expect(abs(off.dx * moved.dx + off.dy * moved.dy) < 0.1 * moved.length, "\(handle.id)")
            }
        }
    }

    @Test func cornersSidesAndShift() throws {
        let set = CellHandles(layout: .grid), context = context(.grid, [.cellSize: [300, 200]])
        let handles = set.handles(context)
        func handle(_ part: CellHandles.Part) throws -> ViewerHandle { try #require(handles.first { $0.id == part.handle }) }
        // Corners go round from the top left; sized from the middle.
        #expect(try handle(.corner(2)).place == CGPoint(x: 650, y: 400))
        #expect(cell(dragged(try handle(.corner(2)), by: CGVector(dx: 10.2, dy: 5), set, context).clip, .grid).width == 320)
        #expect(cell(dragged(try handle(.corner(2)), by: CGVector(dx: 10.2, dy: 5), set, context).clip, .grid).height == 210)
        #expect(cell(dragged(try handle(.side(1)), by: CGVector(dx: -10, dy: 50), set, context).clip, .grid).width == 280)
        #expect(cell(dragged(try handle(.side(0)), by: CGVector(dx: 30, dy: -10), set, context).clip, .grid).height == 220)
        let kept = cell(dragged(try handle(.corner(2)), by: CGVector(dx: 30, dy: 0), set, context) { $0.shift = true }.clip, .grid)
        #expect(kept.width > 300 && abs(kept.width / kept.height - 1.5) < 1e-3)
        // Sized from its Center already, so Option neither slows it nor
        // does anything else.
        let same = cell(dragged(try handle(.corner(2)), by: CGVector(dx: 11, dy: 0), set, context) {
            $0.hold(option: true, for: set.optionUse(of: $0.handle, context))
        }.clip, .grid)
        #expect(same.width == 322 && same.height == 200)
        // The inside moves the Center.
        #expect(set.area(at: CGPoint(x: 500, y: 300), context) == .move && set.area(at: CGPoint(x: 100, y: 300), context) == nil)
        var drag = HandleDrag(handle: .move, start: CGPoint(x: 500, y: 300), shift: true)
        drag.move(to: CGPoint(x: 540, y: 310), about: nil, holdingWithin: 0)
        #expect(set.edit(drag, context)?.readout == "40, 0")
    }

    @Test func staggerAndLeanFollowAndRound() throws {
        for axis in PatternCell.StaggerAxis.allCases {
            let set = CellHandles(layout: .grid), context = context(.grid) { effect in effect.changeControl(.cellStaggerAxis) { $0.choice = axis.rawValue } }
            for part in [CellHandles.Part.stagger, .lean] {
                let handle = try #require(set.handles(context).first { $0.id == part.handle })
                let delta = part == .stagger && axis == .columns ? CGVector(dx: 0, dy: 20) : CGVector(dx: 30, dy: 0)
                let there = try #require(set.handles(dragged(handle, by: delta, set, context)).first { $0.id == part.handle })
                let along = part == .stagger && axis == .columns ? there.place.y - handle.place.y - 20 : there.place.x - handle.place.x - 30
                #expect(abs(along) < 3, "\(part) \(axis)")
                let round = cell(dragged(handle, by: delta, set, context) { $0.shift = true }.clip, .grid)
                #expect(part == .stagger ? [0, 0.25, 0.5].contains(round.stagger) : [15, 30, 45].contains(round.lean))
            }
        }
        // Only where the layout leaves them free.
        #expect(!CellHandles(layout: .pinwheel).handles(context(.pinwheel)).contains { $0.glyph == .diamond })
    }

    @Test func arrowsAndReset() throws {
        let set = CellHandles(layout: .grid), context = context(.grid)
        let corner = CellHandles.Part.corner(0).handle
        func after(_ handle: HandleID, _ direction: NudgeDirection, _ step: NudgeStep) throws -> ResolvedPattern {
            let edit = try #require(set.nudge(handle, direction, step: step, context))
            return ResolvedPattern(layout: .grid, cell: edit.applied(to: context.clip).effects[0], at: .zero)
        }
        #expect(try after(corner, .right, .normal).cell.width == 301 && after(corner, .up, .large).cell.height == 210)
        #expect(try after(corner, .left, .fine).cell.width == 299.9)
        #expect(try after(.move, .up, .normal).center == CGPoint(x: 12, y: -9))
        #expect(try abs(after(CellHandles.Part.lean.handle, .right, .large).cell.lean - 35) < 1e-9)
        #expect(set.reset(CellHandles.Part.lean.handle, context)?.readout == HandleFormat.degrees(0))
        #expect(set.keyTargets(context).map(\.name) == ["Center", "Cell Size", "Stagger", "Lean"])
        let size = CellHandles(layout: .pinwheel), square = self.context(.pinwheel)
        #expect(size.nudge(corner, .up, step: .normal, square).map { cell($0.applied(to: square.clip), .pinwheel).size } == 241)
        #expect(size.nudge(corner, .right, step: .normal, square).map { cell($0.applied(to: square.clip), .pinwheel).size } == 241)
    }

    /// Follow Art has the last word on the size, and shows the one it gives.
    @Test func aFollowingCellIsntResized() throws {
        let set = CellHandles(layout: .grid, followed: PatternCell(width: 80, height: 60))
        let context = context(.grid) { effect in effect.changeControl(.cellFollowsArt) { $0.choice = OnOff.on.rawValue } }
        let corner = try #require(set.handles(context).first { $0.glyph == .square })
        #expect(!corner.isEnabled && set.reading(context)?.pattern.cell.width == 80)
        #expect(dragged(corner, by: CGVector(dx: 40, dy: 0), set, context).clip == context.clip)
        #expect(set.keyTargets(context).map(\.name) == ["Center", "Stagger", "Lean"])
    }

    @Test func aKeyframedCellGetsAKeyframe() throws {
        let set = CellHandles(layout: .grid)
        var context = context(.grid) { effect in
            effect.changeControl(.cellSize) { control in
                let value = ComponentValue(values: [300, 200])
                control.number = AnimatedValue(value, keyframes: [Keyframe(time: .zero, value: value)])
            }
        }
        context.sourceTime = CMTime(value: 1, timescale: 1)
        let side = try #require(set.handles(context).first { $0.id == CellHandles.Part.side(1).handle })
        let number = dragged(side, by: CGVector(dx: 10, dy: 0), set, context).clip.effects[0].control(.cellSize)?.number
        #expect(number?.keyframes.count == 2 && number?.value(at: .zero).values == [300, 200])
    }

    // MARK: Offset and Contents

    private static let moved: [ControlKind: [Double]] = [
        .cellSize: [300, 200], .cellStagger: [50], .offsetPosition: [30, 20], .offsetScale: [150, 80], .offsetRotation: [25],
    ]

    @Test func theOffsetFollowsThePointer() throws {
        let context = context(.grid, Self.moved)
        let set = PatternMoveHandles.offset(ResolvedPattern(layout: .grid, cell: context.clip.effects[0], at: .zero))
        let before = set.handles(context), corner = try #require(before.first { $0.id == .scale(.bottomRight) })
        // Inside: the whole box.
        let inside = dragged(ViewerHandle(id: .move, place: CGPoint(x: 530, y: 320), glyph: .none, cursor: .move, name: "", value: ""), by: CGVector(dx: 21, dy: -9), set, context)
        let there = try #require(set.handles(inside).first { $0.id == corner.id })
        #expect(abs(there.place.x - corner.place.x - 21) < 1e-6 && abs(there.place.y - corner.place.y + 9) < 1e-6)
        // A corner in proportion, then free.
        let grown = dragged(corner, by: (corner.place - CGPoint(x: 530, y: 320)) * 0.5, set, context).clip.effects[0]
        #expect(grown.control(.offsetScale)?.number.value(at: .zero).values == [225, 120])
        let free = dragged(corner, by: CGVector(dx: 20, dy: 10), set, context) { $0.shift = true }
        let freed = try #require(set.handles(free).first { $0.id == corner.id })
        #expect((freed.place - (corner.place + CGVector(dx: 20, dy: 10))).length < 0.3)
        // Round the middle.
        let ring = try #require(before.first { $0.id == .rotate(.bottomRight) })
        var drag = HandleDrag(handle: ring.id, start: CGPoint(x: 630, y: 320))
        drag.move(to: CGPoint(x: 530, y: 420), about: set.pivot(of: ring.id, context), holdingWithin: 1)
        #expect(set.edit(drag, context)?.readout == HandleFormat.degrees(115))
        drag.shift = true
        drag.move(to: CGPoint(x: 529, y: 420), about: set.pivot(of: ring.id, context), holdingWithin: 1)
        #expect(set.edit(drag, context)?.readout == HandleFormat.degrees(120))
        #expect(set.nudge(.rotate(.topRight), .right, step: .large, context)?.readout == HandleFormat.degrees(40))
        #expect(set.reset(.scale(.topLeft), context)?.readout == "100%")
    }

    /// Shift keeps a move to an axis or a stride, whichever is nearer.
    @Test func shiftKeepsToAStride() {
        let directions = [CGVector(dx: 1, dy: 0), CGVector(dx: 0, dy: 1), CGVector(dx: 150, dy: 200)]
        let along = PatternMoveHandles.along(CGVector(dx: 30, dy: 41), directions)
        #expect(abs(along.dx / along.dy - 0.75) < 1e-9 && along.length > 50)
        #expect(PatternMoveHandles.along(CGVector(dx: 30, dy: 2), directions) == CGVector(dx: 30, dy: 0))
    }

    /// Contents in strides go as far as the pointer too, and are dashed.
    @Test func contentsInStrides() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID, frame = project.timelines[0].frameSize
        let pattern = project.addPattern(name: "Pattern", like: project.timelines[0])
        project.updateTimeline(pattern) { $0.frameSize = CGSize(width: frame.width / 2, height: frame.height / 2) }
        project.editPattern(pattern) { $0.cell.setNumbers(.cellSize, [200, 100], at: .zero) }
        project.updateTimeline(pattern) { timeline in
            var clip = TimelineClip(source: .graphic, startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 2, timescale: 1), streams: .video)
            clip.effects = [Effect(kind: .solid)]
            timeline.layers = [TimelineLayer(kind: .video, clips: [clip])]
        }
        _ = project.addPieces([.timeline(pattern, from: .zero, to: CMTime(value: 2, timescale: 1))], intoTimeline: main)
        let timeline = try #require(project.timeline(id: main))
        let layer = try #require(timeline.layers.first { !$0.clips.isEmpty })
        var clip = layer.clips[0]
        let placement = try #require(clip.patternPlacement)
        let index = try #require(clip.effects.index(of: placement.id))
        clip.effects[index].changeControl(.contentsUnits) { $0.choice = ContentsUnits.strides.rawValue }
        let sets = ViewerHandleSets.active(for: clip, on: layer, in: project, selectedEffectID: placement.id, at: .zero)
        let set = try #require(sets.first as? PatternMoveHandles)
        #expect(sets.count == 1)
        let context = HandleContext(clip: clip, sourceTime: clip.trimStart, frameSize: frame, pictureRect: CGRect(origin: .zero, size: frame))
        #expect(set.outlines(context).map(\.style) == [.guide])
        // Twice its size, fitted: one stride is 400 pixels.
        let middle = ViewerHandle(id: .move, place: context.center, glyph: .none, cursor: .move, name: "", value: "")
        let after = dragged(middle, by: CGVector(dx: 600, dy: 100), set, context).clip.effects[index]
        #expect(after.control(.contentsPosition)?.number.value(at: .zero).values == [1.5, 0.5])
        #expect(ViewerHandleSets.active(for: clip, on: layer, in: project, selectedEffectID: nil).first is TransformHandles)
    }

    /// The handles are where the drawing has the cell, scaled and turned
    /// Contents in strides included.
    @Test(arguments: [ContentsUnits.pixels, .strides], ColoringCount.allCases)
    func contentsHandlesAreWhereTheyAreDrawn(_ units: ContentsUnits, count: ColoringCount) throws {
        var cell = context(.grid, [.cellSize: [300, 200]]).clip.effects[0]
        cell.changeControl(.colorings) { $0.choice = count.rawValue }
        let pattern = ResolvedPattern(layout: .grid, cell: cell, at: .zero)
        let set = PatternMoveHandles.contents(pattern, fit: 1), strides = pattern.coloredStrides
        var contents = Effect(kind: .patternClip)
        contents.changeControl(.contentsUnits) { $0.choice = units.rawValue }
        contents.setNumbers(.contentsPosition, units == .strides ? [1.5, -0.5] : [120, -40], at: .zero)
        contents.setNumbers(.contentsScale, [50, 80], at: .zero)
        contents.setNumbers(.contentsRotation, [30], at: .zero)
        var here = context(.grid, [:])
        here.clip.effects = [contents]
        func isTrue(_ context: HandleContext) throws {
            let drawn = CGPoint.zero.applying(ResolvedPlacement(context.clip.effects[0], at: .zero).matrix(strides: strides))
            let pivot = try #require(set.handles(context).first { $0.id == .anchor })
            #expect((pivot.place - (drawn + CGVector(dx: context.center.x, dy: context.center.y))).length < 1e-6)
        }
        try isTrue(here)
        // And follow the pointer.
        let middle = try #require(set.handles(here).first { $0.id == .anchor }).place
        let after = dragged(ViewerHandle(id: .move, place: middle, glyph: .none, cursor: .move, name: "", value: ""), by: CGVector(dx: 40, dy: 25), set, here)
        try isTrue(after)
        let moved = try #require(set.handles(after).first { $0.id == .anchor }).place
        #expect((moved - (middle + CGVector(dx: 40, dy: 25))).length < 0.2)
    }

    /// A drag that ends near a whole stride lands on it, exactly, however
    /// the pattern is scaled and turned; Shift and Command keep it from it.
    @Test(arguments: [[:], moved]) func theOffsetCatchesOnAStride(_ values: [ControlKind: [Double]]) throws {
        var values = values
        values[.cellSize] = [300, 200]
        values[.offsetPosition] = [0, 0]
        let context = context(.grid, values), pattern = ResolvedPattern(layout: .grid, cell: context.clip.effects[0], at: .zero)
        let set = PatternMoveHandles.offset(pattern)
        let slide = CGPoint(x: pattern.geometry.strides.0.dx, y: pattern.geometry.strides.0.dy).applying(pattern.offset) - CGPoint.zero.applying(pattern.offset)
        var snap = SnapDrag(targets: set.snapTargets(.move, context), reach: 8)
        func position(_ drag: HandleDrag) -> [Double]? {
            snap.edit(drag, context, by: set).edit?.applied(to: context.clip).effects[0].control(.offsetPosition)?.values(at: .zero)
        }
        var drag = HandleDrag(handle: .move, start: context.center)
        drag.now = context.center + slide + CGVector(dx: 3.4, dy: -2.2)
        let landed = try #require(position(drag))
        #expect(abs(landed[0] - Double(slide.dx)) < 1e-5 && abs(landed[1] - Double(slide.dy)) < 1e-5)
        #expect(snap.edit(drag, context, by: set).marks.map(\.name) == ["A Whole Stride"])
        snap.setCommand(true)
        let free = try #require(position(drag))
        #expect(abs(free[0] - Double(slide.dx) - 3.4) <= 0.51)
        snap.setCommand(false)
        drag.now = context.center + slide * 0.5
        #expect(snap.edit(drag, context, by: set).marks.isEmpty)
        // Home again.
        drag.now = context.center + CGVector(dx: 4, dy: 4)
        #expect(snap.edit(drag, context, by: set).marks.map(\.name) == ["Home Position"])
    }

    /// Whole strides that change the colors are left out of its snaps.
    @Test func theOffsetCatchesOnlyWhereTheColorsAgree() {
        var context = context(.grid, [.cellSize: [300, 200]])
        for (count, places) in [(ColoringCount.one, 169), (.two, 85)] {
            context.clip.effects[0].changeControl(.colorings) { $0.choice = count.rawValue }
            let set = PatternMoveHandles.offset(ResolvedPattern(layout: .grid, cell: context.clip.effects[0], at: .zero))
            #expect(set.snapTargets(.move, context).count == places)
        }
    }

    /// Cells small on screen would leave a drag nowhere to go but from one
    /// stride to the next.
    @Test func smallCellsHaveOnlyTheirHome() {
        let context = context(.grid, [.cellSize: [30, 30]])
        let set = PatternMoveHandles.offset(ResolvedPattern(layout: .grid, cell: context.clip.effects[0], at: .zero))
        #expect(set.snapTargets(.move, context).map(\.name) == ["Home Position"])
        #expect(set.snapTargets(.scale(.topLeft), context).isEmpty)
    }
}
