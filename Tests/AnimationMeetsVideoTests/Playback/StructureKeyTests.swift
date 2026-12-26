import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// What the viewer's item is built again for (`StructureKey`), and what it
/// draws as it is, with the values patched in (`LiveValues`).
@Suite struct StructureKeyTests {
    private func project() -> (EditingProject, UUID, UUID) {
        var project = EditingProject.empty
        let media = MediaClip(
            name: "m", kind: .video, url: URL(fileURLWithPath: "/tmp/none.mov"), duration: CMTime(value: 4, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        let placed = project.importClip(media, intoTimeline: project.rootTimelineID)!
        return (project, project.rootTimelineID, placed.clipID)
    }

    @Test func effectValuesAndTheAnchorPointKeepTheKey() throws {
        let (before, tl, clip) = project()
        var after = before
        after.editClip(clip, in: tl) { clip in
            clip.anchorPoint = AnimatedValue(Vector2(x: 10, y: -4))
            for effect in clip.effects.indices {
                for index in clip.effects[effect].controls.indices where clip.effects[effect].controls[index].kind == .opacity {
                    clip.effects[effect].controls[index].number = AnimatedValue(ComponentValue(values: [25]))
                }
            }
        }
        #expect(after != before)
        #expect(StructureKey(project: after) == StructureKey(project: before))
        #expect(CompositionKey(project: after) != CompositionKey(project: before))
    }

    /// A file replaced and its change accepted builds the item again, which
    /// is what lets go of the viewer's kept pictures (`ClipPictureCache`):
    /// they are found by the file's path and time, not its contents.
    @Test func anAcceptedChangeToAFileChangesTheKey() throws {
        let (before, _, _) = project()
        let url = FileManager.default.temporaryDirectory.appending(path: "amv-stamp-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(count: 10).write(to: url)
        let first = try #require(FileStamp(url: url))
        try Data(count: 20).write(to: url)
        let second = try #require(FileStamp(url: url))
        #expect(first != second)

        var accepted = before, replaced = before
        accepted.clips[0].acceptedStamp = first
        replaced.clips[0].acceptedStamp = second
        #expect(StructureKey(project: replaced) != StructureKey(project: accepted))
        #expect(StructureKey(project: accepted) == StructureKey(project: accepted))
    }

    @Test func movingRetimingOrRemovingAnEffectChangesIt() throws {
        let (before, tl, clip) = project()
        var moved = before
        moved.editClip(clip, in: tl) { $0.startOffset = CMTime(value: 1, timescale: 1) }
        #expect(StructureKey(project: moved) != StructureKey(project: before))

        var retimed = before
        retimed.editClip(clip, in: tl) { $0.time.speed = AnimatedValue(50) }
        #expect(StructureKey(project: retimed) != StructureKey(project: before))
        #expect(StructureKey(project: retimed).differsOnlyInSpeed(from: StructureKey(project: before)))

        var bare = before
        bare.editClip(clip, in: tl) { $0.effects.removeAll() }
        if bare != before { #expect(StructureKey(project: bare) != StructureKey(project: before)) }
    }

    /// A Transform is folded as the compositor draws, from the patched
    /// values, so a drag in the viewer that adds one is drawn at once.
    @Test func aTransformAddedRemovedOrSwitchedOffKeepsTheKey() {
        let (before, tl, clip) = project()
        var added = before
        added.editClip(clip, in: tl) { clip in
            var transform = Effect(kind: .transform)
            transform.changeControl(.position) { $0.number = AnimatedValue(ComponentValue(values: [40, 0])) }
            clip.effects.append(transform)
        }
        #expect(StructureKey(project: added) == StructureKey(project: before))
        var off = added
        off.editClip(clip, in: tl) { $0.effects[0].enabled = false }
        #expect(StructureKey(project: off) == StructureKey(project: added))
        // Other effects still build the item again.
        var blended = added
        blended.editClip(clip, in: tl) { $0.effects.append(Effect(kind: .blending)) }
        #expect(StructureKey(project: blended) != StructureKey(project: added))
    }

    /// Mono sound panned off center plays from a stereo copy, which the item
    /// is built with; the pan's amount is heard as it plays.
    @Test func aPanOffCenterChangesItAndItsAmountDoesNot() {
        let (before, tl, clip) = project()
        var left = before
        left.editClip(clip, in: tl) { $0.pan = AnimatedValue(-0.5) }
        var further = before
        further.editClip(clip, in: tl) { $0.pan = AnimatedValue(-0.9) }
        #expect(StructureKey(project: left) != StructureKey(project: before))
        #expect(StructureKey(project: left) == StructureKey(project: further))
    }
}
