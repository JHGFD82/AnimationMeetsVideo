import AppKit
import Testing
@testable import AnimationMeetsVideo

/// How soon a control's help shows.
@Suite struct ToolTipDelayTests {
    @Test func aDelayThePersonChoseIsKept() throws {
        let name = "amv-tooltips-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        ToolTipDelay.install(in: defaults)
        #expect(defaults.integer(forKey: ToolTipDelay.key) == ToolTipDelay.milliseconds)
        defaults.set(900, forKey: ToolTipDelay.key)
        ToolTipDelay.install(in: defaults)
        #expect(defaults.integer(forKey: ToolTipDelay.key) == 900)
    }
}
