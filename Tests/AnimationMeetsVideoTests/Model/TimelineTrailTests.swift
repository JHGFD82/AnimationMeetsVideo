import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// What the breadcrumb goes back to, however a timeline came to be shown.
@Suite struct TimelineTrailTests {
    private var project = EditingProject.empty
    private let main: UUID, scene: UUID, detail: UUID

    /// Main embeds Scene, which embeds Detail; Main embeds Detail too, so
    /// that it can be reached by two ways.
    init() {
        func add(_ name: String, to project: inout EditingProject) -> UUID {
            let id = project.addTimeline(name: name, frameSize: CGSize(width: 1920, height: 1080), frameRate: 24, colorSpace: .rec709)
            project.addShapeLayer(.star, to: id)
            return id
        }
        main = project.rootTimelineID
        scene = add("Scene", to: &project)
        detail = add("Detail", to: &project)
        _ = project.embedTimeline(detail, intoTimeline: scene)
        _ = project.embedTimeline(scene, intoTimeline: main)
        _ = project.embedTimeline(detail, intoTimeline: main)
    }

    @Test func steppingInAndOutKeepsTheWayTaken() {
        var trail = TimelineTrail()
        trail.start(at: main, in: project)
        #expect(trail.timelines.isEmpty)
        trail.enter(scene, from: main)
        #expect(trail.arrive(at: scene, from: main, in: project, forDesigner: false) == .stepped)
        trail.enter(detail, from: scene)
        #expect(trail.arrive(at: detail, from: scene, in: project, forDesigner: false) == .stepped)
        // By Scene, though Main holds Detail as well.
        #expect(trail.timelines == [main, scene])
        #expect(trail.leave(to: 0) == main)
        #expect(trail.arrive(at: main, from: detail, in: project, forDesigner: false) == .stepped)
        #expect(trail.timelines.isEmpty)
        #expect(trail.leave(to: 0) == nil)
    }

    @Test func oneChosenElsewhereHasTheTimelinesItIsInside() {
        var trail = TimelineTrail()
        trail.enter(scene, from: main)
        _ = trail.arrive(at: scene, from: main, in: project, forDesigner: false)
        trail.enter(detail, from: scene)
        _ = trail.arrive(at: detail, from: scene, in: project, forDesigner: false)
        // From the browser, not the breadcrumb.
        #expect(trail.arrive(at: main, from: detail, in: project, forDesigner: false) == .chosen)
        #expect(trail.timelines.isEmpty)
        #expect(trail.arrive(at: detail, from: main, in: project, forDesigner: false) == .chosen)
        #expect(trail.timelines == project.containingTimelines(of: detail))
    }

    @Test func thePatternDesignerGivesTheWayBack() {
        var trail = TimelineTrail()
        trail.enter(scene, from: main)
        _ = trail.arrive(at: scene, from: main, in: project, forDesigner: false)
        trail.enter(detail, from: scene)
        _ = trail.arrive(at: detail, from: scene, in: project, forDesigner: false)
        let way = trail.timelines
        #expect(trail.arrive(at: main, from: detail, in: project, forDesigner: true) == .stepped)
        #expect(trail.timelines.isEmpty)
        #expect(trail.arrive(at: detail, from: main, in: project, forDesigner: false) == .stepped)
        #expect(trail.timelines == way)
    }
}
