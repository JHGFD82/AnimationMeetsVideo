import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Copies of a shape in patterns following it (`EditingProject.followShapes`).
@Suite struct ShapeFollowingTests {
    /// A shape on the root timeline and its copy in a pattern.
    private struct Placed {
        var project = EditingProject.empty
        let shape: UUID
        let pattern: UUID
        let copy: UUID
        var main: UUID { project.rootTimelineID }

        init(_ kinds: EffectKind...) throws {
            let added = project.addShapeLayer(kinds[0], to: project.rootTimelineID)
            shape = try #require(added).clipID
            project.editClip(shape, in: project.rootTimelineID) { $0.effects += kinds.dropFirst().map { Effect(kind: $0) } }
            let made = project.addNewPattern(like: project.rootTimelineID)
            pattern = try #require(made)
            let placed = project.addCopy(ofShapes: shape, in: project.rootTimelineID, to: pattern, from: .zero, beside: nil)
            copy = try #require(placed).clipID
        }

        var shapes: [Effect] { project.clipAndLayer(shape, in: main)?.clip.effects ?? [] }
        var copied: [Effect] { project.clipAndLayer(copy, in: pattern)?.clip.effects ?? [] }

        /// Edits the shape, and has the copy follow.
        @discardableResult
        mutating func edit(_ change: (inout [Effect]) -> Void) -> Bool {
            let before = project
            project.editClip(shape, in: main) { change(&$0.effects) }
            return project.followShapes(from: before)
        }

        mutating func editCopy(_ change: (inout [Effect]) -> Void) {
            let before = project
            project.editClip(copy, in: pattern) { change(&$0.effects) }
            let followed = project.followShapes(from: before)
            #expect(!followed)
        }
    }

    private static func set(_ kind: ControlKind, _ values: [Double], _ effect: inout Effect) {
        effect.changeControl(kind) { $0.number = AnimatedValue(ComponentValue(values: values)) }
    }

    private static func values(_ kind: ControlKind, _ effect: Effect) -> [Double]? { effect.control(kind)?.number.value.values }

    @Test func aChangedShapeChangesInThePattern() throws {
        var placed = try Placed(.ellipse)
        let ids = placed.copied.map(\.id)
        let followed = placed.edit { Self.set(.shapeSize, [40, 60], &$0[0]) }
        #expect(followed)
        #expect(Self.values(.shapeSize, placed.copied[0]) == [40, 60])
        // It is still the same clip and effect, so what is picked stays.
        #expect(placed.copied.map(\.id) == ids)
        // Put back, as by Cancel, the copy is as it was.
        let before = placed.copied
        placed.edit { Self.set(.shapeSize, [80, 80], &$0[0]) }
        placed.edit { Self.set(.shapeSize, [40, 60], &$0[0]) }
        #expect(placed.copied == before)
    }

    /// What was changed in the pattern is the pattern's; the rest follows.
    @Test func whatThePatternChangedStays() throws {
        var placed = try Placed(.rectangle)
        placed.editCopy { Self.set(.shapeSize, [10, 10], &$0[0]) }
        placed.edit {
            Self.set(.shapeSize, [40, 60], &$0[0])
            Self.set(.cornerRadius, [7], &$0[0])
        }
        #expect(Self.values(.shapeSize, placed.copied[0]) == [10, 10])
        #expect(Self.values(.cornerRadius, placed.copied[0]) == [7])
        // Nor does the shape change with its copy.
        #expect(Self.values(.shapeSize, placed.shapes[0]) == [40, 60])
    }

    /// Shapes added, deleted and moved in the stack are in the copy too,
    /// between what the pattern has of its own.
    @Test func shapesComeAndGo() throws {
        var placed = try Placed(.ellipse, .rectangle)
        placed.editCopy { $0.insert(Effect(kind: .star), at: 1) }
        placed.edit { $0.append(Effect(kind: .polygon)) }
        #expect(placed.copied.map(\.kind) == [.ellipse, .star, .rectangle, .polygon])
        let own = Set(placed.shapes.map(\.id))
        #expect(placed.copied.allSatisfy { !own.contains($0.id) })
        placed.edit { $0.removeFirst() }
        #expect(placed.copied.map(\.kind) == [.star, .rectangle, .polygon])
        placed.edit { $0.reverse() }
        #expect(placed.copied.map(\.kind) == [.star, .polygon, .rectangle])
    }

    /// Where the clip's art is put is the pattern's; where its shapes are
    /// beside each other is the shape's.
    @Test func movingTheShapeLeavesThePatternsPlace() throws {
        var placed = try Placed(.ellipse, .rectangle)
        placed.editCopy { effects in
            for index in effects.indices { Self.set(.shapePosition, [100, 0], &effects[index]) }
        }
        placed.edit { effects in
            for index in effects.indices { Self.set(.shapePosition, [0, 50], &effects[index]) }
        }
        #expect(placed.copied.map { Self.values(.shapePosition, $0) } == [[100, 0], [100, 0]])
        placed.edit { Self.set(.shapePosition, [5, 50], &$0[1]) }
        #expect(placed.copied.map { Self.values(.shapePosition, $0) } == [[100, 0], [105, 0]])
    }

    @Test func textFollowsUntilItSaysSomethingElse() throws {
        var placed = try Placed(.text)
        placed.edit { $0[0].text?.string = "Hello" }
        #expect(placed.copied[0].text?.string == "Hello")
        placed.editCopy { $0[0].text?.string = "Goodbye" }
        placed.edit {
            $0[0].text?.string = "Hello again"
            $0[0].enabled = false
        }
        #expect(placed.copied[0].text?.string == "Goodbye")
        #expect(placed.copied[0].enabled)
    }

    /// Only patterns' copies follow, and a shape drawn in a pattern leads
    /// none, so a duplicated pattern can be varied.
    @Test func onlyPatternsFollow() throws {
        var placed = try Placed(.ellipse)
        let again = placed.project.duplicateClip(placed.shape, in: placed.main)
        let other = try #require(again)
        placed.edit { Self.set(.shapeSize, [40, 60], &$0[0]) }
        let beside = try #require(placed.project.clipAndLayer(other, in: placed.main)?.clip)
        #expect(Self.values(.shapeSize, beside.effects[0]) != [40, 60])

        var project = EditingProject.empty
        let made = project.addNewPattern(like: project.rootTimelineID), second = project.addNewPattern(like: project.rootTimelineID)
        let pattern = try #require(made), variation = try #require(second)
        let drawn = project.addShapeLayer(.ellipse, to: pattern)
        let shape = try #require(drawn).clipID
        let copied = project.addCopy(ofShapes: shape, in: pattern, to: variation, from: .zero, beside: nil)
        _ = try #require(copied)
        let before = project
        project.editClip(shape, in: pattern) { Self.set(.shapeSize, [40, 60], &$0.effects[0]) }
        let followed = project.followShapes(from: before)
        #expect(!followed)
    }

    /// With the original deleted, the copy the browser lists leads.
    @Test func aCopyLeadsOnceTheOriginalIsGone() throws {
        var placed = try Placed(.ellipse)
        let again = placed.project.duplicateClip(placed.shape, in: placed.main)
        let other = try #require(again)
        placed.project.deleteClips([placed.shape], in: placed.main)
        for active in [placed.main, placed.pattern] {
            #expect(placed.project.placedShapes(activeIn: active).map(\.clipID) == [other])
        }
        let before = placed.project
        placed.project.editClip(other, in: placed.main) { Self.set(.shapeSize, [40, 60], &$0.effects[0]) }
        placed.project.followShapes(from: before)
        #expect(Self.values(.shapeSize, placed.copied[0]) == [40, 60])
    }

    /// Every edit written has the patterns follow, a held drag once it is
    /// let go; undo puts back what was.
    @MainActor
    @Test func editsWrittenToTheProjectAreFollowed() throws {
        let placed = try Placed(.ellipse)
        let state = ProjectState(placed.project)
        func size() -> [Double]? {
            state.value.clipAndLayer(placed.copy, in: placed.pattern).flatMap { Self.values(.shapeSize, $0.clip.effects[0]) }
        }
        func resize(_ values: [Double]) {
            state.value.editClip(placed.shape, in: placed.main) { Self.set(.shapeSize, values, &$0.effects[0]) }
        }
        let original = size()
        resize([40, 60])
        #expect(size() == [40, 60])
        state.beginHold()
        state.hold { resize([20, 20]) }
        #expect(size() == [40, 60])
        state.letGo()
        #expect(size() == [20, 20])
        state.writeRestored { state.value = placed.project }
        #expect(size() == original)
    }
}
