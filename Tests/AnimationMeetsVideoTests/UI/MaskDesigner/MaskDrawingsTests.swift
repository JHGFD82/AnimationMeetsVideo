import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// The strip of a shot's drawings in the Mask Designer: which there are,
/// the one at the playhead, those with a shape of their own, and when their
/// pictures are drawn again (docs/mask-designer.md, "The strip of
/// drawings"). The movie holds three drawings for three frames each.
@MainActor
struct MaskDrawingsTests {
    private func time(_ frame: Int64) -> CMTime { CMTime(value: frame, timescale: 24) }

    /// A Combined Mask with a box over the middle.
    private func masked(_ fixture: InkFixture) throws -> (project: EditingProject, mask: UUID, part: UUID) {
        var project = fixture.project
        let made = project.addEffect(.combinedMask, toClip: fixture.clipID, in: fixture.timelineID)
        let mask = try #require(made)
        let box = try #require(EffectKind(rawValue: "rectangleMask"))
        let added = project.addMaskPart(box, to: mask, ofClip: fixture.clipID, in: fixture.timelineID)
        let part = try #require(added)
        project.editEffect(part, ofClip: fixture.clipID, in: fixture.timelineID) { effect in
            // Smaller than the movie's frame, so that it cuts something.
            for index in effect.controls.indices where effect.controls[index].kind.savedName == "maskSize" {
                effect.controls[index].number.value = ComponentValue(values: [240, 240])
            }
        }
        return (project, mask, part)
    }

    private func subject(_ project: EditingProject, _ fixture: InkFixture, _ mask: UUID) -> MaskDrawings.Subject {
        MaskDrawings.Subject(project: project, timelineID: fixture.timelineID, clipID: fixture.clipID, maskID: mask)
    }

    @Test func eachDrawingIsFoundOnceWithHowLongItIsHeld() async throws {
        let fixture = try await InkFixture()
        defer { fixture.cleanUp() }
        let (project, mask, _) = try masked(fixture)
        let drawings = MaskDrawings()
        defer { drawings.stop() }
        drawings.follow(subject(project, fixture, mask))
        try await waitUntil("the drawings to be found") { drawings.isDone }
        #expect(drawings.all.map(\.start) == [time(0), time(3), time(6)])
        #expect(drawings.all.map(\.frames) == [3, 3, 3])
        #expect(drawings.all.map(\.number) == [1, 2, 3])

        drawings.show(time(4))
        #expect(drawings.current == time(3))
        drawings.show(time(8))
        #expect(drawings.current == time(6))
    }

    /// Playing needs the decoder, so the looking waits and then goes on.
    @Test func lookingWaitsWhilePlaying() async throws {
        let fixture = try await InkFixture()
        defer { fixture.cleanUp() }
        let (project, mask, _) = try masked(fixture)
        let drawings = MaskDrawings()
        defer { drawings.stop() }
        drawings.isPaused = true
        drawings.follow(subject(project, fixture, mask))
        try await waitUntil("the mask to be taken") { drawings.version > 0 }
        #expect(drawings.all.isEmpty)
        drawings.isPaused = false
        try await waitUntil("the drawings to be found") { drawings.isDone }
        #expect(drawings.all.count == 3)
    }

    /// An edit of the mask draws the pictures again, tinted where it cuts
    /// now, and keeps the drawings found.
    @Test func anEditOfTheMaskOnlyDrawsThePicturesAgain() async throws {
        let fixture = try await InkFixture()
        defer { fixture.cleanUp() }
        var (project, mask, part) = try masked(fixture)
        let drawings = MaskDrawings()
        defer { drawings.stop() }
        drawings.follow(subject(project, fixture, mask))
        try await waitUntil("the drawings to be found") { drawings.isDone }
        let version = drawings.version
        let before = try #require(await drawings.picture(at: time(3)))
        #expect(before.height == Int(MaskDrawings.pixels))
        /// How much redder than green the picture's corner is.
        func red(_ image: CGImage) throws -> Int {
            let picture = try #require(SubjectPicture(image)), at = (4 * picture.width + 4) * 4
            return Int(picture.pixels[at + 2]) - Int(picture.pixels[at + 1])
        }
        #expect(try red(before) > 60)

        project.editEffect(part, ofClip: fixture.clipID, in: fixture.timelineID) { $0.enabled = false }
        drawings.follow(subject(project, fixture, mask))
        try await waitUntil("the pictures to be out of date") { drawings.version > version }
        #expect(drawings.isDone)
        #expect(drawings.all.count == 3)
        // The last one stays up until the new one is there.
        #expect(drawings.kept(at: time(3)) === before)
        let after = try #require(await drawings.picture(at: time(3)))
        #expect(try red(after) < 30)
    }

    @Test func aRedrawnShapeIsMarkedOnItsOwnDrawing() async throws {
        let fixture = try await InkFixture()
        defer { fixture.cleanUp() }
        var (project, _, part) = try masked(fixture)
        let frame = time(1), starts = [time(0), time(3), time(6)]
        func marked() throws -> [Bool] {
            let clip = try #require(project.clipAndLayer(fixture.clipID, in: fixture.timelineID)?.clip)
            let effect = try #require(clip.effect(id: part))
            return starts.indices.map {
                clip.hasShape(effect, ofItsOwnFrom: starts[$0], to: $0 + 1 < starts.count ? starts[$0 + 1] : nil, frame: frame)
            }
        }
        #expect(try marked() == [false, false, false])
        project.redrawShape(of: part, at: time(6), ofClip: fixture.clipID, in: fixture.timelineID)
        // The first holds what it had, until the one redrawn.
        #expect(try marked() == [true, false, true])
    }
}
