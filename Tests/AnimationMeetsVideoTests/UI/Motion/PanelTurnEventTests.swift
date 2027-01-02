import AppKit
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// The browser turning to a tab clicked in the whole editor (run with
/// `UI_EVENTS=1`).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct PanelTurnEventTests {
    @Test func aTabClickedTurnsTheBrowser() async throws {
        // Wide enough for tabs rather than their menu, on the first of them.
        let defaults = UserDefaults.standard, keys = [Preferences.browserWidth, Preferences.browserTab]
        let remembered = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, remembered) { defaults.set(value, forKey: key) } }
        defaults.set(460.0, forKey: Preferences.browserWidth)
        defaults.removeObject(forKey: Preferences.browserTab)

        let editor = try await MovingEditor(.empty)
        editor.events.keepPicture("panel-turn-editor")
        // On Timelines, well short of the button that imports, whose open
        // panel would end the test process.
        try await editor.events.click(at: CGPoint(x: 125, y: 58))
        try await editor.seesMove("the turn") { $0 is CATransformLayer }
        editor.events.keepPicture("panel-turn-editor-after")
    }
}
}
