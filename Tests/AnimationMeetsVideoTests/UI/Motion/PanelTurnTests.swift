import AppKit
import QuartzCore
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// Panels turning to the tab picked.
@MainActor
struct PanelTurnTests {
    enum Tab: CaseIterable, Hashable { case red, green, blue }

    /// A panel of three colors under a white bar, 20 points tall.
    @MainActor @Observable
    final class Panel {
        var tab = Tab.red
        @ObservationIgnored let turn = PanelTurn()

        func pick(_ new: Tab, on stage: MotionStage?) {
            turn.go(from: tab, to: new, among: Tab.allCases, on: stage) { tab = new }
        }
    }

    private struct PanelView: View {
        let panel: Panel

        private var color: Color {
            switch panel.tab {
            case .red: Color(.sRGB, red: 1, green: 0, blue: 0)
            case .green: Color(.sRGB, red: 0, green: 1, blue: 0)
            case .blue: Color(.sRGB, red: 0, green: 0, blue: 1)
            }
        }

        var body: some View {
            VStack(spacing: 0) {
                Color.white.frame(height: 20).tabBar(of: panel.turn)
                color
            }
            .turned(by: panel.turn)
        }
    }

    private static let size = CGSize(width: 200, height: 320)

    private func harness() async throws -> (StageHarness, Panel) {
        let panel = Panel()
        let harness = StageHarness(PanelView(panel: panel), size: Self.size)
        try await waitUntil("the panel is laid out") { !panel.turn.panel.isNull && !panel.turn.bar.isNull }
        return (harness, panel)
    }

    // MARK: The cube

    /// Before a turn and after it, the side in front is where the panel is.
    @Test(arguments: [true, false])
    func theSideInFrontIsWhereThePanelIs(_ isForward: Bool) {
        let cube = CubeTurn(width: 300, isForward: isForward)
        for x in [-150.0, -40, 0, 150] {
            #expect(abs(cube.seen(x, on: cube.outgoing, at: 0) - x) < 0.001)
            #expect(abs(cube.seen(x, on: cube.incoming, at: cube.end) - x) < 0.001)
        }
    }

    /// A tab further along comes in from the right, and its near edge stays
    /// against the far one of the side going.
    @Test func theNextSideFollowsTheOneGoing() {
        let forward = CubeTurn(width: 300, isForward: true), back = CubeTurn(width: 300, isForward: false)
        for part in [0.25, 0.5, 0.75] {
            let angle = forward.end * part
            let edge = forward.seen(150, on: forward.outgoing, at: angle)
            #expect(abs(edge - forward.seen(-150, on: forward.incoming, at: angle)) < 0.001)
            #expect(forward.seen(0, on: forward.incoming, at: angle) > forward.seen(0, on: forward.outgoing, at: angle))
            #expect(back.seen(0, on: back.incoming, at: back.end * part) < back.seen(0, on: back.outgoing, at: back.end * part))
        }
    }

    // MARK: Turning

    @Test func theTabChangesAtOnceAndTheTurnEnds() async throws {
        let (harness, panel) = try await harness()
        panel.pick(.blue, on: harness.stage)
        #expect(panel.tab == .blue)
        #expect(panel.turn.isTurning)
        // Under the tab bar, which stays still.
        #expect(harness.stage.moves.first?.frame == CGRect(x: 0, y: 20, width: 200, height: 300))
        try await waitUntil("the turn ends") { !panel.turn.isTurning }
        #expect(harness.stage.moves.isEmpty)
        let seen = try #require(harness.stage.picture(of: panel.turn.panel)).image.shown(x: 0.5, y: 0.5)
        #expect(seen.blue > 0.8, "\(seen)")
    }

    @Test func withoutMovesTheTabOnlyChanges() async throws {
        let (harness, panel) = try await harness()
        panel.pick(.green, on: nil)
        #expect(panel.tab == .green && !panel.turn.isTurning)
        harness.stage.allowsMoves = { false }
        panel.pick(.red, on: harness.stage)
        #expect(panel.tab == .red && !panel.turn.isTurning)
    }

    /// Another tab picked before the first was even drawn, and again.
    @Test func tabsPickedOneAfterTheOtherLeaveNothingBehind() async throws {
        let (harness, panel) = try await harness()
        for tab in [Tab.green, .blue, .green, .red, .blue] {
            panel.pick(tab, on: harness.stage)
            #expect(panel.tab == tab)
            #expect(harness.stage.moves.count <= 1)
        }
        try await waitUntil("the last turn ends") { harness.stage.moves.isEmpty }
        #expect(panel.tab == .blue)
    }

    /// Back to the tab it came from partway, on the same move.
    @Test func goingBackPartwayTurnsItBack() async throws {
        let (harness, panel) = try await harness()
        panel.pick(.green, on: harness.stage)
        let move = try #require(harness.stage.moves.first)
        try await waitUntil("the cube is there") { move.layer.sublayers?.first is CATransformLayer }
        panel.pick(.red, on: harness.stage)
        #expect(panel.tab == .red)
        #expect(harness.stage.moves.first === move)
        #expect(panel.turn.isTurning)
        try await waitUntil("it is back") { harness.stage.moves.isEmpty }
        #expect(panel.tab == .red)
    }

    /// The cube is on its way before the tab changes, whose drawing holds
    /// everything else up.
    @Test func itSetsOffBeforeTheTabChanges() async throws {
        let (harness, panel) = try await harness()
        var wasTurning = false
        panel.turn.go(from: .red, to: .blue, among: Tab.allCases, on: harness.stage) {
            let box = harness.stage.moves.first?.layer.sublayers?.first
            wasTurning = box is CATransformLayer && box?.animationKeys()?.isEmpty == false
            panel.tab = .blue
        }
        #expect(wasTurning)
        try await waitUntil("the turn ends") { harness.stage.moves.isEmpty }
    }

    /// Back and on again before the tab picked was ever drawn: the cube
    /// gets its picture once it is, and it all ends on that tab.
    @Test func goingBackAndOnBeforeItIsDrawnEndsOnTheTabPicked() async throws {
        let (harness, panel) = try await harness()
        for tab in [Tab.blue, .red, .blue] { panel.pick(tab, on: harness.stage) }
        #expect(harness.stage.moves.count == 1)
        try await waitUntil("the turn ends") { harness.stage.moves.isEmpty }
        let seen = try #require(harness.stage.picture(of: panel.turn.panel)).image.shown(x: 0.5, y: 0.5)
        #expect(seen.blue > 0.8, "\(seen)")
    }

    /// The side it turns to is as plain as an empty panel until its
    /// picture is there.
    @Test func theNextSideIsPlainUntilItIsDrawn() async throws {
        let (harness, _) = try await harness()
        let rect = CGRect(x: 0, y: 20, width: 200, height: 300)
        let before = try #require(harness.stage.picture(of: rect))
        let move = try #require(harness.stage.begin(in: rect))
        defer { move.end() }
        let shape = CubeTurn(width: 200, isForward: true)
        let cube = PanelCube(shape, before: before, on: move)
        cube.stand(at: shape.end)
        guard let plain = try LayerPictures.picture(of: move.layer, size: rect.size) else { return }
        let seen = try plain.shown(x: 0.5, y: 0.5)
        #expect(seen.red < 0.3 && seen.red > 0.02, "\(seen)")
    }

    // MARK: Looking

    /// A third of the way from the browser's Assets to Timelines, written
    /// out with the snapshots; here only that both are in sight, going left.
    @Test func bothSidesShowPartway() async throws {
        let (harness, panel) = try await harness()
        let rect = CGRect(x: 0, y: 20, width: 200, height: 300)
        let before = try #require(harness.stage.picture(of: rect))
        panel.pick(.blue, on: nil)
        var after: StagePicture?
        MotionStage.afterUpdate { after = harness.stage.picture(of: rect) }
        try await waitUntil("the other tab") { after != nil }
        let move = try #require(harness.stage.begin(in: rect))
        defer { move.end() }
        let shape = CubeTurn(width: 200, isForward: true)
        let cube = PanelCube(shape, before: before, on: move)
        #expect(!cube.isWhole)
        cube.show(try #require(after))
        #expect(cube.isWhole)
        for (name, part) in [("start", 0.0), ("third", 1.0 / 3), ("end", 1.0)] {
            cube.stand(at: shape.end * part)
            guard let picture = try LayerPictures.picture(of: move.layer, size: rect.size) else { return }
            try LayerPictures.keep(picture, "panel-turn-\(name)")
            let left = try picture.shown(x: 0.1, y: 0.5), right = try picture.shown(x: 0.9, y: 0.5)
            #expect(part == 1 ? left.blue > 0.8 : left.red > 0.3, "\(name): \(left)")
            #expect(part == 0 ? right.red > 0.8 : right.blue > 0.3, "\(name): \(right)")
        }
    }
}
