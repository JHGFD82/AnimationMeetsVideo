import SwiftUI

/// What an editor window is for now, and so which of its parts work; the
/// others are dimmed and take no input.
enum WindowMode: Equatable {
    case editing
    /// The Pattern Designer (docs/pattern-designer.md, "The designer"): its
    /// card holds the pattern's timeline in place of the editor's; the viewer,
    /// browser, inspector and effects work on the pattern.
    case designingPattern(UUID)

    /// Whether the header works: which timeline is open, and exporting it.
    var hasHeader: Bool { self == .editing }

    /// The one timeline the window stays on, if it does.
    var timelineID: UUID? {
        guard case .designingPattern(let id) = self else { return nil }
        return id
    }
}

extension EnvironmentValues {
    /// Which window's edits these are (`ProjectState.subscript(from:)`).
    @Entry var editorWindowID: UUID?
}
