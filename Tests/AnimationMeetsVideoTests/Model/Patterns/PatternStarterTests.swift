import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Starters (docs/pattern-designer.md).
struct PatternStarterTests {
    @Test(arguments: PatternStarter.allCases) func aStarterFillsAnEmptyPattern(_ starter: PatternStarter) throws {
        var project = EditingProject.empty
        let made = project.addNewPattern(like: project.rootTimelineID)
        let id = try #require(made)
        let started = project.start(id, with: starter)
        #expect(started)
        let pattern = try #require(project.timeline(id: id)), design = starter.design(in: pattern.frameSize)
        // Onto the two layers it had, still one picture.
        #expect(pattern.layers.count == 2 && pattern.layers.allSatisfy { $0.clips.count == 1 })
        #expect(pattern.layers.map(\.cellReach) == [design.isCut ? .cutToCell : .overhangs, .cutToCell])
        #expect(pattern.layers[1].clips[0].effects.map(\.kind) == [.solid])
        #expect(pattern.layers[0].clips[0].effects.count == design.shapes.count)
        #expect(pattern.isOnePicture && project.isStill(pattern))
        #expect(pattern.pattern?.arrangement == design.arrangement)
        let cell = try #require(pattern.pattern?.resolved(at: .zero).cell)
        #expect(CGSize(width: cell.width, height: cell.height) == design.cell)
        // In place of art there already, never.
        let before = project
        let again = project.start(id, with: .bricks)
        #expect(!again)
        #expect(project == before)
    }

    @Test func aStarterLastsAsLongAsThePattern() throws {
        var project = EditingProject.empty
        let made = project.addNewPattern(like: project.rootTimelineID)
        let id = try #require(made)
        project.setLength(ofPattern: id, to: CMTime(value: 2, timescale: 1))
        project.start(id, with: .halftone)
        #expect(project.timeline(id: id)?.duration == CMTime(value: 2, timescale: 1))
    }

    /// Whole pixels and a cell to see, in the smallest and tallest frames.
    @Test(arguments: [CGSize(width: 64, height: 36), CGSize(width: 1080, height: 1920), CGSize(width: 1920, height: 1080), CGSize(width: 7680, height: 4320)])
    func itsEdgesAreOnPixels(_ frame: CGSize) {
        for starter in PatternStarter.allCases {
            let design = starter.design(in: frame)
            #expect(design.cell.width >= 8 && design.cell.height >= 8)
            #expect(design.cell.width == design.cell.width.rounded() && design.cell.height == design.cell.height.rounded())
            #expect(design.shapes.allSatisfy { $0.size.width >= 1 && $0.size.width == $0.size.width.rounded() }, "\(starter.name)")
        }
    }
}
