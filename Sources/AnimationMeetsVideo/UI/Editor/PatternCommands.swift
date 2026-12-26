import CoreMedia
import SwiftUI

/// What the Pattern menu shows and does while a window has the Pattern
/// Designer open, published by its bar (`PatternDesignerBar`). Equal to
/// another that shows the same, so an edit of the pattern doesn't rebuild the
/// menu bar.
struct PatternActions: Equatable {
    var design: PatternDesignController
    /// Whether another card works over it, which the menu waits for.
    var isResting: Bool
    var hasRipple: Bool
    var isOnePicture: Bool
    /// Where the playhead is when an item is picked.
    var now: () -> CMTime
    var seek: (CMTime) -> Void

    nonisolated static func == (lhs: PatternActions, rhs: PatternActions) -> Bool {
        lhs.design === rhs.design && lhs.isResting == rhs.isResting
            && lhs.hasRipple == rhs.hasRipple && lhs.isOnePicture == rhs.isOnePicture
    }
}

private struct PatternActionsKey: FocusedValueKey { typealias Value = PatternActions }

extension FocusedValues {
    /// The Pattern Designer's in the window in front; nil while it isn't
    /// open there.
    var patternActions: PatternActions? {
        get { self[PatternActionsKey.self] }
        set { self[PatternActionsKey.self] = newValue }
    }
}

/// The Pattern menu's items: what the buttons of the Pattern Designer's bar
/// do. The menu takes the Design menu's place while the designer is open
/// (`EditorMenus`), since no other designer opens on a pattern's clips from
/// there.
struct PatternMenuItems: View {
    let actions: PatternActions

    var body: some View {
        // Bound straight to the designer, which the menu follows as the
        // bar does.
        @Bindable var design = actions.design
        Group {
            Section("Viewer Shows") {
                ForEach(PatternView.allCases) { view in
                    Toggle(view.name, isOn: Binding(get: { design.view == view }, set: { _ in design.view = view }))
                }
            }
            if actions.hasRipple || !actions.isOnePicture {
                Section("Finished Pattern") {
                    if actions.hasRipple { Toggle("Show Ripple", isOn: $design.seesRipple) }
                    if !actions.isOnePicture { Toggle("Show Last Frame", isOn: $design.showsLastFrame) }
                }
            }
            Divider()
            Button("Fit Cell to Art") { design.fitCell(at: actions.now()) }
                .help("Make the cell the smallest that holds the art shown, with its Spacing, and center it on the art")
            Button(design.checker.isRunning ? "Stop Checking" : "Check for Gaps and Overlaps") {
                if design.checker.isRunning { design.checker.stop() } else { design.check(from: actions.now(), seek: actions.seek) }
            }
            Divider()
            // Their keys are the bar's buttons' own, ⌘Return and ⌘.
            Button("Done") { design.done() }
                .help("Keep the pattern and close")
            Button("Cancel") { design.cancel() }
                .help("Put the pattern back as it was and close")
        }
        .disabled(actions.isResting)
    }
}
