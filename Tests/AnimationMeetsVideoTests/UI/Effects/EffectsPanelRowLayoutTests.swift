import AppKit
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// Where the effects panel puts a Fill's rows in a designer: the color, its
/// type and a gradient's settings, one under another. The editor shows a
/// designer's card in an overlay, where SwiftUI lays views that no stack
/// holds over each other, so the panel is in one here too.
@MainActor
@Suite struct EffectsPanelRowLayoutTests {
    private struct Panel: View {
        let state: ProjectState
        let selection: TimelineSelection
        let effect: UUID
        let effects = EffectsPanelState()
        let playhead = PlayheadState()

        var body: some View {
            Color.clear.overlay {
                EffectsPanel(
                    project: Binding(get: { state.value }, set: { state.value = $0 }), timelineID: selection.timelineID, selection: selection,
                    playhead: playhead, state: effects, onSeek: { _ in }, onSelectTransition: { _ in }, onlyEffect: effect, controlWidth: 400
                )
            }
            .environment(state)
        }
    }

    /// The color wells in the panel, from the top: the Fill's, or its
    /// gradient's picked stop's, and the Stroke's.
    private func wells(in host: NSView) -> [CGRect] {
        func all(_ view: NSView) -> [NSView] { view is NSColorWell ? [view] : view.subviews.flatMap(all) }
        return all(host).filter { !$0.isHiddenOrHasHiddenAncestor }.map { $0.convert($0.bounds, to: host) }.sorted { $0.minY < $1.minY }
    }

    @Test func aFillsRowsAreOneUnderAnother() async throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: main)
        let placed = try #require(added)
        let shape = try #require(project.clipAndLayer(placed.clipID, in: main)?.clip.designedShapes.first).id
        let state = ProjectState(project)
        let selection = TimelineSelection(timelineID: main, layerID: placed.layerID, timelineClipID: placed.clipID)
        let host = NSHostingView(rootView: Panel(state: state, selection: selection, effect: shape))
        host.frame = CGRect(x: 0, y: 0, width: 1000, height: 900)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }

        // The Stroke is two rows under the Fill: its own and the Fill Type's.
        let row = EffectsPanelMetrics.rowHeight
        func strokeIsTwoRowsDown() -> Bool {
            host.layoutSubtreeIfNeeded()
            let wells = wells(in: host)
            return wells.count == 2 && wells[1].midY - wells[0].midY == 2 * row
        }
        try await waitUntil("the Fill Type to have a row of its own", limit: .seconds(10)) { strokeIsTwoRowsDown() }
        let fill = wells(in: host)[0]

        // A gradient's settings go under both, and push the Stroke down.
        state.value.editEffect(shape, ofClip: placed.clipID, in: main) { $0.changeControl(.fill) { $0.setPaint(.linear) } }
        try await waitUntil("the gradient's settings to have room of their own", limit: .seconds(10)) {
            host.layoutSubtreeIfNeeded()
            let wells = wells(in: host)
            return wells.count == 2 && wells[0].minY > fill.midY + 1.5 * row && wells[1].minY > wells[0].maxY + row
        }

        state.value.editEffect(shape, ofClip: placed.clipID, in: main) { $0.changeControl(.fill) { $0.setPaint(nil) } }
        try await waitUntil("the color to come back", limit: .seconds(10)) { strokeIsTwoRowsDown() }
    }
}
