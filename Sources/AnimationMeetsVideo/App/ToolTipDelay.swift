import Foundation

/// How long the pointer rests on a control before its help shows. AppKit
/// waits a second and a half, long enough that the help seemed missing.
enum ToolTipDelay {
    static let milliseconds = 350
    /// AppKit's own preference, read once, as its tooltips are first needed.
    static let key = "NSInitialToolTipDelay"

    /// At launch. Registered and not set, so a delay the person has chosen
    /// (`defaults write -g NSInitialToolTipDelay`) stays theirs.
    static func install(in defaults: UserDefaults = .standard) {
        defaults.register(defaults: [key: milliseconds])
    }
}
