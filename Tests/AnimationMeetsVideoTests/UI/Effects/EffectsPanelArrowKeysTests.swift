import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The arrow keys in the effects panel (`EffectsPanelState.step`).
@MainActor
struct EffectsPanelArrowKeysTests {
    private let state = EffectsPanelState()
    private let color = Effect(kind: .color), move = Effect(kind: .transform)

    private var clip: TimelineClip {
        var clip = TimelineClip(source: .media(UUID()), startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 5, timescale: 1))
        clip.effects = [color, move]
        return clip
    }

    @Test func upAndDownGoThroughTheRowsOnScreen() {
        let rows = state.stopRows(of: clip)
        #expect(rows.first?.id == color.id && rows.count > 3)
        #expect(state.step(by: 1, in: clip)?.id == rows[0].id)
        #expect(state.step(by: 1, in: clip)?.id == rows[1].id)
        #expect(state.selectedEffectID == color.id && state.selectedControlID == rows[1].control)
        // With Shift the rows between are picked too.
        _ = state.step(by: 1, in: clip, extending: true)
        #expect(state.pickedRows.count == 2)
        // No further than the ends.
        for _ in 0..<rows.count + 2 { _ = state.step(by: 1, in: clip) }
        #expect(state.selectedEffectID == move.id)
        #expect((state.selectedControlID ?? move.id) == rows.last?.id)
        // Closed, only its own row is stopped at.
        state.toggleCollapsed(color.id)
        state.toggleCollapsed(move.id)
        #expect(state.stopRows(of: clip).map(\.id) == [color.id, move.id])
    }

    @Test func leftAndRightCloseAndOpen() {
        #expect(state.stepAcross(opening: false, in: clip) == nil)
        state.select(effect: color.id)
        // Into an open one, out of it again, then closed and opened.
        #expect(state.stepAcross(opening: true, in: clip)?.control != nil)
        #expect(state.stepAcross(opening: false, in: clip)?.control == nil)
        #expect(!state.isCollapsed(color.id))
        _ = state.stepAcross(opening: false, in: clip)
        #expect(state.isCollapsed(color.id))
        _ = state.stepAcross(opening: true, in: clip)
        #expect(!state.isCollapsed(color.id) && state.selectedControlID == nil)
    }
}
