import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// A pattern's art measured for its designer and for Follow Art
/// (docs/pattern-designer.md, "Sizing the cell to the art").
struct PatternMeasuringTests {
    static let second = CMTime(value: 1, timescale: 1)

    /// A pattern with a layer for each stack of effects, top first.
    static func project(_ stacks: [[Effect]], cut: Set<Int> = [], layout: PatternLayout = .grid, _ change: (inout PatternSetup) -> Void = { _ in }) -> (EditingProject, UUID) {
        var project = EditingProject.empty
        project.timelines[0].frameSize = CGSize(width: 640, height: 360)
        let id = project.addPattern(name: "Pattern", like: project.timelines[0])
        project.updateTimeline(id) { timeline in
            timeline.layers = stacks.enumerated().map { index, effects in
                var clip = TimelineClip(source: .graphic, startOffset: .zero, trimStart: .zero, trimEnd: second, streams: .video)
                clip.effects = effects
                var layer = TimelineLayer(kind: .video, clips: [clip])
                layer.cellReach = cut.contains(index) ? .cutToCell : .overhangs
                return layer
            }
        }
        project.editPattern(id) { $0.layout = layout; change(&$0) }
        return (project, id)
    }

    private func measure(_ project: EditingProject, _ id: UUID, at time: CMTime = .zero) async throws -> PatternMeasure {
        let measuring = try #require(try await PatternMeasuring(id, in: project, copies: nil))
        return try #require(try await measuring.measure(at: time))
    }

    private func box(_ measure: PatternMeasure, _ index: Int = 0) -> CGRect { measure.art[index].path.boundingBoxOfPath }

    private func isNear(_ a: CGRect, _ b: CGRect, _ off: Double = 0.01) -> Bool {
        abs(a.minX - b.minX) < off && abs(a.minY - b.minY) < off && abs(a.maxX - b.maxX) < off && abs(a.maxY - b.maxY) < off
    }

    @Test func shapesAreMeasuredFromTheirPaths() async throws {
        let (project, id) = Self.project([[PatternFixture.ellipse(CGSize(width: 100, height: 60), at: CGPoint(x: 40, y: -20)), PatternFixture.transform(position: CGVector(dx: 10, dy: 5))]])
        let found = try await measure(project, id)
        #expect(isNear(box(found), CGRect(x: 320, y: 135, width: 100, height: 60)))
        #expect(!found.art[0].isSoft && !found.readsFootage)
    }

    /// A blur has to be drawn, and its edge is where it was; art past the
    /// frame is found too.
    @Test func blurredArtIsMeasuredFromItsPicture() async throws {
        let blur = PatternEffectTests.look("gaussianBlur", ["blurRadius": [6]])
        let (project, id) = Self.project([[PatternFixture.solid(CGSize(width: 120, height: 80), at: CGPoint(x: 330, y: -100)), blur]])
        let found = try await measure(project, id)
        #expect(isNear(box(found), CGRect(x: 590, y: 40, width: 120, height: 80), 1.5), "\(box(found))")
        #expect(found.art[0].isSoft)
    }

    @Test func overhangingArtSizesTheCellAndABackgroundDoesNot() async throws {
        let background = PatternFixture.solid(CGSize(width: 640, height: 360)), leaf = PatternFixture.solid(CGSize(width: 50, height: 30))
        let (project, id) = Self.project([[leaf], [background]], cut: [1]) { setup in
            setup.cell.changeControl(.cellFollowsArt) { $0.choice = OnOff.on.rawValue }
            setup.cell.changeControl(.cellSpacing) { $0.number = AnimatedValue(ComponentValue(values: [5])) }
        }
        let found = try await measure(project, id)
        #expect(abs(found.pattern.cell.width - 60) < 1e-6 && abs(found.pattern.cell.height - 40) < 1e-6)
        let (alone, other) = Self.project([[background]], cut: [0]) { $0.cell.changeControl(.cellFollowsArt) { $0.choice = OnOff.on.rawValue } }
        let whole = try await measure(alone, other)
        #expect(abs(whole.pattern.cell.width - 640) < 1e-6)
    }

    /// The compositor sizes the cell of each frame as the designer does.
    @Test func followArtIsDrawnFrameByFrame() async throws {
        var solid = PatternFixture.solid(CGSize(width: 40, height: 40), [1, 1, 1, 1])
        solid.changeControl(.shapeSize) { control in
            control.number = AnimatedValue(ComponentValue(values: [40, 40]), keyframes: [
                Keyframe(time: .zero, value: ComponentValue(values: [40, 40])), Keyframe(time: Self.second, value: ComponentValue(values: [80, 60])),
            ])
        }
        let (project, id) = Self.project([[solid]]) { $0.cell.changeControl(.cellFollowsArt) { $0.choice = OnOff.on.rawValue } }
        let half = CMTime(value: 1, timescale: 2)
        let first = try await measure(project, id), middle = try await measure(project, id, at: half)
        #expect(abs(first.pattern.cell.width - 40) < 1e-6 && abs(middle.pattern.cell.width - 60) < 0.5)
        // Solid art that fills each frame's own cell leaves nothing bare.
        let preview = await TimelinePreview(timelineID: id, project: project)
        let image = try #require(await preview.image(at: half, height: 180))
        let bitmap = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let pixels = try #require(Self.pixels(bitmap))
        #expect(pixels.allSatisfy { $0 > 250 }, "\(pixels.min() ?? 0)")
    }

    /// Art with a Join follows the cell, which other art sizes, and is drawn
    /// where the designer measures it.
    @Test func followArtLeavesJoinedArtOut() async throws {
        var piece = PatternFixture.path([CGPoint(x: -100, y: -50), CGPoint(x: 100, y: -50), CGPoint(x: 0, y: 0)], [1, 1, 1, 1])
        piece.changeControl(.path) { $0.join([PatternMeeting(point: 1, instance: PatternInstance(move: 0, across: 1, down: 0), source: .own(0))], count: 3) }
        let (project, id) = Self.project([[PatternFixture.solid(CGSize(width: 40, height: 60))], [piece]]) { setup in
            setup.cell.changeControl(.cellFollowsArt) { $0.choice = OnOff.on.rawValue }
        }
        let found = try await measure(project, id)
        #expect(abs(found.pattern.cell.width - 40) < 1e-6 && abs(found.pattern.cell.height - 60) < 1e-6)
        let held = found.art.filter(\.isJoined), joined = try #require(held.first)
        // From -100 to a stride of 40 to its right.
        #expect(isNear(joined.path.boundingBoxOfPath, CGRect(x: 220, y: 130, width: 100, height: 50)))
        #expect(project.timeline(id: id)?.hasUnjoinedArt == true)
        let (alone, only) = Self.project([[piece]]) { $0.cell.changeControl(.cellFollowsArt) { $0.choice = OnOff.on.rawValue } }
        #expect(alone.timeline(id: only)?.hasUnjoinedArt == false)
        // With nothing left to follow, the cell as it is set.
        #expect(try await measure(alone, only).pattern.cell.width == alone.timeline(id: only)?.pattern?.resolved(at: .zero).cell.width)
    }

    /// A whole piece is drawn where its Join has it, whatever its Position.
    @Test func aHeldPieceIsDrawnWhereItsJoinHasIt() async throws {
        let piece = PatternFixture.solid(CGSize(width: 40, height: 20), at: CGPoint(x: 33, y: 11))
        // Its top left corner on the turning point of a half turn.
        let geometry = PatternGeometry(.halfTurn, PatternCell(width: 160, height: 120))
        let turns = geometry.symmetries().compactMap { one -> (PatternInstance, CGPoint)? in
            if case .turn(let center, _) = one.symmetry { (one.instance, center) } else { nil }
        }
        let (instance, center) = try #require(turns.first), corner = CGPoint(x: -0.5, y: -0.5)
        var (project, id) = Self.project([[piece]], layout: .halfTurn) { $0.cell.setNumbers(.cellSize, [160, 120], at: .zero) }
        project.updateTimeline(id) { timeline in
            timeline.layers[0].clips[0].effects[0].changeControl(.shapePosition) { $0.holds = [PatternHold(instance: instance, place: corner, of: corner)] }
        }
        let found = try await measure(project, id), box = box(found)
        #expect(abs(box.minX - 320 - center.x) < 0.01 && abs(box.minY - 180 - center.y) < 0.01, "\(box) \(center)")
        #expect(found.art[0].isJoined)
    }

    /// The cell dragged takes joined art along in the frame drawn again from
    /// the clips' values, without a rebuild.
    @Test func aDragOfTheCellMovesJoinedArt() throws {
        var piece = PatternFixture.path([CGPoint(x: -50, y: -30), CGPoint(x: 50, y: -30), CGPoint(x: 0, y: 30)])
        piece.changeControl(.path) { $0.join([PatternMeeting(point: 1, instance: PatternInstance(move: 0, across: 1, down: 0), source: .own(0))], count: 3) }
        var (project, id) = Self.project([[piece]]) { $0.cell.setNumbers(.cellSize, [100, 60], at: .zero) }
        let timeline = try #require(project.timeline(id: id)), clip = timeline.layers[0].clips[0]
        var stack = ClipStack(clip: clip, center: CGPoint(x: 320, y: 180), shift: .zero)
        stack.lattice = PatternLattice(timeline)
        let drawn = DrawClip(content: .graphic, stack: stack, range: CMTimeRange(start: .zero, duration: Self.second), owner: clip.id)
        project.editPattern(id) { $0.cell.setNumbers(.cellSize, [130, 60], at: .zero) }
        let cell = try #require(project.timeline(id: id)?.cellClip)
        let moved = try #require(drawn.withValues(from: [clip.id: clip, id: cell]))
        func width(_ clip: DrawClip) -> Double? {
            for case .shape(let shape) in clip.stack.resolve(atRoot: .zero).steps { return Double(shape.path.boundingBoxOfPath.width) }
            return nil
        }
        #expect(abs((width(drawn) ?? 0) - 100) < 1e-6 && abs((width(moved) ?? 0) - 130) < 1e-6)
    }

    /// The compositor sizes the cell as it draws, so a held drag, which stills
    /// it, needs nothing built again.
    @Test func followingIsAValue() {
        let (project, id) = Self.project([[PatternFixture.solid(CGSize(width: 40, height: 40))]])
        var following = project
        following.editPattern(id) { $0.cell.changeControl(.cellFollowsArt) { $0.choice = OnOff.on.rawValue } }
        #expect(StructureKey(project: following) == StructureKey(project: project))
        #expect(CompositionKey(project: following) != CompositionKey(project: project))
    }

    /// The red of each pixel.
    static func pixels(_ image: CGImage) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let made: Void? = bytes.withUnsafeMutableBytes { buffer in
            CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return made == nil ? nil : stride(from: 0, to: bytes.count, by: 4).map { bytes[$0] }
    }

    // MARK: Check

    private func cell(_ width: Double, _ height: Double) -> (inout PatternSetup) -> Void {
        { $0.cell.setNumbers(.cellSize, [width, height], at: .zero) }
    }

    @Test func aNarrowOpeningIsAGapAndAWideOneIsMeant() async throws {
        let solid = PatternFixture.solid(CGSize(width: 98, height: 100))
        let (narrow, first) = Self.project([[solid]], cell(100, 100))
        let gap = try await measure(narrow, first).faults()
        #expect(!gap.gaps.isEmpty && gap.overlaps.isEmpty)
        #expect(abs(gap.gaps.reduce(0) { $0 + PatternGeometry.area($1) } - 200) < 1)
        let (wide, second) = Self.project([[solid]], cell(150, 100))
        #expect(try await measure(wide, second).faults().isClean)
        let (exact, third) = Self.project([[solid]], cell(98, 100))
        #expect(try await measure(exact, third).faults().isClean)
        // A background behind the opening closes it.
        let (closed, fourth) = Self.project([[solid], [PatternFixture.solid(CGSize(width: 300, height: 300))]], cut: [1], cell(100, 100))
        #expect(try await measure(closed, fourth).faults().isClean)
    }

    @Test func artOverTheNextInstanceIsAnOverlap() async throws {
        let (project, id) = Self.project([[PatternFixture.solid(CGSize(width: 110, height: 100))]], cell(100, 100))
        let found = try await measure(project, id).faults()
        #expect(found.overlaps.count == 2 && found.gaps.isEmpty)
        #expect(abs(PatternGeometry.area(found.overlaps[0]) - 1000) < 1)
        // A circle on a turning point is its own image, not an overlap.
        let circle = PatternFixture.ellipse(CGSize(width: 20, height: 20), at: CGPoint(x: 0, y: 50))
        let (same, other) = Self.project([[circle]], layout: .halfTurn, cell(100, 100))
        #expect(try await measure(same, other).faults().overlaps.isEmpty)
    }

    @Test func aSoftEdgeIsToldFromAGap() async throws {
        let blur = PatternEffectTests.look("gaussianBlur", ["blurRadius": [8]])
        let (project, id) = Self.project([[PatternFixture.ellipse(CGSize(width: 300, height: 300)), blur]], cell(150, 150))
        let found = try await measure(project, id).faults()
        #expect(found.gaps.isEmpty && found.softLayers.count == 1)
    }

    @Test func checkGoesThroughEveryFrame() async throws {
        var solid = PatternFixture.solid(CGSize(width: 100, height: 100))
        // Full at either end, and 2 pixels short halfway.
        solid.changeControl(.shapeSize) { control in
            func key(_ seconds: Double, _ width: Double) -> Keyframe<ComponentValue> {
                Keyframe(time: CMTime(seconds: seconds, preferredTimescale: 600), value: ComponentValue(values: [width, 100]))
            }
            control.number = AnimatedValue(ComponentValue(values: [100, 100]), keyframes: [key(0, 100), key(0.5, 98), key(1, 100)])
        }
        let (project, id) = Self.project([[solid]], cell(100, 100))
        let checkup = try await PatternMeasuring.check(id, in: project, copies: nil)
        let timeline = try #require(project.timeline(id: id)), frames = Int((1 / timeline.frameDuration.seconds).rounded())
        #expect(checkup.framesLookedAt == frames && checkup.faults.count == frames - 1)
        #expect(checkup.text(for: timeline, in: project) == "\(frames - 1) frames with gaps")
        #expect(checkup.next(after: .zero)?.time == timeline.frameDuration && checkup.next(after: Self.second)?.time == timeline.frameDuration)
        #expect(timeline.framesToCheck(readsFootage: true, isStill: false).count < frames && timeline.framesToCheck(readsFootage: false, isStill: true) == [.zero])
    }
}
