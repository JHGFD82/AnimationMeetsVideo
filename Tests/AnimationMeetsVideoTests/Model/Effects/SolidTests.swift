import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The Solid generator (see docs/pattern-designer.md, "Solid").
@Suite struct SolidTests {
    private let second = CMTime(value: 1, timescale: 1)

    @Test func aNewSolidIsTheFramesSizeAndKeepsItWhenTheFrameChanges() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.updateTimeline(t) { $0.frameSize = CGSize(width: 1280, height: 720) }
        let added = project.addShapeLayer(.solid, to: t)
        let made = try #require(added)
        func solid() throws -> Effect { try #require(project.clipAndLayer(made.clipID, in: t)?.clip.effects.first) }
        #expect(try solid().controls.map(\.kind) == [.solidColor, .shapeSize])
        #expect(try solid().control(.shapeSize)?.values(at: .zero) == [1280, 720])

        project.updateTimeline(t) { $0.frameSize = CGSize(width: 3840, height: 2160) }
        #expect(try solid().control(.shapeSize)?.values(at: .zero) == [1280, 720])
        let id = try solid().id
        project.editEffect(id, ofClip: made.clipID, in: t) { $0.fitToFrame(CGSize(width: 3840, height: 2160), at: .zero) }
        #expect(try solid().control(.shapeSize)?.values(at: .zero) == [3840, 2160])
    }

    @Test func fitToFrameSetsAKeyframeWhereSizeIsAnimatedAndLeavesOtherShapesAlone() throws {
        var solid = Effect(kind: .solid)
        solid.changeControl(.shapeSize) { control in
            control.number.set(ComponentValue(values: [100, 100]), at: .zero)
            control.number.setAnimated(true, at: .zero)
        }
        solid.fitToFrame(CGSize(width: 200, height: 300), at: second)
        let size = try #require(solid.control(.shapeSize))
        #expect(size.number.keyframes.count == 2)
        #expect(size.values(at: .zero) == [100, 100])
        #expect(size.values(at: second) == [200, 300])

        var box = Effect(kind: .rectangle)
        let before = box
        box.fitToFrame(CGSize(width: 200, height: 300), at: .zero)
        #expect(box == before)
    }

    @Test func itsHandlesSizeItAndTransformPlacesIt() throws {
        var solid = Effect(kind: .solid)
        solid.sizeShape(to: CGSize(width: 1920, height: 1080))
        var clip = TimelineClip(source: .graphic, startOffset: .zero, trimStart: .zero, trimEnd: second)
        clip.effects = [solid]
        let frame = CGSize(width: 1920, height: 1080)
        let context = HandleContext(
            clip: clip, sourceTime: .zero, frameSize: frame, pictureRect: CGRect(origin: .zero, size: frame), selectedEffectID: solid.id
        )
        let set = ShapeHandles(effectID: solid.id)
        let handles = set.handles(context)
        #expect(handles.map(\.id) == [ShapeHandles.Part.width, .height, .size].map(\.handle))
        #expect(handles.last?.place == CGPoint(x: 1920, y: 1080))
        let corner = try #require(handles.last)
        var drag = HandleDrag(handle: corner.id, start: corner.place)
        drag.move(to: CGPoint(x: 1900, y: 1070), about: nil, holdingWithin: 1)
        let edited = set.edit(drag, context)?.applied(to: clip)
        #expect(edited?.effects.first?.control(.shapeSize)?.values(at: .zero) == [1880, 1060])
    }

    @Test func itFillsTheFrameWithItsColor() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let solid = try fixture.addShape(.solid)
        for (x, y) in [(0.001, 0.001), (0.999, 0.999), (0.5, 0.5)] {
            #expect(try await grayLevel(of: fixture.build(), at: second, x: x, y: y) > 250)
        }
        fixture.setControl(.solidColor, [0, 0, 0, 1], ofClip: solid.clipID)
        #expect(try await grayLevel(of: fixture.build(), at: second) < 5)
    }

    @Test func itSavesAndLoads() async throws {
        let package = FileManager.default.temporaryDirectory.appending(path: "amv-solid-\(UUID().uuidString).amv", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: package) }
        var project = EditingProject.empty
        project.addShapeLayer(.solid, to: project.rootTimelineID)
        try await ProjectStore.save(project, to: package)
        let read = try await ProjectStore.load(from: package).project
        #expect(read.timelines == project.timelines)
    }
}
