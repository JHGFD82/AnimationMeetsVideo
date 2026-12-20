import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// Several rows of the sheet of found credits ticked at once, with real
/// events (see `EventHarness`; run with `UI_EVENTS=1`).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct CreditsFinderInteractionTests {
    /// The middle of each row found, and its checkbox's.
    private static let rows: [CGFloat] = [206, 250, 294]
    private static let text: CGFloat = 400, checkbox: CGFloat = 28

    @MainActor
    private final class Marked {
        var files: Set<UUID>?
    }

    private func sheet(_ marked: Marked) -> (EventHarness, [UUID]) {
        let clips = (1...4).map { episode in
            var clip = MediaClip(
                name: "", kind: .video, url: nil, duration: CMTime(value: 200, timescale: 1),
                frameRate: 24, colorSpace: .rec709, codecName: ""
            )
            clip.info = MediaInfo(series: "Night Shift", season: 1, episode: episode)
            return clip
        }
        let range = CMTimeRange(start: .zero, end: CMTime(value: 90, timescale: 1))
        let search = CreditsSearch(
            kind: .opening, sequence: UUID(), source: clips[0].id, range: range, trace: CreditsTrace(), candidates: []
        )
        let results = clips.dropFirst().map {
            CreditsSearch.Result(id: $0.id, outcome: .found(CreditsMatch(range: range, agreement: .same)))
        }
        let target = CreditsFinderTarget(search: search, findings: CreditsSearch.Findings(range: range, results: results))
        let view = CreditsFinderSheet(
            target: target, clips: Dictionary(uniqueKeysWithValues: clips.map { ($0.id, $0) }), onMark: { marked.files = Set($0.keys) }
        )
        let harness = EventHarness(view.frame(width: 580, height: 520, alignment: .top), size: CGSize(width: 580, height: 520), hearsScrolledTaps: true)
        // Marking dismisses the sheet, which closes the window.
        harness.window.isReleasedWhenClosed = false
        return (harness, results.map(\.id))
    }

    @Test func spaceUnticksTheRowsSelected() async throws {
        let marked = Marked()
        let (harness, ids) = sheet(marked)
        try await harness.settle(400)
        try await harness.click(at: CGPoint(x: Self.text, y: Self.rows[0]))
        try await harness.settle(250)
        try await harness.click(at: CGPoint(x: Self.text, y: Self.rows[1]), flags: .shift)
        try await harness.settle(250)
        harness.key(code: 49, characters: " ")
        try await harness.settle(250)
        harness.key(code: 36, characters: "\r")
        try await harness.settle(250)
        #expect(marked.files == [ids[2]])
    }

    @Test func aCheckboxUnticksTheRowsSelectedWithIt() async throws {
        let marked = Marked()
        let (harness, ids) = sheet(marked)
        try await harness.settle(400)
        try await harness.click(at: CGPoint(x: Self.text, y: Self.rows[1]))
        try await harness.settle(250)
        try await harness.click(at: CGPoint(x: Self.text, y: Self.rows[2]), flags: .command)
        try await harness.settle(250)
        try await harness.click(at: CGPoint(x: Self.checkbox, y: Self.rows[2]))
        try await harness.settle(250)
        harness.key(code: 36, characters: "\r")
        try await harness.settle(250)
        #expect(marked.files == [ids[0]])
    }

    @Test func shiftAndAnArrowSelectOn() async throws {
        let marked = Marked()
        let (harness, ids) = sheet(marked)
        try await harness.settle(400)
        try await harness.click(at: CGPoint(x: Self.text, y: Self.rows[1]))
        harness.key(code: 125, characters: "\u{F701}", flags: .shift)
        try await harness.settle(250)
        harness.key(code: 49, characters: " ")
        try await harness.settle(250)
        harness.key(code: 36, characters: "\r")
        try await harness.settle(250)
        #expect(marked.files == [ids[0]])
    }
}
}
