import SwiftUI

/// The menus for working on a project, between View and Window: Playback,
/// Clip, Timeline, Design and Scripts.
///
/// They are there only while a project is open: over the start sheet they
/// would be five menus of dimmed items. Within them an item that would do
/// nothing now is dimmed, so it can be found; one is left out only where it
/// can never apply to what is in front, such as Record Audio in a pattern.
///
/// Whole menus change with what is worked on (docs/menu-bar.md, "What comes and goes"):
///
/// - While the window in front designs a pattern, a Pattern menu stands in
///   place of Design, whose designers can't open meanwhile.
/// - While a designer's card is over it, one named for the designer stands
///   in place of Clip, Timeline and Design, which act on the timeline
///   behind the card.
/// - While the browser is the active panel, an Asset menu for the footage
///   picked in it stands in place of Clip.
struct EditorMenus: Commands {
    @ObservedObject private var openProjects = OpenProjects.shared
    @FocusedValue(\.patternActions) private var pattern
    @FocusedValue(\.shapeMenu) private var shapes
    @FocusedValue(\.openDesigner) private var designer
    @FocusedValue(\.designerTime) private var designerTime
    @FocusedValue(\.designerExits) private var exits
    @FocusedValue(\.assetMenu) private var assets
    @FocusedValue(\.activePanel) private var activePanel
    @FocusedValue(\.designActions) private var design
    @FocusedValue(\.clipActions) private var clip
    @FocusedValue(\.newPattern) private var newPattern
    @FocusedValue(\.projectSession) private var session

    private var hasProject: Bool { session.map { !$0.isEmpty } ?? false }

    var body: some Commands {
        if openProjects.hasAny {
            PlaybackCommands()
            if let designer {
                CommandMenu(designer.menuTitle) {
                    if let shapes {
                        ShapeMenuItems(menu: shapes)
                        Divider()
                    }
                    DesignerMenuItems(time: designerTime, exits: exits)
                }
            } else {
                if activePanel == .browser, let assets {
                    CommandMenu("Asset") { AssetMenuItems(menu: assets) }
                } else {
                    ClipCommands()
                }
                TimelineCommands()
            }
            if let pattern, designer == nil {
                CommandMenu("Pattern") { PatternMenuItems(actions: pattern) }
            }
            if pattern == nil, designer == nil {
                CommandMenu("Design") {
                    DesignMenuItems(actions: design, newPattern: hasProject ? newPattern : nil, clip: clip)
                }
            }
            ScriptCommands()
        }
    }
}
