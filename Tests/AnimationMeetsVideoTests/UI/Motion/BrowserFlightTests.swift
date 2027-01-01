import AppKit
import QuartzCore
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// What is added from the browser flying to its clip.
@MainActor
struct BrowserFlightTests {
    private let clip = UUID()
    private static let place = ClipPlace(
        frame: CGRect(x: 300, y: 220, width: 90, height: 40), tracks: CGRect(x: 100, y: 200, width: 500, height: 100)
    )

    /// Two rows of one strip, and under them one of another.
    private func harness() async throws -> StageHarness {
        func strip(_ item: String, _ color: Color) -> some View {
            color.frame(width: 200, height: 40).overlay {
                FilmstripMouseView(item: item, rowOffset: 0, onDown: { _, _ in false }, onPress: { _ in }, dragText: { _, _ in nil })
            }
        }
        let red = Color(.sRGB, red: 1, green: 0, blue: 0), blue = Color(.sRGB, red: 0, green: 0, blue: 1)
        let harness = StageHarness(
            VStack(alignment: .leading, spacing: 10) { strip("first", red); strip("first", red); strip("second", blue) },
            size: CGSize(width: 600, height: 300)
        )
        harness.stage.clipPlace = { [clip] in $0 == clip ? Self.place : nil }
        try await waitUntil("the strips are there") { StripPointer.shared.frame(of: "second", on: harness.stage) != nil }
        return harness
    }

    @Test func aStripIsFoundByWhatItIsOf() async throws {
        let harness = try await harness()
        #expect(StripPointer.shared.frame(of: "first", on: harness.stage) == CGRect(x: 0, y: 0, width: 200, height: 40))
        #expect(StripPointer.shared.frame(of: "second", on: harness.stage) == CGRect(x: 0, y: 100, width: 200, height: 40))
        #expect(StripPointer.shared.frame(of: "third", on: harness.stage) == nil)
        // Another window's strips are its own.
        let other = StageHarness(Color.black, size: CGSize(width: 100, height: 100))
        #expect(StripPointer.shared.frame(of: "first", on: other.stage) == nil)
    }

    @Test func itAddsAtOnceThenFliesAndEnds() async throws {
        let harness = try await harness()
        var added = 0
        BrowserFlight.fly(FlightPicture(tone: .red), from: "first", on: harness.stage, toward: { _ in Self.place.landing }) {
            added += 1
            // It is on its way before the edit, which may take a while.
            #expect(harness.stage.moves.count == 1)
            let timed = harness.stage.moves.first?.layer.sublayers?.first?.animation(forKey: "position") as? CAAnimationGroup
            let position = timed?.animations?.first as? CABasicAnimation
            #expect((position?.toValue as? NSValue)?.pointValue == CGPoint(x: Self.place.landing.midX, y: Self.place.landing.midY))
            return clip
        }
        #expect(added == 1)
        #expect(!harness.stage.moves.isEmpty)
        try await waitUntil("it lands") { harness.stage.moves.isEmpty }
        #expect(added == 1)
    }

    /// Added all the same, whatever there is to fly from or to.
    @Test func itAddsWithNothingToFly() async throws {
        let harness = try await harness()
        var added = 0
        func add(from item: AnyHashable?, on stage: MotionStage?, making made: UUID?) {
            BrowserFlight.fly(FlightPicture(tone: .red), from: item, on: stage, toward: { _ in nil }) {
                added += 1
                return made
            }
        }
        add(from: nil, on: harness.stage, making: clip)
        add(from: "third", on: harness.stage, making: clip)
        add(from: "first", on: nil, making: clip)
        // Refused, and added where the timeline shows no such clip.
        add(from: "first", on: harness.stage, making: nil)
        add(from: "first", on: harness.stage, making: UUID())
        #expect(added == 5)
        var later = false
        MotionStage.afterUpdates(4) { later = true }
        try await waitUntil("the updates after") { later }
        #expect(harness.stage.moves.isEmpty)
    }

    /// A thumbnail sets off from the start of its strip, in its own shape.
    @Test func itStartsAsTheStripsFirstPicture() throws {
        let strip = CGRect(x: 20, y: 30, width: 200, height: 40)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let image = CGContext(
            data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )?.makeImage()
        #expect(image != nil)
        #expect(FlightPicture(image: image, tone: .red).start(in: strip) == CGRect(x: 20, y: 30, width: 80, height: 40))
        #expect(FlightPicture(image: image, tone: .red).start(in: CGRect(x: 0, y: 0, width: 50, height: 40)).width == 50)
    }

    /// Partway, written out with the snapshots.
    @Test func partwayItIsBetweenTheStripAndTheClip() async throws {
        let harness = try await harness()
        let strip = try #require(StripPointer.shared.frame(of: "first", on: harness.stage))
        let picture = FlightPicture(tone: Color(.sRGB, red: 1, green: 0, blue: 0))
        let move = try #require(harness.stage.begin(in: harness.stage.window))
        defer { move.end() }
        let card = FlightCard(picture, from: move.local(strip), on: move)
        card.stand(at: 0.5, to: move.local(Self.place.landing))
        guard let seen = try LayerPictures.picture(of: move.layer, size: move.frame.size) else { return }
        try LayerPictures.keep(seen, "clip-flight-half")
        // From 150 to 295 across, and 110 to 150 down.
        #expect(try seen.shown(x: 222.0 / 600, y: 130.0 / 300).red > 0.8)
        #expect(try seen.shown(x: 100.0 / 600, y: 130.0 / 300).red < 0.1)
        #expect(try seen.shown(x: 222.0 / 600, y: 200.0 / 300).red < 0.1)
    }
}
