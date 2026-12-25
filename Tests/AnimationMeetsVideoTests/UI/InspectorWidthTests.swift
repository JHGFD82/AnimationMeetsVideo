import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// Nothing in the inspector needs more width than the panel has at its
/// narrowest. What did was centered on the panel, so the names ran out past
/// its left edge.
@MainActor
struct InspectorWidthTests {
    /// The room for the groups at the narrowest panel, 280 points, with
    /// scroll bars that always show.
    private static let room: CGFloat = 280 - 16 - 2 * Design.Space.group

    /// How much wider than `width` `view` comes out given it. Under half a
    /// point is none: a row shared by three adds up to a hair over.
    private func excess(of view: some View, in width: CGFloat = room) -> CGFloat {
        let excess = NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: 10_000)).width - width
        return excess < 0.5 ? 0 : excess
    }

    /// The groups for a clip with the shape or text `kind`, set up by `change`.
    private func groups(_ kind: EffectKind, _ change: (inout Effect) -> Void = { _ in }) -> some View {
        var effect = Effect(kind: kind)
        change(&effect)
        let playhead = PlayheadTime(fixed: .zero)
        return VStack {
            if kind == .text {
                TextInspectorGroup(effect: effect, prefix: nil, playhead: playhead, onEdit: { _ in }, onSeek: { _ in })
            } else {
                ShapeInspectorGroup(
                    effect: effect, frameSize: CGSize(width: 1920, height: 1080), playhead: playhead, onEdit: { _ in }, onSeek: { _ in }
                )
            }
            PaintInspectorGroup(effect: effect, title: "Fill & Stroke", playhead: playhead, onEdit: { _ in }, onSeek: { _ in })
        }
    }

    @Test func aShapeFits() {
        let shape = groups(.rectangle) { effect in
            effect.changeControl(.shapeSize) { $0.number = AnimatedValue(ComponentValue(values: [1920.5, 1080.5])) }
            effect.changeControl(.shapePosition) { $0.number = AnimatedValue(ComponentValue(values: [-1920, -1080])) }
            effect.changeControl(.stroke) { $0.enabled = true }
        }
        #expect(excess(of: shape) == 0)
    }

    @Test func aGradientFits() {
        let shape = groups(.ellipse) { effect in
            effect.changeControl(.fill) { $0.setPaint(.linear) }
            effect.changeControl(.stroke) { $0.enabled = true; $0.setPaint(.angular) }
        }
        #expect(excess(of: shape) == 0)
        // And in the panel as wide as it was cut off at.
        #expect(excess(of: shape, in: 300) == 0)
    }

    @Test func aWaveformFits() {
        let waveform = groups(.waveform) { effect in
            effect.changeControl(.waveMode) { $0.choice = WaveformMode.spectrum.rawValue }
            effect.changeControl(.waveShape) { $0.choice = WaveformShape.radial.rawValue }
            effect.changeControl(.waveDraw) { $0.choice = WaveformDraw.bars.rawValue }
        }
        #expect(excess(of: waveform) == 0)
    }

    @Test func textFits() {
        #expect(excess(of: groups(.text)) == 0)
    }

    /// A pattern's own settings, whose rows have a stopwatch, and keyframe
    /// buttons once animated; a new one offers its starters.
    @Test func aPatternFits() throws {
        var project = EditingProject.empty
        let made = project.addNewPattern(like: project.rootTimelineID)
        let id = try #require(made)
        func settings() -> some View {
            PatternInspectorGroups(project: .constant(project), timelineID: id, playhead: PlayheadState(time: .zero), onSeek: { _ in })
        }
        #expect(excess(of: settings()) == 0)
        _ = project.addShapeLayer(.ellipse, to: id)
        project.setLength(ofPattern: id, to: CMTime(value: 5, timescale: 1))
        project.editPattern(id) { pattern in
            pattern.arrange(.brick)
            for kind in [ControlKind.cellSize, .offsetPosition, .offsetRotation] {
                pattern.cell.changeControl(kind) { $0.number.setAnimated(true, at: .zero) }
            }
        }
        #expect(excess(of: settings()) == 0)
    }

    /// Beside its name in a wide row, under it in a narrow one, which is
    /// then taller and no wider than it is given.
    @Test func aRowsControlGoesUnderItsNameWithoutRoomBeside() {
        let row = InspectorRowLayout(least: 100) {
            Color.clear.frame(width: 92, height: 14)
            Color.clear.frame(minWidth: 0, maxWidth: .infinity).frame(height: 22)
            Color.clear.frame(width: 54, height: 18)
        }
        func size(_ width: CGFloat) -> CGSize {
            NSHostingController(rootView: row).sizeThatFits(in: CGSize(width: width, height: 1000))
        }
        // 92 and 54, a space beside each, and the 100.
        #expect(size(254) == CGSize(width: 254, height: 22))
        #expect(size(253) == CGSize(width: 253, height: 18 + Design.Space.tight + 22))
    }
}
