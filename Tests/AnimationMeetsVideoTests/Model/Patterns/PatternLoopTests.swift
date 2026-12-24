import CoreGraphics
import CoreMedia
import Foundation
import simd
import Testing
@testable import AnimationMeetsVideo

/// Loops in one click (docs/pattern-designer.md).
@Suite(.serialized) struct PatternLoopTests {
    private static let linears: [CGAffineTransform] = [
        .identity, CGAffineTransform(rotationAngle: .pi / 4), CGAffineTransform(scaleX: 1.3, y: 0.7).concatenating(CGAffineTransform(rotationAngle: 0.6)),
    ]

    /// Drawn where each scroll ends, every layout is the picture it was
    /// where it began, whatever the Offset had scaled and turned it by.
    @Test(arguments: PatternSeamTests.settings) func everyScrollEndsWhereItBegan(_ setting: PatternSeamTests.Setting) throws {
        for (index, linear) in Self.linears.enumerated() {
            var fixture = setting.fixture
            fixture.addShape([PatternFixture.ellipse(CGSize(width: 26, height: 14), at: CGPoint(x: 9, y: 5))], cut: true)
            fixture.pattern.offset = linear
            let before = try fixture.draw()
            #expect(before.greatestAlpha > 0.9)
            for loop in PatternLoop.scrolls {
                let direction = try #require(loop.direction)
                let slide = try #require(fixture.geometry.loopingSlide(toward: direction, through: linear))
                #expect(slide.dx * direction.dx + slide.dy * direction.dy > 1)
                fixture.pattern.offset = linear.concatenating(CGAffineTransform(translationX: slide.dx, y: slide.dy))
                let after = try fixture.draw()
                let most = zip(before.pixels, after.pixels).map { simd_reduce_max(simd_abs($0 - $1)) }.max() ?? 1
                #expect(most < 0.01, "\(index) \(loop.name): \(most)")
            }
        }
    }

    /// Brick's second stride goes aslant, so straight down is two rows.
    @Test func aScrollGoesStraightWhereItCan() throws {
        let geometry = PatternGeometry(.grid, PatternCell(width: 80, height: 30, stagger: 0.5))
        let down = try #require(geometry.loopingSlide(toward: CGVector(dx: 0, dy: 1), through: .identity))
        #expect(abs(down.dx) < 1e-6 && abs(down.dy - 60) < 1e-6)
        let left = try #require(geometry.loopingSlide(toward: CGVector(dx: -1, dy: 0), through: .identity))
        #expect(abs(left.dx + 80) < 1e-6 && abs(left.dy) < 1e-6)
    }

    private func project() throws -> (EditingProject, UUID) {
        var project = EditingProject.empty
        let made = project.addNewPattern(like: project.rootTimelineID)
        return (project, try #require(made))
    }

    private func offset(_ project: EditingProject, _ id: UUID, _ kind: ControlKind = .offsetPosition) -> [Keyframe<ComponentValue>] {
        project.timeline(id: id)?.pattern?.cell.control(kind)?.number.keyframes ?? []
    }

    @Test func aStillPatternIsGivenASecondToLoopIn() throws {
        var (project, id) = try project()
        project.start(id, with: .dots)
        project.editPattern(id) { PatternSetupTests.set(.offsetPosition, [10, 5], in: &$0.cell) }
        let isSet = project.setLoop(.right, onPattern: id)
        #expect(isSet)
        let pattern = try #require(project.timeline(id: id))
        #expect(pattern.durationInFrames == Int(pattern.frameRate.rounded()))
        #expect(!project.isStill(pattern))
        let keyframes = offset(project, id), width = try #require(pattern.pattern?.resolved(at: .zero).cell.width)
        #expect(keyframes.map(\.time) == [.zero, pattern.duration])
        #expect(keyframes.map(\.value.values) == [[10, 5], [10 + width, 5]])
        // A second one takes the place of the first, and a turn joins it.
        project.setLoop(.up, onPattern: id)
        project.setLoop(.counterclockwise, onPattern: id)
        #expect(offset(project, id).count == 2)
        #expect(offset(project, id, .offsetRotation).map(\.value.values) == [[0], [-360]])
        project.stopLoops(onPattern: id)
        #expect(offset(project, id).isEmpty && offset(project, id, .offsetRotation).isEmpty)
        #expect(project.timeline(id: id)?.pattern?.cell.control(.offsetPosition)?.values(at: .zero) == [10, 5])
    }

    /// Its last keyframe goes with the pattern's end, so it still loops;
    /// the ones before it stay.
    @Test func aLoopFollowsTheDuration() throws {
        var (project, id) = try project()
        project.start(id, with: .checks)
        project.setLoop(.left, onPattern: id)
        let frame = try #require(project.timeline(id: id)?.frameDuration)
        func resize(_ frames: Int32) { project.setLength(ofPattern: id, to: CMTimeMultiply(frame, multiplier: frames)) }
        for frames: Int32 in [48, 7, 90] {
            resize(frames)
            #expect(offset(project, id).map(\.time) == [.zero, CMTimeMultiply(frame, multiplier: frames)])
        }
        project.editPattern(id) { setup in
            setup.cell.changeControl(.offsetPosition) { $0.number.toggleKeyframe(at: CMTimeMultiply(frame, multiplier: 40)) }
        }
        resize(60)
        #expect(offset(project, id).map(\.time) == [0, 40, 60].map { CMTimeMultiply(frame, multiplier: $0) })
        // Shorter than the one between: nothing is run over.
        resize(20)
        #expect(offset(project, id).count == 3)
    }

    /// How far the Offset scrolls.
    private func scrolled(_ project: EditingProject, _ id: UUID) -> [Double] {
        let values = offset(project, id).map(\.value.values)
        guard let first = values.first, let last = values.last else { return [] }
        return zip(last, first).map { (($0 - $1) * 1000).rounded() / 1000 }
    }

    /// Whatever else is changed, a scroll ends where the pattern looks as it
    /// did at its start.
    @Test func aScrollGoesOnLooping() throws {
        var (project, id) = try project()
        project.start(id, with: .dots)
        project.editPattern(id) { PatternSetupTests.set(.cellSize, [200, 100], in: &$0.cell) }
        project.setLoop(.right, onPattern: id)
        #expect(scrolled(project, id) == [200, 0])
        func set(_ kind: ControlKind, _ values: [Double]) { project.editPattern(id) { PatternSetupTests.set(kind, values, in: &$0.cell) } }
        set(.cellSize, [320, 100])
        #expect(scrolled(project, id) == [320, 0])
        project.editPattern(id) { $0.cell.changeControl(.colorings) { $0.choice = ColoringCount.two.rawValue } }
        #expect(scrolled(project, id) == [640, 0])
        set(.offsetScale, [50, 50])
        #expect(scrolled(project, id) == [320, 0])
        set(.offsetScale, [100, 100])
        project.editPattern(id) { $0.cell.changeControl(.colorings) { $0.choice = ColoringCount.one.rawValue } }
        #expect(scrolled(project, id) == [320, 0])
        // In the graph too, which edits by the control.
        project.editComponents(of: ParameterKey(timelineID: id, parameter: .patternCell(.cellSize))) { $0.value = ComponentValue(values: [150, 90]) }
        #expect(scrolled(project, id) == [150, 0])
        // While the cell follows its art, the one it was set to counts.
        project.editPattern(id) { $0.cell.changeControl(.cellFollowsArt) { $0.choice = OnOff.on.rawValue } }
        set(.cellSize, [160, 90])
        project.editPattern(id) { $0.cell.changeControl(.cellFollowsArt) { $0.choice = OnOff.off.rawValue } }
        #expect(scrolled(project, id) == [160, 0])
    }

    /// Up on a Grid stays up on Brick, where it takes two rows.
    @Test func aScrollKeepsItsWayInAnotherLayout() throws {
        var (project, id) = try project()
        project.start(id, with: .dots)
        project.editPattern(id) { PatternSetupTests.set(.cellSize, [200, 100], in: &$0.cell) }
        project.setLoop(.up, onPattern: id)
        project.editPattern(id) { $0.arrange(.brick) }
        #expect(scrolled(project, id) == [0, -200])
        for layout in PatternArrangement.offered {
            project.editPattern(id) { $0.arrange(layout) }
            let setup = try #require(project.timeline(id: id)?.pattern).resolved(at: .zero)
            let slide = try #require(setup.geometry.loopingSlide(toward: CGVector(dx: 0, dy: -1), through: setup.offset))
            #expect(zip(scrolled(project, id), [slide.dx, slide.dy]).allSatisfy { abs($0 - Double($1)) < 0.01 }, "\(layout.name)")
        }
    }

    /// One that goes farther goes as many times as far, and moving its start
    /// moves its end; one changed by hand, or that never looped, is let be.
    @Test func onlyLoopsAreKept() throws {
        var (project, id) = try project()
        project.start(id, with: .dots)
        project.editPattern(id) { PatternSetupTests.set(.cellSize, [200, 100], in: &$0.cell) }
        project.setLoop(.left, onPattern: id)
        func move(_ index: Int, to values: [Double]) {
            project.editPattern(id) { $0.cell.changeControl(.offsetPosition) { $0.number.set(ComponentValue(values: values), at: $0.number.keyframes[index].time) } }
        }
        func widen(_ width: Double) { project.editPattern(id) { PatternSetupTests.set(.cellSize, [width, 100], in: &$0.cell) } }
        move(1, to: [-600, 0])
        widen(100)
        #expect(scrolled(project, id) == [-300, 0])
        move(0, to: [25, 40])
        #expect(offset(project, id).map(\.value.values) == [[25, 40], [-275, 40]])
        move(1, to: [-250, 40])
        widen(300)
        #expect(offset(project, id).map(\.value.values) == [[25, 40], [-250, 40]])
        // One between stays, and the end still follows.
        project.setLoop(.left, onPattern: id)
        let frame = try #require(project.timeline(id: id)?.frameDuration)
        project.editPattern(id) { setup in
            setup.cell.changeControl(.offsetPosition) { $0.number.toggleKeyframe(at: CMTimeMultiply(frame, multiplier: 5)) }
        }
        let middle = offset(project, id)[1]
        widen(250)
        #expect(scrolled(project, id) == [-250, 0] && offset(project, id)[1] == middle)
        project.stopLoops(onPattern: id)
        #expect(offset(project, id).isEmpty)
    }

    /// A cell that follows its art is each frame's own, so there is no one
    /// distance to scroll; it can still turn.
    @Test func aCellFollowingItsArtOnlyTurns() throws {
        var (project, id) = try project()
        project.start(id, with: .dots)
        project.editPattern(id) { setup in setup.cell.changeControl(.cellFollowsArt) { $0.choice = OnOff.on.rawValue } }
        let before = project
        let scrolls = project.setLoop(.right, onPattern: id)
        #expect(!scrolls)
        #expect(project == before)
        let turns = project.setLoop(.clockwise, onPattern: id)
        #expect(turns)
    }
}
