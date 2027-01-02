import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Which of the viewer's tools the Mask Designer leaves, and what they make
/// there (docs/mask-designer.md, "Starting a mask").
@MainActor
struct MaskToolsTests {
    private func designing(brushesMask: Bool = false) -> ViewerDesigning {
        ViewerDesigning(mask: PenTool.DesignedMask(clipID: UUID(), maskID: UUID()), brushesMask: brushesMask)
    }

    @Test func onlyWhatMakesOrChangesAPartIsOffered() {
        let canvas = ViewerCanvasState()
        #expect(ViewerTool.allCases.allSatisfy(canvas.offers))
        canvas.pick(.shape)
        canvas.designing = designing()
        #expect(canvas.tool == .arrow, "a shape would be a clip of its own")
        #expect(ViewerTool.allCases.filter(canvas.offers) == [.arrow, .pen, .trace, .marquee, .lasso])
        canvas.pick(.tape)
        #expect(canvas.tool == .arrow)
        // The brush is a Subject Mask's.
        canvas.designing.brushesMask = true
        canvas.pick(.brush)
        #expect(canvas.tool == .brush)
        canvas.designing.brushesMask = false
        #expect(canvas.tool == .arrow)
    }

    /// Painting shows what it changes: the designer goes to Over Picture,
    /// which is never the project's.
    @Test func paintingShowsTheMatteOverThePicture() {
        let canvas = ViewerCanvasState(), design = MaskDesign(clipID: UUID(), maskID: UUID())
        canvas.designing = ViewerDesigning(mask: PenTool.DesignedMask(clipID: design.clipID, maskID: design.maskID), design: design)
        canvas.paintWithBrush()
        #expect(canvas.tool == .arrow && design.view == .result, "no Subject Mask is picked")
        canvas.designing.brushesMask = true
        for view in SubjectMaskView.allCases {
            canvas.pick(.arrow)
            design.view = view
            canvas.paintWithBrush()
            #expect(canvas.tool == .brush && design.view == .overlay)
        }
    }

    @Test func drawingAddsUntilTheDesignerCloses() {
        let canvas = ViewerCanvasState()
        #expect(canvas.maskJoin == nil && canvas.pen.mode == .shape)
        canvas.designing = designing()
        #expect(canvas.maskJoin == .add && canvas.pen.mode == .mask)
        // Another part picked isn't another opening.
        canvas.maskJoin = .subtract
        canvas.designing.brushesMask = true
        #expect(canvas.maskJoin == .subtract)
        canvas.pick(.lasso)
        canvas.designing = ViewerDesigning()
        #expect(canvas.maskJoin == nil && canvas.pen.mode == .shape && canvas.tool == .arrow)
    }

    /// Every effect that can be a part can be started from, once.
    @Test func everyKindOfPartCanBeMade() {
        let found = MaskMaking.found.compactMap { if case .find(let kind) = $0 { kind } else { nil } }
        #expect(found.count == 4)
        let drawn: [EffectKind] = [.pathMask] + TraceTool.Marquee.Shape.allCases.compactMap(\.kind)
        let all = found + MaskMaking.others + drawn
        #expect(Set(all) == Set(EffectRegistry.current.effects.map(\.kind).filter(\.canBeMaskPart)))
        #expect(all.count == Set(all).count)
    }

    /// The pen's path is a part of the designer's mask with nothing picked.
    @Test func thePenDrawsAPartWithNothingPicked() throws {
        var project = EditingProject.empty
        let id = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: id)
        let placed = try #require(added)
        let made = project.addEffect(.combinedMask, toClip: placed.clipID, in: id)
        let mask = try #require(made)
        var setting = PenTool.Setting(
            timelineID: id, time: .zero, selection: TimelineSelection(timelineID: id, layerID: placed.layerID, timelineClipID: placed.clipID)
        )
        setting.designedMask = PenTool.DesignedMask(clipID: placed.clipID, maskID: mask)
        let begun = try PenTool.begin(.place, on: nil, state: PenState(mode: .mask), in: project, setting).get()
        #expect(begun.project.clipAndLayer(placed.clipID, in: id)?.clip.effect(id: begun.target.effectID)?.part?.mask == mask)
    }
}
