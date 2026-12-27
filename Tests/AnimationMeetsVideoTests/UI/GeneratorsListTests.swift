import CoreGraphics
import Testing
@testable import AnimationMeetsVideo

@Suite struct GeneratorsListTests {
    /// The tab counts its own columns, to rule between tiles but not
    /// before a row's first.
    @Test func columnsFitTheWidth() {
        // 12 padding each side; tiles at least 84 wide, 8 apart.
        #expect(GeneratorsList.columnCount(width: 0) == 1)
        #expect(GeneratorsList.columnCount(width: 200) == 2)
        #expect(GeneratorsList.columnCount(width: 300) == 3)
    }

    /// Every generator has a tile, and only one.
    @Test func everyGeneratorIsOnATile() {
        let kinds = NewObjectTile.allCases.flatMap(\.kinds)
        #expect(kinds.count == Set(kinds).count)
        #expect(Set(kinds) == Set(EffectKind.generators))
        #expect(NewObjectTile.shape.dragged == .rectangle)
    }

    /// Each generator but a Solid opens in a designer that works on it.
    @Test func eachGeneratorOpensInItsDesigner() throws {
        #expect(EffectKind.generators.filter { EffectDesignerKind.designing($0) == nil } == [.solid])
        for kind in EffectKind.generators {
            guard let designer = EffectDesignerKind.designing(kind) else { continue }
            var project = EditingProject.empty
            let made = project.addShapeLayer(kind, to: project.rootTimelineID)
            let clipID = try #require(made).clipID
            let clip = try #require(project.clipAndLayer(clipID, in: project.rootTimelineID)?.clip)
            #expect(designer.effect(in: clip) == clip.effects.first?.id, "\(kind.name)")
        }
    }
}
