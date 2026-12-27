import SwiftUI

/// The menus for working on a project, between View and Window: Playback,
/// Clip, Timeline, Design and Scripts.
///
/// They are there only while a project is open: over the start sheet they
/// would be five menus of dimmed items. Within them an item that would do
/// nothing now is dimmed, so it can be found; one is left out only where it
/// can never apply to what is in front, such as Record Audio in a pattern.
///
/// While the window in front designs a pattern, a Pattern menu stands in place
/// of Design, whose designers can't open meanwhile, and a Shape menu while
/// the Shape Designer is open.
struct EditorMenus: Commands {
    @ObservedObject private var openProjects = OpenProjects.shared
    @FocusedValue(\.patternActions) private var pattern
    @FocusedValue(\.shapeMenu) private var shapes
    @FocusedValue(\.designActions) private var design
    @FocusedValue(\.clipActions) private var clip
    @FocusedValue(\.newPattern) private var newPattern
    @FocusedValue(\.projectSession) private var session

    private var hasProject: Bool { session.map { !$0.isEmpty } ?? false }

    var body: some Commands {
        if openProjects.hasAny {
            PlaybackCommands()
            ClipCommands()
            TimelineCommands()
            if let pattern, shapes == nil {
                CommandMenu("Pattern") { PatternMenuItems(actions: pattern) }
            }
            if let shapes {
                CommandMenu("Shape") { ShapeMenuItems(menu: shapes) }
            }
            if pattern == nil, shapes == nil {
                CommandMenu("Design") {
                    DesignMenuItems(actions: design, newPattern: hasProject ? newPattern : nil, clip: clip)
                }
            }
            ScriptCommands()
        }
    }
}
