import AppKit
import QuartzCore
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// The stage moves are shown on: pictures of the window, and that nothing
/// is left over it.
@MainActor
struct MotionStageTests {
    /// Red over blue, each half the height.
    private func harness() -> StageHarness {
        StageHarness(VStack(spacing: 0) { Color(.sRGB, red: 1, green: 0, blue: 0); Color(.sRGB, red: 0, green: 0, blue: 1) }, size: CGSize(width: 200, height: 100))
    }

    @Test func aPictureIsOfThePartAskedFor() throws {
        let harness = harness()
        let picture = try #require(harness.stage.picture(of: CGRect(x: 20, y: 50, width: 60, height: 40)))
        #expect(picture.frame == CGRect(x: 20, y: 50, width: 60, height: 40))
        let below = try picture.image.shown(x: 0.5, y: 0.5)
        #expect(below.blue > 0.8 && below.red < 0.3, "\(below)")

        // From the top: the red half is above.
        let all = try #require(harness.stage.picture(of: CGRect(x: 0, y: 0, width: 200, height: 100)))
        let top = try all.image.shown(x: 0.5, y: 0.25), bottom = try all.image.shown(x: 0.5, y: 0.75)
        #expect(top.red > 0.8 && top.blue < 0.3, "\(top)")
        #expect(bottom.blue > 0.8 && bottom.red < 0.3, "\(bottom)")
    }

    @Test func aPictureIsCutToTheWindow() throws {
        let harness = harness()
        let picture = try #require(harness.stage.picture(of: CGRect(x: 150, y: -20, width: 100, height: 50)))
        #expect(picture.frame == CGRect(x: 150, y: 0, width: 50, height: 30))
        #expect(harness.stage.picture(of: CGRect(x: 300, y: 0, width: 50, height: 50)) == nil)
        #expect(harness.stage.picture(of: .null) == nil)
    }

    /// A picture is of the interface, not of a move over it.
    @Test func aPictureLeavesOutTheMovesOverIt() throws {
        let harness = harness()
        let move = try #require(harness.stage.begin(in: CGRect(x: 0, y: 0, width: 200, height: 100)))
        MotionStage.still { move.layer.backgroundColor = CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1) }
        let picture = try #require(harness.stage.picture(of: CGRect(x: 0, y: 0, width: 200, height: 40)))
        let seen = try picture.image.shown(x: 0.5, y: 0.5)
        #expect(seen.red > 0.8 && seen.green < 0.3, "\(seen)")
        move.end()
    }

    /// What the moves' suites look at them with: a move's layers where the
    /// window has them, and its pictures the right way up.
    @Test func aMoveIsDrawnUpright() throws {
        let harness = harness()
        let picture = try #require(harness.stage.picture(of: CGRect(x: 0, y: 0, width: 200, height: 100)))
        let move = try #require(harness.stage.begin(in: harness.stage.window))
        defer { move.end() }
        MotionStage.still {
            let face = move.face(picture)
            face.frame = CGRect(x: 0, y: 0, width: 100, height: 50)
            move.layer.addSublayer(face)
        }
        guard let seen = try LayerPictures.picture(of: move.layer, size: move.frame.size) else { return }
        try LayerPictures.keep(seen, "stage-upright")
        let top = try seen.shown(x: 0.25, y: 0.125), under = try seen.shown(x: 0.25, y: 0.375), empty = try seen.shown(x: 0.25, y: 0.75)
        #expect(top.red > 0.8 && top.blue < 0.3, "\(top)")
        #expect(under.blue > 0.8 && under.red < 0.3, "\(under)")
        #expect(empty.red < 0.1 && empty.blue < 0.1, "\(empty)")
    }

    @Test func aMoveIsWhereItWasAskedAndGoesWhenEnded() throws {
        let harness = harness()
        let move = try #require(harness.stage.begin(in: CGRect(x: 10, y: 20, width: 50, height: 30)))
        #expect(move.layer.frame == CGRect(x: 10, y: 20, width: 50, height: 30))
        #expect(move.layer.superlayer != nil)
        #expect(move.local(CGRect(x: 15, y: 25, width: 1, height: 1)) == CGRect(x: 5, y: 5, width: 1, height: 1))
        #expect(harness.stage.moves.count == 1)
        move.end()
        move.end()
        #expect(move.layer.superlayer == nil)
        #expect(harness.stage.moves.isEmpty)
    }

    /// One whose change never showed.
    @Test func aMoveLeftOverGoesByItself() async throws {
        let harness = harness()
        #expect(MotionStage().longest == 1.5)
        harness.stage.longest = 0.1
        _ = try #require(harness.stage.begin(in: CGRect(x: 0, y: 0, width: 50, height: 50)))
        try await waitUntil("the move goes") { harness.stage.moves.isEmpty }
    }

    @Test func thereAreNoMovesWithThemOff() {
        let harness = harness()
        harness.stage.allowsMoves = { false }
        #expect(!harness.stage.isReady)
        #expect(harness.stage.begin(in: CGRect(x: 0, y: 0, width: 50, height: 50)) == nil)
        #expect(!MotionStage().isReady)
    }

    @Test func aMoveRunsThenSaysSoUnlessItWasEnded() async throws {
        let harness = harness()
        let rect = CGRect(x: 0, y: 0, width: 50, height: 50)
        let first = try #require(harness.stage.begin(in: rect)), second = try #require(harness.stage.begin(in: rect))
        var done: [String] = []
        first.run(0.05, { first.layer.glide("opacity", from: 1.0, to: 0.5) }, then: { done.append("first") })
        second.run(0.05, { second.layer.glide("opacity", from: 1.0, to: 0.5) }, then: { done.append("second") })
        #expect(first.layer.opacity == 0.5)
        second.end()
        try await waitUntil("the first is done") { !done.isEmpty }
        #expect(done == ["first"])
        first.end()
    }

    @Test func aViewIsFoundWhereItShows() throws {
        let harness = harness()
        let content = try #require(harness.window.contentView)
        #expect(harness.stage.window == CGRect(x: 0, y: 0, width: 200, height: 100))
        // Half of it past the right edge; `NSHostingView` counts from the top.
        let inside = NSView(frame: CGRect(x: 180, y: 10, width: 40, height: 20))
        content.addSubview(inside)
        #expect(harness.stage.shownFrame(of: inside) == CGRect(x: 180, y: 10, width: 20, height: 20))
        #expect(harness.stage.shownFrame(of: NSView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))) == nil)
    }

    @MainActor @Observable
    final class Model { var isGreen = false }

    private struct Shown: View {
        let model: Model
        var body: some View { model.isGreen ? Color(.sRGB, red: 0, green: 1, blue: 0) : Color(.sRGB, red: 1, green: 0, blue: 0) }
    }

    /// A change made before asking is drawn by the time it runs.
    @Test func whatWasChangedIsShownAfterTheUpdate() async throws {
        let model = Model()
        let harness = StageHarness(Shown(model: model), size: CGSize(width: 100, height: 100))
        let rect = CGRect(x: 0, y: 0, width: 100, height: 100)
        #expect(try #require(harness.stage.picture(of: rect)).image.shown(x: 0.5, y: 0.5).red > 0.8)
        var after: StagePicture?
        model.isGreen = true
        MotionStage.afterUpdate { after = harness.stage.picture(of: rect) }
        try await waitUntil("the update") { after != nil }
        let seen = try #require(after).image.shown(x: 0.5, y: 0.5)
        #expect(seen.green > 0.8 && seen.red < 0.3, "\(seen)")
    }
}
