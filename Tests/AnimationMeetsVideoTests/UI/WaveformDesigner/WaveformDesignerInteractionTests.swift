import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// The Waveform Designer's charts, with real events (see `EventHarness`;
/// run with `UI_EVENTS=1`).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct WaveformDesignerInteractionTests {
    @MainActor
    private final class Rig {
        let state: ProjectState
        let hud = KeyframeGraphHUDs()
        let key: KeyframeDesignerKey
        let waveID: UUID

        init(_ graph: WaveformGraph) throws {
            var fixture = try WaveformFixture()
            fixture.edit { graph.apply(to: &$0) }
            key = fixture.key
            waveID = fixture.waveID
            state = ProjectState(fixture.project)
            hud.update(project: fixture.project)
            hud.onEdit = { [weak self] change in
                guard let self else { return }
                change(&state.value)
                hud.update(project: state.value)
            }
        }

        func values(_ kind: ControlKind) -> [Double] {
            state.value.clipAndLayer(key.clipID, in: key.timelineID)?.clip.effect(id: waveID)?.control(kind)?.values(at: .zero) ?? []
        }
    }

    private static let size = CGSize(width: 400, height: 200)
    /// Inside the axes, as both charts lay it out.
    private static func plot(top: CGFloat) -> CGRect { CGRect(x: 34, y: top, width: 354, height: 200 - top - 18) }

    @Test func thePostsAndTheFloorAreDragged() async throws {
        let rig = try Rig(.bars)
        let harness = EventHarness(WaveformSoundChart(hud: rig.hud, key: rig.key, waveID: rig.waveID, heard: nil), size: Self.size)
        try await harness.settle(300)
        let plot = Self.plot(top: 22)
        func x(_ hertz: Double) -> CGFloat { plot.minX + plot.width * WaveformSoundChart.across(hertz) }
        func y(_ decibels: Double) -> CGFloat { plot.maxY - plot.height * WaveformSoundChart.up(decibels) }
        // The low post, to 200 Hz.
        try await harness.press(at: CGPoint(x: x(20), y: plot.minY + 20), dragTo: CGPoint(x: x(200), y: plot.minY + 20))
        harness.mouse(.leftMouseUp, at: CGPoint(x: x(200), y: plot.minY + 20))
        try await harness.settle(200)
        var range = rig.values(.waveFrequencies)
        #expect(range.count == 2 && abs(range[0] - 200) < 12 && range[1] == 20_000)
        // The Floor, from -80 to -40.
        try await harness.press(at: CGPoint(x: plot.midX, y: y(-80)), dragTo: CGPoint(x: plot.midX, y: y(-40)))
        harness.mouse(.leftMouseUp, at: CGPoint(x: plot.midX, y: y(-40)))
        try await harness.settle(200)
        #expect(abs((rig.values(.waveFloor).first ?? 0) + 40) < 2)
        // The arrows go on with it, and Tab goes back round to a post.
        harness.key(code: 126, characters: "\u{F700}")
        try await harness.settle(100)
        #expect(abs((rig.values(.waveFloor).first ?? 0) + 39) < 2)
        harness.key(code: 48, characters: "\u{19}", flags: .shift)
        harness.key(code: 123, characters: "\u{F702}")
        try await harness.settle(100)
        range = rig.values(.waveFrequencies)
        #expect(range.count == 2 && range[1] < 20_000)
    }

    @Test func theReleaseIsDraggedOnItsCurve() async throws {
        let rig = try Rig(.meter)
        rig.hud.onEdit { $0.setNumbers([200], of: .waveRelease, ofEffect: rig.waveID, clip: rig.key.clipID, in: rig.key.timelineID, at: .zero) }
        let harness = EventHarness(WaveformResponseChart(hud: rig.hud, key: rig.key, waveID: rig.waveID), size: Self.size)
        try await harness.settle(300)
        let plot = Self.plot(top: 16)
        let response = WaveformResponse(attack: 0, release: 0.2, hold: 0)
        let from = CGPoint(
            x: plot.minX + plot.width * response.time(of: .release) / response.length, y: plot.maxY - plot.height * response.level(of: .release)
        )
        let to = CGPoint(x: from.x + plot.width * 0.3 / response.length, y: from.y)
        try await harness.press(at: from, dragTo: to)
        harness.mouse(.leftMouseUp, at: to)
        try await harness.settle(200)
        #expect(abs((rig.values(.waveRelease).first ?? 0) - 500) <= 20)
        // An arrow takes it on by a hundredth of a second.
        let dragged = rig.values(.waveRelease).first ?? 0
        harness.key(code: 124, characters: "\u{F703}")
        try await harness.settle(100)
        #expect(rig.values(.waveRelease) == [dragged + 10])
    }
}
}
