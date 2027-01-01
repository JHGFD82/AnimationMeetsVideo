import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// Base and Result in the Keyframe Designer, with real clicks (see
/// `EventHarness`; run with `UI_EVENTS=1`).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct KeyframeDesignerBaseEventTests {
    private static let size = CGSize(width: 1000, height: 560)

    @Test func baseIsEditedInTheGraphAndTheResultIsNot() async throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: timelineID)
        let shape = try #require(added)
        let transform = project.addEffect(.transform, toClip: shape.clipID, in: timelineID)
        let transformID = try #require(transform)
        let position = try #require(project.clipAndLayer(shape.clipID, in: timelineID)?.clip.effect(id: transformID)?.control(.position))
        let target = KeyframingTarget.control(effectID: transformID, controlID: position.id)
        let made = project.setKeyframing(.wiggler, driving: target, onClip: shape.clipID, in: timelineID)
        let wigglerID = try #require(made)
        let state = ProjectState(project)
        var refused = 0
        state.onRefused = { _ in refused += 1 }
        let hud = KeyframeGraphHUDs(), focus = KeyframeDesignerFocus(target: target)
        hud.update(project: project)
        hud.onEdit = { change in
            change(&state.value)
            hud.update(project: state.value)
        }
        func base() -> AnimatedValue<ComponentValue>? {
            state.value.clipAndLayer(shape.clipID, in: timelineID)?.clip.effect(id: wigglerID)?.keyframing?.base
        }
        let harness = EventHarness(
            KeyframeDesigner(hud: hud, key: KeyframeDesignerKey(timelineID: timelineID, clipID: shape.clipID), focus: focus, input: GraphInput()),
            size: Self.size
        )
        try await harness.settle(300)
        let plot = CGPoint(x: 640, y: 380)
        func doubleClick() async throws {
            for count in 1...2 {
                harness.mouse(.leftMouseDown, at: plot, clickCount: count)
                harness.mouse(.leftMouseUp, at: plot, clickCount: count)
            }
            try await harness.settle(300)
        }
        // What the Wiggler made stays as it is.
        try await doubleClick()
        #expect(state.value == project)
        refused = 0

        let view = try #require(harness.window.contentView)
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let control = try #require(all(view).compactMap { $0 as? NSSegmentedControl }.first { $0.segmentCount == 2 && $0.label(forSegment: 0) == "Base" })
        #expect(control.isEnabled && !focus.showsBase)
        let frame = control.convert(control.bounds, to: nil)
        try await harness.click(at: CGPoint(x: frame.minX + frame.width / 4, y: view.bounds.height - frame.midY))
        try await harness.settle(300)
        #expect(focus.showsBase)
        try await doubleClick()
        #expect(base()?.keyframes.count == 1)
        #expect(refused == 0)
    }
}
}
