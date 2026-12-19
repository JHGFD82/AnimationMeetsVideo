import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

private func seconds(_ value: Double) -> CMTime {
    CMTime(seconds: value, preferredTimescale: 600)
}

/// Keyframes a second apart from 0 s, valued as their time.
private func everySecond(_ count: Int) -> AnimatedValue<ComponentValue> {
    AnimatedValue(ComponentValue(values: [0]), keyframes: (0..<count).map {
        Keyframe(time: seconds(Double($0)), value: ComponentValue(values: [Double($0)]))
    })
}

@MainActor
@Suite struct KeyframeGraphCullingTests {
    @Test func indicesAreTheKeyframesInTheStretchEndsIncluded() {
        let keyframes = everySecond(10).keyframes
        #expect(KeyframeGraphLayout.indices(of: keyframes, from: 2, through: 5) == 2..<6)
        #expect(KeyframeGraphLayout.indices(of: keyframes, from: 2.5, through: 4.5) == 3..<5)
        #expect(KeyframeGraphLayout.indices(of: keyframes, from: -3, through: 100) == 0..<10)
        // A stretch between two keyframes, or past them all, has none.
        #expect(KeyframeGraphLayout.indices(of: keyframes, from: 3.2, through: 3.8).isEmpty)
        #expect(KeyframeGraphLayout.indices(of: keyframes, from: 20, through: 30).isEmpty)
        #expect(KeyframeGraphLayout.indices(of: keyframes, from: 5, through: 2).isEmpty)
        #expect(KeyframeGraphLayout.indices(of: [], from: 0, through: 1).isEmpty)
    }

    @Test func keyframeIndicesFollowTheLayoutAcross() {
        let layout = KeyframeGraphLayout(times: 0...10, values: [0...10], plot: CGRect(x: 0, y: 0, width: 100, height: 100))
        // Ten points a second: 25 to 45 points across is 2.5 s to 4.5 s.
        #expect(layout.keyframeIndices(everySecond(10).keyframes, fromX: 25, toX: 45) == 3..<5)
    }

    @Test func aFewKeyframesAPointAreThinned() {
        #expect(!KeyframeGraphLayout.isDense(100, across: 600))
        #expect(!KeyframeGraphLayout.isDense(900, across: 600))
        #expect(KeyframeGraphLayout.isDense(34_560, across: 600))
    }

    /// Thinned, each column keeps how far up and down it goes, so a spike
    /// of one frame still shows, and both ends of the line.
    @Test func thinningKeepsEachColumnsReach() {
        let points = (0..<10_000).map { CGPoint(x: Double($0) / 100, y: $0 == 4321 ? -500 : sin(Double($0)) * 10) }
        let thinned = KeyframeGraphLayout.thinned(points)
        #expect(thinned.count <= 4 * 51)
        #expect(thinned.first == points.first)
        #expect(thinned.last == points.last)
        #expect(thinned.contains(points[4321]))
        #expect(thinned.map(\.x) == thinned.map(\.x).sorted())
        let column = { (points: [CGPoint]) in points.filter { $0.x >= 20 && $0.x < 22 }.map(\.y) }
        #expect(column(thinned).max() == column(points).max())
        #expect(column(thinned).min() == column(points).min())
        #expect(KeyframeGraphLayout.thinned([]).isEmpty)
    }

    @Test func thePresetsTakeTheKeyframeAtThePlayhead() {
        let value = everySecond(5)
        let timeline = EditingProject.empty.timelines[0]
        let axis = ParameterTimeAxis(clip: nil, span: 0...10, frameDuration: timeline.frameDuration)
        let at = { (playhead: Double, selected: SelectionSet<CMTime>) in
            KeyframeGraphView.presetTargets(selected: selected, value: value, axis: axis, timeline: timeline, playhead: seconds(playhead))
        }
        #expect(at(3, SelectionSet()) == [seconds(3)])
        #expect(at(3.5, SelectionSet()).isEmpty)
        // Those selected that are still there, before the playhead's.
        var selected = SelectionSet<CMTime>()
        selected.set([seconds(1), seconds(4), seconds(9)], anchor: seconds(1))
        #expect(at(3, selected) == [seconds(1), seconds(4)])
    }
}
