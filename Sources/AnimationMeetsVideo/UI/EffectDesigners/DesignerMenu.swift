import CoreMedia
import SwiftUI

/// The designer whose card is over the window in front. The menu bar has a
/// menu for it in place of those for the timeline behind the card
/// (`EditorMenus`).
struct OpenDesigner: Equatable {
    /// "Mask Designer".
    var name: String

    /// "Mask".
    var menuTitle: String { name.replacingOccurrences(of: " Designer", with: "") }
}

/// The ways out of it, as in its title strip. Always equal to another: they
/// act on whatever is open as they run.
struct DesignerExits: Equatable {
    var cancel: () -> Void
    /// Nil where there is more than one way to finish (Beat Match).
    var done: (() -> Void)?

    nonisolated static func == (lhs: DesignerExits, rhs: DesignerExits) -> Bool { (lhs.done == nil) == (rhs.done == nil) }
}

/// The clip's time in a designer over one: its loop, and its ends.
struct DesignerTime: Equatable {
    let hud: KeyframeGraphHUDs
    let key: KeyframeDesignerKey
    var loops: Bool
    var goToEnd: (_ atEnd: Bool) -> Void

    nonisolated static func == (lhs: DesignerTime, rhs: DesignerTime) -> Bool { lhs.key == rhs.key && lhs.loops == rhs.loops }
}

private struct OpenDesignerKey: FocusedValueKey { typealias Value = OpenDesigner }
private struct DesignerExitsKey: FocusedValueKey { typealias Value = DesignerExits }
private struct DesignerTimeKey: FocusedValueKey { typealias Value = DesignerTime }

extension FocusedValues {
    var openDesigner: OpenDesigner? {
        get { self[OpenDesignerKey.self] }
        set { self[OpenDesignerKey.self] = newValue }
    }

    var designerExits: DesignerExits? {
        get { self[DesignerExitsKey.self] }
        set { self[DesignerExitsKey.self] = newValue }
    }

    var designerTime: DesignerTime? {
        get { self[DesignerTimeKey.self] }
        set { self[DesignerTimeKey.self] = newValue }
    }
}

extension View {
    /// Gives the designer's menu these ways out, for a designer in a card
    /// over the editor. Not for the Pattern Designer, which stays open under
    /// another's card: its own would close the pattern from the menu of that.
    func designerExits(_ exits: DesignerExits) -> some View { modifier(DesignerExitsPublisher(exits: exits)) }
}

private struct DesignerExitsPublisher: ViewModifier {
    let exits: DesignerExits
    @Environment(\.isInDraftCard) private var isInCard

    @ViewBuilder
    func body(content: Content) -> some View {
        if isInCard { content.focusedSceneValue(\.designerExits, exits) } else { content }
    }
}

/// What every designer has in its menu: its clip's time, and the ways out.
/// Playing is in Playback, and Undo in Edit, as ever.
struct DesignerMenuItems: View {
    let time: DesignerTime?
    let exits: DesignerExits?

    @AppStorage(Preferences.designersShowBeats) private var showsBeats = true

    var body: some View {
        if let time {
            Toggle("Loop Clip", isOn: Binding(get: { time.loops }, set: { time.hud.setLoops($0, over: time.key) }))
            Button("Go to Clip Start") { MenuKey.unlessTyped { time.goToEnd(false) } }
                .menuKey(.home)
            Button("Go to Clip End") { MenuKey.unlessTyped { time.goToEnd(true) } }
                .menuKey(.end)
        }
        Toggle("Show Beats", isOn: $showsBeats)
        Divider()
        // Their keys are the buttons' in the card (Command-Return and
        // Command-period), which a second taker here would be in the way of.
        if let done = exits?.done { Button("Done", action: done) }
        Button("Cancel") { exits?.cancel() }
            .disabled(exits == nil)
    }
}
