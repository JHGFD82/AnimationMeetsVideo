import AppKit
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// The viewer's controls in a narrow viewer: collected, not squeezed. The
/// time used to wrap onto more lines, which made the rail grow.
@MainActor
struct ViewerControlsTests {
    private func controls(_ tool: ViewerTool = .arrow) -> ViewerControls {
        let project = EditingProject.empty, state = ViewerCanvasState()
        state.pick(tool)
        return ViewerControls(
            playback: PlaybackModel(), hasContent: true, frameRate: 24,
            handles: ViewerHandlesSource(
                project: .constant(project), timelineID: project.rootTimelineID, selection: nil, effectsState: EffectsPanelState(),
                playhead: PlayheadState(), state: state
            ),
            onPlay: {}
        )
    }

    private func width(_ controls: ViewerControls, _ step: ViewerControls.Step) -> CGFloat {
        NSHostingView(rootView: HStack(spacing: Design.Space.group) {
            controls.collected(step, isMeasured: true, memory: nil)
        }.fixedSize()).fittingSize.width
    }

    @Test(arguments: ViewerTool.allCases.filter { $0 != .tape })
    func eachStepIsNoWiderThanTheLast(tool: ViewerTool) {
        let controls = controls(tool)
        let widths = ViewerControls.Step.allCases.map { width(controls, $0) }
        #expect(widths == widths.sorted(by: >), "\(widths)")
        #expect((widths.last ?? 0) < (widths.first ?? 0) / 2, "\(widths)")
    }

    /// Beside the play button and the time, in the narrowest viewer.
    @Test(arguments: ViewerTool.allCases.filter { $0 != .tape })
    func theSmallestStepFitsANarrowViewer(tool: ViewerTool) {
        #expect(width(controls(tool), .smallest) < 120)
    }

    /// The Tool Options are beside every tool that has any, whatever the
    /// width, and not beside the arrow.
    @Test func theOptionsAreBesideTheTools() {
        #expect(!ViewerToolSettings.has(.arrow))
        for tool in ViewerTool.allCases where tool != .arrow && tool != .tape { #expect(ViewerToolSettings.has(tool)) }
    }

    @Test(arguments: [ViewerTool.arrow, .brush, .trace])
    func theRailIsAsTallAtAnyWidth(tool: ViewerTool) {
        let host = NSHostingController(rootView: controls(tool))
        let heights = [900.0, 600, 400, 250, 180].map { host.sizeThatFits(in: CGSize(width: $0, height: 500)).height }
        #expect(Set(heights.map { ($0 * 2).rounded() }).count == 1, "\(heights)")
    }
}
