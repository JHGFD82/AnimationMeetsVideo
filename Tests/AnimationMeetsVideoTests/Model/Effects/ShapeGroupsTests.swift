import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Shapes kept together in a clip (docs/shape-designer.md, "Groups").
@Suite struct ShapeGroupsTests {
    private let center = CGPoint(x: 500, y: 500)

    private func shape(_ side: Double = 100, at x: Double = 0, _ combining: ShapeCombining = .separate, in group: ShapeGroup? = nil, kind: EffectKind = .rectangle, red: Double = 1) -> Effect {
        var effect = Effect(kind: kind)
        effect.changeControl(.shapeSize) { $0.number = AnimatedValue(ComponentValue(values: [side, side])) }
        effect.changeControl(.shapePosition) { $0.number = AnimatedValue(ComponentValue(values: [x, 0])) }
        effect.changeControl(.fill) { $0.number = AnimatedValue(ComponentValue(values: [red, 0, 0, 1])) }
        effect.combining = combining
        effect.shapeGroup = group
        return effect
    }

    private func drawn(_ effects: [Effect]) -> [ShapeStep] {
        StackFolding.steps(effects: effects, anchorPoint: AnimatedValue(.zero), at: .zero, center: center).compactMap {
            if case .shape(let shape) = $0 { shape } else { nil }
        }
    }

    private func isIn(_ step: ShapeStep, _ x: Double) -> Bool { step.path.contains(CGPoint(x: center.x + x, y: center.y)) }

    private func project(_ effects: [Effect]) throws -> (project: EditingProject, clip: UUID) {
        var project = EditingProject.empty
        let added = project.addShapeLayer(.rectangle, to: project.rootTimelineID)
        let id = try #require(added).clipID
        project.editClip(id, in: project.rootTimelineID) { $0.effects = effects }
        return (project, id)
    }

    // MARK: Drawing

    /// Circles inside each other, each of its own color, with one rectangle
    /// over their right half: every one is cut and keeps its color.
    @Test func oneShapeIsCutOutOfAll() {
        let group = ShapeGroup(name: "Group 1")
        let circles = [(225.0, 0.2), (125, 0.5), (50, 0.9)].map { shape($0.0, in: group, kind: .ellipse, red: $0.1) }
        let steps = drawn(circles + [shape(400, at: 200, .subtract)])
        #expect(steps.count == 3)
        #expect(steps.map { $0.fill?.first } == [0.2, 0.5, 0.9])
        #expect(steps.allSatisfy { isIn($0, -10) && !isIn($0, 10) })
        // In no group, only the one in front is.
        let loose = drawn(circles.map { var one = $0; one.shapeGroup = nil; return one } + [shape(400, at: 200, .subtract)])
        #expect(loose.map { isIn($0, 10) } == [true, true, false])
    }

    @Test func intersectKeepsEachToTheShape() {
        let group = ShapeGroup(name: "Group 1")
        let steps = drawn([shape(200, in: group), shape(100, in: group), shape(400, at: 200, .intersect)])
        #expect(steps.count == 2 && steps.allSatisfy { !isIn($0, -10) && isIn($0, 10) })
    }

    /// Two cut it, and one that would unite draws on its own.
    @Test func severalCutAndUniteDoesNot() {
        let group = ShapeGroup(name: "Group 1")
        let stack = [shape(200, in: group), shape(100, in: group), shape(40, at: 40, .subtract), shape(40, at: -40, .subtract), shape(20, .unite)]
        let steps = drawn(stack)
        #expect(steps.count == 3)
        #expect(steps.prefix(2).allSatisfy { !isIn($0, 40) && !isIn($0, -40) && isIn($0, 0) })
        #expect(stack.combiningNote(for: stack[4])?.contains("draws on its own") == true)
        #expect(stack.combiningNote(for: stack[2])?.contains("every shape of \u{201C}Group 1\u{201D}") == true)
    }

    /// Joined shapes in it are one outline, cut as one, and the first of it
    /// joins nothing behind the group.
    @Test func whatIsJoinedInItIsCutAsOne() {
        let group = ShapeGroup(name: "Group 1")
        let steps = drawn([
            shape(300), shape(100, .subtract, in: group), shape(100, at: 100, .unite, in: group), shape(20, in: group), shape(400, at: 250, .subtract),
        ])
        #expect(steps.count == 3)
        #expect(isIn(steps[0], 10) && isIn(steps[1], 40) && !isIn(steps[1], 60) && isIn(steps[2], 5))
    }

    /// A shape of it turned off isn't drawn, and what cuts it never is, not
    /// even with all of it off.
    @Test func whatIsOffLeavesNothingBehind() {
        let group = ShapeGroup(name: "Group 1")
        var back = shape(200, in: group), front = shape(100, in: group)
        let cut = shape(400, at: 200, .subtract)
        back.enabled = false
        #expect(drawn([back, front, cut]).count == 1)
        front.enabled = false
        #expect(drawn([back, front, cut]).isEmpty)
        #expect(TransformHandles.shapesRect([back, front, cut], at: .zero, center: center) == nil)
        var off = cut
        off.enabled = false
        front.enabled = true
        #expect(drawn([back, front, off]).map { isIn($0, 10) } == [true])
    }

    /// An open path in it draws whole and doesn't part the rest.
    @Test func anOpenPathInItIsLeftAlone() {
        let group = ShapeGroup(name: "Group 1")
        var line = Effect(kind: .path)
        line.changeControl(.path) { $0.setPath(FreePath(vertices: [-100, 100].map { FreePath.Vertex(CGPoint(x: $0, y: 0)) }), at: .zero) }
        line.shapeGroup = group
        let steps = drawn([shape(200, in: group), line, shape(100, in: group), shape(400, at: 200, .subtract)])
        #expect(steps.count == 3)
        #expect(!isIn(steps[0], 10) && !isIn(steps[2], 10))
        #expect(steps[1].path.boundingBoxOfPath.width == 200)
    }

    @Test func theClipsBoxIsRoundWhatIsLeft() throws {
        let group = ShapeGroup(name: "Group 1")
        let box = try #require(TransformHandles.shapesRect([shape(200, in: group), shape(100, in: group), shape(400, at: 200, .subtract)], at: .zero, center: center))
        #expect(abs(box.minX - 400) < 0.01 && abs(box.maxX - 500) < 0.01)
    }

    // MARK: Grouping

    @Test func groupingGathersThemWhereTheFrontOneIs() {
        let a = shape(), b = shape(), c = shape(), d = shape()
        var stack = [a, b, c, d]
        stack.groupShapes([a.id, c.id])
        #expect(stack.map(\.id) == [b.id, a.id, c.id, d.id])
        #expect(stack.map { $0.shapeGroup?.name } == [nil, "Group 1", "Group 1", nil])
        #expect(stack.whyNotGrouped([a.id, c.id]) != nil)
        stack.groupShapes([b.id, d.id])
        #expect(stack.map(\.id) == [a.id, c.id, b.id, d.id])
        #expect(stack.last?.shapeGroup?.name == "Group 2")
        stack.ungroupShapes([a.id, c.id])
        #expect(stack.map(\.id) == [a.id, c.id, b.id, d.id])
        #expect(stack.map { $0.shapeGroup?.name } == [nil, nil, "Group 2", "Group 2"])
    }

    /// Picked with shapes of others, they leave those.
    @Test func aShapeIsInOneGroupAtMost() {
        let one = ShapeGroup(name: "Group 1")
        let a = shape(in: one), b = shape(in: one), c = shape()
        var stack = [a, b, c]
        stack.groupShapes([b.id, c.id])
        #expect(stack.map { $0.shapeGroup?.name } == ["Group 1", "Group 2", "Group 2"])
    }

    @Test func ungroupingSomeTakesThemOut() {
        let group = ShapeGroup(name: "Group 1")
        let a = shape(in: group), b = shape(in: group), c = shape(in: group), cut = shape(.subtractSize, .subtract)
        var stack = [a, b, c, cut]
        stack.ungroupShapes([a.id])
        // In front of what cuts the group, so as not to be cut itself.
        #expect(stack.map(\.id) == [b.id, c.id, cut.id, a.id])
        #expect(stack.map { $0.shapeGroup != nil } == [true, true, false, false])
        #expect(stack.whyNotUngrouped([b.id, c.id]) != nil)
    }

    @Test func whatCantBeGroupedSaysWhy() {
        let a = shape(), b = shape(.subtractSize, .subtract), c = shape()
        #expect([a].whyNotGrouped([a.id]) != nil)
        #expect([a, b, c].whyNotGrouped([b.id, c.id])?.contains("combined") == true)
        #expect([a, b, c].whyNotGrouped([a.id, b.id, c.id]) == nil)
        let blur = Effect(kind: .transform)
        #expect([a, blur, c].whyNotGrouped([a.id, c.id])?.contains("Transform") == true)
        let group = ShapeGroup(name: "Group 1")
        let d = shape(in: group), e = shape(in: group)
        #expect([d, e, b, c].whyNotGrouped([d.id, e.id, c.id]) != nil)
    }

    // MARK: Combining

    @Test func aShapeIsCombinedWithAWholeGroup() {
        let group = ShapeGroup(name: "Group 1")
        let a = shape(200, in: group), b = shape(in: group), other = shape(), cut = shape(400, at: 200)
        var stack = [a, b, other, cut]
        let all: Set = [a.id, b.id, cut.id]
        #expect(stack.whyNotCombined(all) == nil && stack.whyNotCombined(all, by: .subtract) == nil)
        #expect(stack.whyNotCombined(all, by: .unite) != nil && stack.whyNotCombined(all, by: .exclude) != nil)
        #expect(stack.whyNotCombined([b.id, cut.id])?.contains("whole group") == true)
        stack.combineShapes(all, by: .subtract)
        #expect(stack.map(\.id) == [a.id, b.id, cut.id, other.id])
        #expect(stack.map(\.combining) == [.separate, .separate, .subtract, .separate])
        #expect(stack.map { $0.shapeGroup != nil } == [true, true, false, false])
        #expect(stack.isPainted(byAnother: stack[2]) && !stack.isPainted(byAnother: stack[1]))
        #expect(stack.hasCombined([a.id]))
        stack.separateShapes(all)
        #expect(stack.allSatisfy { $0.combining == .separate } && stack.filter { $0.shapeGroup != nil }.count == 2)
    }

    @Test func aGroupInFrontIsRefused() {
        let group = ShapeGroup(name: "Group 1")
        let back = shape(), a = shape(in: group), b = shape(in: group)
        #expect([back, a, b].whyNotCombined([back.id, a.id, b.id])?.contains("behind") == true)
        // Its own are combined among themselves, and stay in it.
        var stack = [back, a, b]
        stack.combineShapes([a.id, b.id], by: .unite)
        #expect(stack.map(\.combining) == [.separate, .separate, .unite])
        #expect(stack[2].shapeGroup == group && drawn(stack).count == 2)
    }

    @Test func mergingCutsEachForGood() {
        let group = ShapeGroup(name: "Group 1")
        let a = shape(200, in: group, red: 0.2), b = shape(100, in: group, red: 0.8), cut = shape(400, at: 200, .subtract)
        var stack = [a, b, cut]
        #expect(stack.mergeShapes([cut.id], at: .zero).count == 2)
        #expect(stack.map(\.kind) == [.path, .path] && stack.allSatisfy { $0.shapeGroup == group })
        let steps = drawn(stack)
        #expect(steps.map { $0.fill?.first } == [0.2, 0.8])
        #expect(steps.allSatisfy { isIn($0, -10) && !isIn($0, 10) })
    }

    // MARK: Order

    @Test func aGroupIsPassedAsOne() {
        let group = ShapeGroup(name: "Group 1")
        let back = shape(), a = shape(in: group), b = shape(in: group), front = shape()
        var stack = [back, a, b, front]
        stack.arrangeShapes([front.id], .backward)
        #expect(stack.map(\.id) == [back.id, front.id, a.id, b.id])
        #expect(stack[1].shapeGroup == nil)
        stack.arrangeShapes([a.id, b.id], .backward)
        #expect(stack.map(\.id) == [back.id, a.id, b.id, front.id])
        #expect(stack.shapes(inGroup: group.id).count == 2)
        // One of its own goes by one, and out at the end of it.
        stack.arrangeShapes([a.id], .forward)
        #expect(stack.map(\.id) == [back.id, b.id, a.id, front.id] && stack[2].shapeGroup == group)
        stack.arrangeShapes([a.id], .forward)
        #expect(stack.map(\.id) == [back.id, b.id, front.id, a.id] && stack[3].shapeGroup == nil)
    }

    /// The list's lines, front to back: loose, the group's row, its two
    /// shapes, and one behind it.
    @Test func aDropGoesIntoAGroupOrOut() {
        let group = ShapeGroup(name: "Group 1")
        let back = shape(), a = shape(in: group), b = shape(in: group), front = shape()
        let shapes = [back, a, b, front]
        let rows = ShapeListRow.rows(of: shapes, folded: [])
        #expect(rows.map(\.id) == [front.id, group.id, b.id, a.id, back.id])
        func place(_ line: Int, _ ids: Set<UUID>, _ rows: [ShapeListRow]) -> (Int, ShapeGroupPlace) {
            let to = ShapeListRow.place(ofLine: line, in: rows, moving: ids)
            return (to.gap, to.group)
        }
        #expect(place(1, [front.id], rows) == (3, .outside))
        #expect(place(2, [front.id], rows) == (3, .into(group.id)))
        #expect(place(3, [front.id], rows) == (2, .into(group.id)))
        #expect(place(4, [front.id], rows) == (1, .outside))
        #expect(place(4, [b.id], rows) == (1, .into(group.id)))
        #expect(place(5, [b.id], rows) == (0, .outside))
        let folded = ShapeListRow.rows(of: shapes, folded: [group.id])
        #expect(folded.map(\.id) == [front.id, group.id, back.id])
        #expect(place(1, [back.id], folded) == (3, .outside) && place(2, [front.id], folded) == (1, .outside))

        var stack = shapes
        stack.moveShapes([front.id], toGap: 3, .into(group.id))
        #expect(stack.map(\.id) == shapes.map(\.id) && stack[3].shapeGroup == group)
        stack.moveShapes([front.id], toGap: 4, .outside)
        #expect(stack[3].shapeGroup == nil && stack[2].shapeGroup == group)
    }

    // MARK: Copies and files

    @Test func aDuplicateIsAnotherGroup() throws {
        let group = ShapeGroup(name: "Group 1")
        let a = shape(in: group), b = shape(in: group), cut = shape(400, at: 200, .subtract)
        var (project, clip) = try project([a, b, cut])
        let made = project.duplicateShapes([a.id, b.id, cut.id], ofClip: clip, in: project.rootTimelineID)
        let stack = try #require(project.clipAndLayer(clip, in: project.rootTimelineID)?.clip.effects)
        #expect(made.count == 3 && stack.count == 6 && stack.prefix(3).map(\.id) == [a.id, b.id, cut.id])
        #expect(stack.map { $0.shapeGroup?.name } == ["Group 1", "Group 1", nil, "Group 2", "Group 2", nil])
        #expect(stack[3].shapeGroup?.id != group.id && drawn(stack).allSatisfy { !isIn($0, 10) })
        // One of it is copied into it.
        let copy = project.duplicateShapes([a.id], ofClip: clip, in: project.rootTimelineID)
        #expect(project.clipAndLayer(clip, in: project.rootTimelineID)?.clip.effect(id: try #require(copy.first))?.shapeGroup == group)
        // And copied elsewhere, is in none.
        #expect(project.bundle(ofEffects: [a.id], fromClip: clip, in: project.rootTimelineID)?.effects.first?.effect.shapeGroup == nil)
    }

    @Test func aGroupIsSaved() async throws {
        let group = ShapeGroup(name: "Rings")
        let (project, clip) = try project([shape(in: group), shape(kind: .ellipse), shape(in: nil)])
        let folder = FileManager.default.temporaryDirectory.appending(path: "ShapeGroups-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let package = folder.appending(path: "Test.amv")
        try await ProjectStore.save(project, to: package)
        let loaded = try await ProjectStore.load(from: package).project
        #expect(loaded.clipAndLayer(clip, in: loaded.rootTimelineID)?.clip.effects.map(\.shapeGroup) == [group, nil, nil])
    }

    // MARK: Moving together

    @Test func shapesPickedTogetherMoveTogether() throws {
        let a = shape(at: 0), b = shape(at: 50), c = shape(at: 90)
        let (project, id) = try project([a, b, c])
        let size = CGSize(width: 1000, height: 1000)
        let clip = try #require(project.clipAndLayer(id, in: project.rootTimelineID)?.clip)
        let context = HandleContext(
            clip: clip, sourceTime: .zero, frameSize: size, pictureRect: CGRect(origin: .zero, size: size), movesAlong: [b.id]
        )
        let handles = ShapeHandles(effectID: a.id)
        let moved = try #require(handles.nudge(ShapeHandles.Part.center.handle, .right, step: .large, context)).applied(to: clip)
        #expect(moved.effects.map { $0.control(.shapePosition)?.values(at: .zero) } == [[10, 0], [60, 0], [90, 0]])
        // Its size is its own.
        let sized = try #require(handles.nudge(ShapeHandles.Part.width.handle, .right, step: .large, context)).applied(to: clip)
        #expect(sized.effects[1] == clip.effects[1])
    }
}

private extension Double {
    static let subtractSize = 40.0
}
