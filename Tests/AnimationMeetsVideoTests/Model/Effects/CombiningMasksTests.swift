import CoreGraphics
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Masks of a stack made one Combined Mask (docs/mask-designer.md, "From a
/// stack and back"). What it draws is in `CombinedMaskDrawingTests`.
@Suite struct CombiningMasksTests {
    private struct Rig {
        var project = EditingProject.empty
        let clipID: UUID
        var id: UUID { project.rootTimelineID }
        var clip: TimelineClip { project.clipAndLayer(clipID, in: id)!.clip }

        init() throws {
            let added = project.addShapeLayer(.rectangle, to: project.rootTimelineID)
            clipID = try #require(added).clipID
        }

        mutating func add(_ kind: String, _ change: (inout Effect) -> Void = { _ in }) throws -> UUID {
            let added = project.addEffect(try #require(EffectKind(rawValue: kind)), toClip: clipID, in: id)
            let made = try #require(added)
            project.editEffect(made, ofClip: clipID, in: id, change)
            return made
        }

        mutating func part(_ mode: MaskCombining, of mask: UUID, within region: UUID? = nil) throws -> UUID {
            let added = project.addMaskPart(.pathMask, mode, to: mask, within: region, ofClip: clipID, in: id)
            return try #require(added)
        }

        mutating func gather(_ ids: [UUID], into mask: UUID? = nil) -> MaskGathering? { project.gatherMasks(ids, into: mask, onClip: clipID, in: id) }
        /// The same on a copy, to look at what it says alone.
        func trying(_ ids: [UUID], into mask: UUID? = nil) -> MaskGathering? {
            var copy = self
            return copy.gather(ids, into: mask)
        }
        func modes(_ mask: UUID) -> [MaskCombining?] { clip.effects.maskParts(of: mask).map { $0.part?.mode } }
        func parts(_ mask: UUID) -> [UUID] { clip.effects.maskParts(of: mask).map(\.id) }
    }

    /// As on a clip with masks drawn as effects, then a Combined Mask.
    @Test func looseMasksJoinTheCombinedMaskAfterItsParts() throws {
        var rig = try Rig()
        let a = try rig.add("pathMask"), b = try rig.add("pathMask"), mask = try rig.add("combinedMask")
        let first = try rig.part(.add, of: mask), second = try rig.part(.add, of: mask), inner = try rig.part(.subtract, of: mask, within: second)
        let gathered = rig.gather(rig.clip.effects.stackMasks.map(\.id))
        let made = try #require(gathered)
        #expect(made.mask == mask)
        #expect(made.isExact)
        #expect(made.left.isEmpty)
        #expect(rig.parts(mask) == [first, second, a, b])
        #expect(rig.modes(mask) == [.add, .add, .intersect, .intersect])
        #expect(rig.clip.effects.maskParts(of: mask, within: second).map(\.id) == [inner])
        #expect(rig.clip.effects.stackMasks.map(\.id) == [mask])
    }

    /// Two whose parts add can't both come first: the second stays apart. One
    /// that only cuts gives its parts, an Add that began it cutting now.
    @Test func combinedMasksJoinWhereTheyCutTheSame() throws {
        var rig = try Rig()
        let cuts = try rig.add("combinedMask")
        _ = try rig.part(.add, of: cuts)
        _ = try rig.part(.subtract, of: cuts)
        let adds = try rig.add("combinedMask")
        _ = try rig.part(.add, of: adds)
        _ = try rig.part(.add, of: adds)
        let gathered = rig.gather([cuts, adds])
        let made = try #require(gathered)
        #expect(made.mask == adds)
        #expect(rig.modes(adds) == [.add, .add, .intersect, .subtract])
        #expect(rig.clip.effect(id: cuts) == nil)
        let more = try rig.add("combinedMask")
        _ = try rig.part(.add, of: more)
        _ = try rig.part(.difference, of: more)
        #expect(!rig.project.canCombineIntoMask([adds, more], onClip: rig.clipID, in: rig.id))
        let loose = try rig.add("ellipseMask")
        let gathered2 = rig.gather([adds, more, loose])
        let again = try #require(gathered2)
        #expect(again.left.count == 1)
        #expect(rig.clip.effects.stackMasks.count == 2)
    }

    /// Named, as the Mask Designer names its own, it is the one that stays,
    /// with the parts that must come first put first.
    @Test func theMaskNamedTakesTheOthers() throws {
        var rig = try Rig()
        let adds = try rig.add("combinedMask")
        let one = try rig.part(.add, of: adds), two = try rig.part(.add, of: adds)
        let loose = try rig.add("pathMask"), mine = try rig.add("combinedMask"), own = try rig.part(.add, of: mine)
        let gathered = rig.gather([adds, loose], into: mine)
        let made = try #require(gathered)
        #expect(made.mask == mine)
        #expect(rig.parts(mine) == [one, two, loose, own])
        #expect(rig.modes(mine) == [.add, .add, .intersect, .intersect])
        #expect(rig.trying([], into: mine) == nil)
    }

    /// What is between them matters where it moves the picture or reads
    /// beside its pixels, not where it only colors it.
    @Test func effectsBetweenAreToldOfWhereTheyShow() throws {
        var rig = try Rig()
        let a = try rig.add("pathMask"), still = try rig.add("transform"), b = try rig.add("pathMask")
        #expect(rig.project.canCombineIntoMask([a, b], onClip: rig.clipID, in: rig.id))
        #expect(rig.trying([a, b])?.passed == [])
        rig.project.editEffect(still, ofClip: rig.clipID, in: rig.id) { $0.changeControl(.rotation) { $0.number.value = ComponentValue(values: [20]) } }
        #expect(rig.trying([a, b])?.passed == [EffectKind.transform.name])
        // Off, it does nothing.
        rig.project.editEffect(still, ofClip: rig.clipID, in: rig.id) { $0.enabled = false }
        #expect(rig.trying([a, b])?.isExact == true)
    }

    /// It goes to the end with less to pass: two masks after a Transform and
    /// one before it.
    @Test func itGoesWhereLeastIsPassed() throws {
        var rig = try Rig()
        let blur = try #require(EffectRegistry.current.effects.map(\.kind).first { $0.category == .blur }).rawValue
        let a = try rig.add("pathMask")
        let soft = try rig.add(blur)
        let b = try rig.add("pathMask")
        let gathered = rig.gather([a, b])
        let made = try #require(gathered)
        #expect(made.passed.count == 1)
        #expect(rig.clip.stackEffects.suffix(2).map(\.id) == [soft, made.mask])
    }

    /// A Restore Lines after a later mask read a picture already cut; one of
    /// the first still reads the same.
    @Test func whatReadsALaterMaskIsToldOf() throws {
        var rig = try Rig()
        let a = try rig.add("pathMask"), b = try rig.add("pathMask"), lines = try rig.add("restoreLines") { $0.against = a }
        #expect(rig.trying([a, b])?.isExact == true)
        rig.project.editEffect(lines, ofClip: rig.clipID, in: rig.id) { $0.against = b }
        let gathered = rig.gather([a, b])
        let made = try #require(gathered)
        #expect(made.readers.count == 1)
        #expect(!made.isExact)
        #expect(made.told?.contains("undo") == true)
        #expect(rig.clip.effect(id: lines)?.against == made.mask)
        // The clip's own drawing stays where it was.
        #expect(rig.clip.effects.first?.kind == .rectangle)
    }

    @Test func whatWasOffStaysOff() throws {
        var rig = try Rig()
        let mask = try rig.add("combinedMask") { $0.enabled = false }
        let part = try rig.part(.add, of: mask), loose = try rig.add("pathMask")
        _ = rig.gather([mask, loose])
        #expect(rig.clip.effect(id: mask)?.enabled == true)
        #expect(rig.clip.effect(id: part)?.enabled == false)
        #expect(rig.clip.effect(id: loose)?.enabled == true)
    }

    @Test func aMaskWithSettingsOfItsOwnSaysSo() throws {
        var rig = try Rig()
        let mask = try rig.add("combinedMask") { $0.changeControl(.maskFeather) { $0.number.value = ComponentValue(values: [12]) } }
        _ = try rig.part(.add, of: mask)
        let loose = try rig.add("pathMask")
        let gathered = rig.gather([loose, mask])
        let made = try #require(gathered)
        #expect(made.sharesSettings)
        #expect(made.told?.contains("settings") == true)
    }

    @Test func whatIsNoMaskIsRefused() throws {
        var rig = try Rig()
        let move = try rig.add("transform"), mask = try rig.add("pathMask"), alone = try rig.add("combinedMask")
        #expect(!rig.project.canCombineIntoMask([move, mask], onClip: rig.clipID, in: rig.id))
        #expect(!rig.project.canCombineIntoMask([], onClip: rig.clipID, in: rig.id))
        #expect(!rig.project.canCombineIntoMask([alone], onClip: rig.clipID, in: rig.id))
        #expect(rig.project.canCombineIntoMask([mask], onClip: rig.clipID, in: rig.id))
    }
}
