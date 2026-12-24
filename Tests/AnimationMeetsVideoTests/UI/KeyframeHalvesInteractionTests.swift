import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
    /// The halves of a diamond on a cut, with real events: each takes the
    /// presses on its own side.
    @MainActor
    @Suite(.serialized, .eventsOneAtATime, .enabled(if: ProcessInfo.processInfo.environment["UI_EVENTS"] != nil))
    struct KeyframeHalvesInteractionTests {
        final class Record {
            var moves: [(half: KeyframeHalf?, to: Double)] = []
            var seeks: [Double] = []
        }

        private func harness(_ record: Record) -> EventHarness {
            let cut = CMTime(value: 2, timescale: 1)
            return EventHarness(
                KeyframeLane(
                    marks: [.ending, .starting].map { KeyframeMark(time: cut, easedIn: false, easedOut: false, half: $0) },
                    currentTime: .zero, pixelsPerSecond: 50, width: 200, height: 40,
                    snap: { CMTime(seconds: $0.seconds.rounded(), preferredTimescale: 1) },
                    onSeek: { record.seeks.append($0.seconds) },
                    onMove: { mark, to, _ in record.moves.append((mark.half, to.seconds)) },
                    onDelete: { _ in }, onEase: { _, _ in }
                ),
                size: CGSize(width: 200, height: 40)
            )
        }

        @Test func eachHalfIsDraggedByItsOwnSide() async throws {
            let record = Record(), harness = harness(record)
            try await harness.settle()
            try await harness.press(at: CGPoint(x: 96, y: 20), dragTo: CGPoint(x: 46, y: 20))
            harness.mouse(.leftMouseUp, at: CGPoint(x: 46, y: 20))
            try await waitUntil("the move") { record.moves.count == 1 }
            #expect(record.moves.first?.half == .ending)
            #expect(record.moves.first?.to == 1)
        }

        @Test func theOtherHalfToo() async throws {
            let record = Record(), harness = harness(record)
            try await harness.settle()
            try await harness.press(at: CGPoint(x: 104, y: 20), dragTo: CGPoint(x: 154, y: 20))
            harness.mouse(.leftMouseUp, at: CGPoint(x: 154, y: 20))
            try await waitUntil("the move") { record.moves.count == 1 }
            #expect(record.moves.first?.half == .starting)
            #expect(record.moves.first?.to == 3)
        }

        @Test func clickingEitherGoesToTheCut() async throws {
            let record = Record(), harness = harness(record)
            try await harness.settle()
            try await harness.click(at: CGPoint(x: 96, y: 20))
            try await harness.click(at: CGPoint(x: 104, y: 20))
            try await waitUntil("both seeks") { record.seeks.count == 2 }
            #expect(record.seeks == [2, 2])
            #expect(record.moves.isEmpty)
        }
    }
}
