import SwiftUI

/// Help > Keyboard Shortcuts: every key the editor answers, in one place.
/// They are otherwise found only one at a time, beside the menus' items
/// (`MenuKey`) and in the buttons' tooltips.
///
/// Keep in step with `TimelineView.handleKey`, the Clips list's
/// `handleKey` and the table in docs/accessibility.md.
struct KeyboardShortcutsView: View {
    static let windowID = "keyboard-shortcuts"

    struct Shortcut: Identifiable {
        let keys: String
        let does: String
        var id: String { keys + does }
    }

    struct Group: Identifiable {
        let title: String
        let shortcuts: [Shortcut]
        var id: String { title }
    }

    static let groups: [Group] = [
        Group(title: "Playback and the playhead", shortcuts: [
            Shortcut(keys: "Space", does: "Play or pause, wherever the keys are but a text field"),
            Shortcut(keys: "J K L", does: "Play backward, stop, play forward; J or L again plays faster, up to 8×"),
            Shortcut(keys: "← →", does: "Step a frame; ten with ⇧. With the browser the active panel, its list has the arrows"),
            Shortcut(keys: "↑ ↓", does: "Previous or next edit"),
            Shortcut(keys: "Home End", does: "Go to the start or the end"),
            Shortcut(keys: "C", does: "Loop playback over the loop region; makes one over the selection if there is none"),
            Shortcut(keys: "[ ]", does: "Move the loop region's start or end to the playhead; with the brush picked and the viewer active, its size instead"),
        ]),
        Group(title: "Editing clips", shortcuts: [
            Shortcut(keys: "⌘B", does: "Split the selected clips at the playhead"),
            Shortcut(keys: "⇧⌘B", does: "Split every clip at the playhead"),
            Shortcut(keys: "⌥F", does: "Keep the frame at the playhead as a still in Assets (Add Freeze Frame)"),
            Shortcut(keys: ", .", does: "Nudge the selection a frame; ten with ⇧"),
            Shortcut(keys: "M", does: "Mark the selected clips or section at the playhead, or the timeline with nothing selected; again to take the marker away"),
            Shortcut(keys: "⇧M ⇧⌘M", does: "Go to the next marker, or the one before"),
            Shortcut(keys: "⌥, ⌥.", does: "Move the marker at the playhead a frame; ten with ⇧"),
            Shortcut(keys: "⌥↑ ⌥↓", does: "Move the selected clips up or down a layer, past the last onto a new one"),
            Shortcut(keys: "[ ] \\", does: "With the trim tool: pick the side of the nearest cut before it, after it, or both"),
            Shortcut(keys: ", .", does: "With the trim tool: ripple the side picked or roll the cut a frame, or with none picked slip the selected clip; ten with ⇧"),
            Shortcut(keys: "⌥, ⌥.", does: "With the trim tool: slide the selected clip a frame; ten with ⇧"),
            Shortcut(keys: "⌥ drag", does: "With the trim tool, on a clip's middle: slide it; without ⌥, slip it"),
            Shortcut(keys: ", . ⌥, ⌥.", does: "With the retime tool: retime the selected clip's end a frame, or with ⌥ its start; ten with ⇧"),
            Shortcut(keys: ", . ⌥, ⌥.", does: "With the loop tool: repeat the selected clip a frame further at its end, or with ⌥ at its start; ten with ⇧"),
            Shortcut(keys: "V", does: "Turn the selected clips off or on"),
            Shortcut(keys: "⌫", does: "Delete the selection"),
            Shortcut(keys: "⌘A", does: "Pick every clip of the timeline"),
            Shortcut(keys: "⌘X ⌘C ⌘V ⌘D", does: "Cut, copy, paste at the playhead, duplicate"),
            Shortcut(keys: "Esc", does: "Select nothing; cancel a drag in progress (a clip move, trim, slip, slide, retime or loop, a value, a graph point)"),
        ]),
        Group(title: "Tools and view", shortcuts: [
            Shortcut(keys: "A B T R O", does: "Arrow, blade, trim, retime and loop tools; held, only until let go"),
            Shortcut(keys: "N", does: "Snapping on or off"),
            Shortcut(keys: "= −", does: "Zoom in or out"),
            Shortcut(keys: "\\", does: "Fit the timeline to the window"),
            Shortcut(keys: "⇧L", does: "Show or hide volume rows"),
            Shortcut(keys: "⇧E", does: "Show the selected clip's effects"),
            Shortcut(keys: "⇧F", does: "Show the selected clip's footage in the Clips list"),
        ]),
        Group(title: "Viewer", shortcuts: [
            Shortcut(keys: "H", does: "Show or hide handles on the clip selected in the timeline"),
            Shortcut(keys: "⌘", does: "Pressed during a drag: lift snapping while it is held"),
            Shortcut(keys: "Drag", does: "From the viewer's edge: a guide; off the viewer, removes it"),
            Shortcut(keys: "⌫", does: "On a guide clicked: remove it; the arrows move it"),
            Shortcut(keys: "⌘+ ⌘−", does: "Zoom the viewer in or out"),
            Shortcut(keys: "⌘0", does: "Zoom the viewer to fit"),
            Shortcut(keys: "⇧⌘0", does: "Center the frame in the viewer"),
            Shortcut(keys: "Space", does: "Held with the pointer over the viewer: the hand, which drags the picture; a tap there still plays"),
            Shortcut(keys: "Tab", does: "Viewer, once clicked: pick what the arrows change"),
            Shortcut(keys: "← → ↑ ↓", does: "Viewer, once clicked: nudge it; ten with ⇧, a tenth with ⌥"),
        ]),
        Group(title: "Brush", shortcuts: [
            Shortcut(keys: "[ ]", does: "With the viewer active: make the Subject Mask brush smaller or larger"),
            Shortcut(keys: "⌥ drag", does: "Paint the other way: remove from the mask rather than add, or with ⊖ picked, add"),
        ]),
        Group(title: "Trace", shortcuts: [
            Shortcut(keys: "⇧P", does: "Pick Trace in the viewer; again for the arrow"),
            Shortcut(keys: "Click", does: "Start the outline, or fix a point on it, at a corner or a sharp turn; on the first point, close it"),
            Shortcut(keys: "Double-click", does: "Close the outline straight back to its first point; on the outline shown, end a correction"),
            Shortcut(keys: "Delete", does: "Take back the last point"),
            Shortcut(keys: "Return", does: "While clicking: look for the rest of the outline; then mask what it goes round"),
            Shortcut(keys: "⇧Return", does: "Mask what the outline shown goes round, then look for it on the next drawing"),
            Shortcut(keys: "Esc", does: "Let the points or the outline go; with none, back to the arrow"),
            Shortcut(keys: "[ ]", does: "With the viewer active: the most the brush reaches; it narrows by itself near corners and other lines"),
            Shortcut(keys: "⇧ ⌥ click", does: "Held at the first click: add to the mask picked, take away, or both to intersect"),
        ]),
        Group(title: "Marquee and Lasso", shortcuts: [
            Shortcut(keys: "⇧M ⇧O", does: "Pick Marquee or Lasso in the viewer; again for the arrow"),
            Shortcut(keys: "⇧ drag", does: "Add to the mask picked, with Trace too; ⌥ takes away, both intersect"),
            Shortcut(keys: "⇧", does: "Pressed after a marquee's drag has begun: keep it square"),
            Shortcut(keys: "Return", does: "Marquee: add one in the middle of the frame, to move with the arrows"),
            Shortcut(keys: "Esc", does: "Drop the drag; with none, back to the arrow"),
        ]),
        Group(title: "Shape Tool", shortcuts: [
            Shortcut(keys: "⇧S", does: "Pick the Shape tool in the viewer; again for the arrow"),
            Shortcut(keys: "⇧ ⌥ drag", does: "Keep the shape as wide as it is high; draw it from its middle"),
            Shortcut(keys: "Return", does: "Add one in the middle of the frame, to move with the arrows"),
            Shortcut(keys: "Esc", does: "Drop the drag; with none, back to the arrow"),
        ]),
        Group(title: "Shape Designer", shortcuts: [
            Shortcut(keys: "⌘] ⌘[", does: "Bring the shapes picked forward, or send them backward; ⇧ to the front or the back"),
            Shortcut(keys: "⌥↑ ⌥↓", does: "In the list: the same; without ⌥, pick the shape in front or behind"),
            Shortcut(keys: "⌘X ⌘C ⌘V ⌘D", does: "Cut, copy, paste or duplicate the shapes picked"),
            Shortcut(keys: "⌘A", does: "Pick every shape, or in the viewer every point of a path"),
            Shortcut(keys: "⌫", does: "Delete the shapes picked"),
        ]),
        Group(title: "Designers", shortcuts: [
            Shortcut(keys: "Space J K L", does: "Play or pause; play backward, stop, play forward"),
            Shortcut(keys: "Home End", does: "Go to the start or the end of the clip"),
            Shortcut(keys: "← →", does: "With the viewer active: step a frame; ten with ⇧"),
            Shortcut(keys: "C [ ]", does: "Loop on or off; its start or end to the playhead"),
        ]),
        Group(title: "Pen", shortcuts: [
            Shortcut(keys: "P", does: "Pick the pen in the viewer; again for the arrow"),
            Shortcut(keys: "Return", does: "End the path being drawn (a mask is closed)"),
            Shortcut(keys: "Esc", does: "Cancel the path being drawn; with nothing drawn, back to the arrow"),
            Shortcut(keys: "⌘Return", does: "Add a point after the picked one, or the first at the middle of the frame"),
            Shortcut(keys: "⌥Return", does: "Make the picked point linear or ease"),
            Shortcut(keys: "⇧Return", does: "In a pattern: place a point drawn on the cell's edge again on the other edge"),
            Shortcut(keys: "⌫", does: "Remove the picked points, or the last while drawing"),
            Shortcut(keys: "⌘A", does: "Pick every point of the path, to move them together"),
            Shortcut(keys: "Drag round points", does: "With the arrow: pick the points gone round; ⌘ adds to those picked"),
            Shortcut(keys: "Tab ← → ↑ ↓", does: "Pick a point, and nudge the picked points; ten with ⇧, a tenth with ⌥"),
        ]),
        Group(title: "Keyframes", shortcuts: [
            Shortcut(keys: "F9", does: "Easy ease the keyframes at the playhead"),
            Shortcut(keys: "⇧F9  ⇧⌘F9", does: "Ease in, ease out"),
            Shortcut(keys: "⌃⌥H", does: "Hold the keyframes at the playhead"),
            Shortcut(keys: "← →", does: "Graph's time row, once clicked: move the playhead a frame; ten with ⇧"),
        ]),
        Group(title: "Effects panel", shortcuts: [
            Shortcut(keys: "↑ ↓", does: "Go through the effects and their controls; ⇧ extends the selection"),
            Shortcut(keys: "← →", does: "Close and open an effect, or go out of it and in; move the keyframes picked in its lanes"),
        ]),
        Group(title: "Clips list", shortcuts: [
            Shortcut(keys: "↑ ↓", does: "Move the selection by row, headings included; ⇧ extends it"),
            Shortcut(keys: "← →", does: "Go along a row; close and open a heading, or go out of it and in"),
            Shortcut(keys: "⌥← ⌥→", does: "Skim a frame; ten with ⇧"),
            Shortcut(keys: "J K L", does: "While skimming, play backward, stop, play forward; J or L again plays faster"),
            Shortcut(keys: "I O", does: "Set the start or end of the range, over as many scenes as it takes"),
            Shortcut(keys: "X", does: "Select the whole clip, dropping the range"),
            Shortcut(keys: "Return", does: "Rename the selected clip"),
            Shortcut(keys: "E", does: "Add the selection to the timeline"),
            Shortcut(keys: "⌘A", does: "Select every clip"),
            Shortcut(keys: "⌫", does: "Remove the selected media from the project"),
        ]),
        Group(title: "Clip bin", shortcuts: [
            Shortcut(keys: "← →", does: "Pick the clip before or after and show it, for Space to play; ⇧ extends the selection"),
            Shortcut(keys: "Home End", does: "Pick the first or the last clip"),
            Shortcut(keys: "E", does: "Add the selection to the timeline, taking it out of the bin"),
            Shortcut(keys: "⌘A", does: "Select every clip"),
            Shortcut(keys: "⌫", does: "Remove the selection from the bin"),
            Shortcut(keys: "Esc", does: "Select nothing"),
        ]),
        Group(title: "Project", shortcuts: [
            Shortcut(keys: "⌘N ⌘O", does: "New or open a project"),
            Shortcut(keys: "⌘S ⇧⌘S", does: "Save, save as"),
            Shortcut(keys: "⌘I", does: "Import media"),
            Shortcut(keys: "⌘E", does: "Export the timeline"),
            Shortcut(keys: "⌘J", does: "Project settings"),
            Shortcut(keys: "⌥⌘R", does: "Render now"),
        ]),
        Group(title: "Scripts and expressions", shortcuts: [
            Shortcut(keys: "⌥⌘Y", does: "Open the Python Console"),
            Shortcut(keys: "Return", does: "Console: run the line"),
            Shortcut(keys: "↑ ↓", does: "Console: an earlier or later line"),
            Shortcut(keys: "⌘Return", does: "Expression editor: apply the code"),
            Shortcut(keys: "Esc", does: "Expression editor: put back the applied code; a script or console line running: stop it"),
            Shortcut(keys: "⌘.", does: "Stop a script or console line running"),
        ]),
    ]

    var body: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: Design.Space.sheet, alignment: .topLeading),
                          GridItem(.flexible(), spacing: Design.Space.sheet, alignment: .topLeading)],
                alignment: .leading,
                spacing: Design.Space.sheet
            ) {
                ForEach(Self.groups) { group in
                    section(group)
                }
            }
            .padding(Design.Space.sheet)
        }
        .frame(minWidth: 640, idealWidth: 720, minHeight: 420, idealHeight: 620)
        .background(Design.Surface.floating.color)
        .preferredColorScheme(.dark)
    }

    /// A row's keys with their glyphs named in words, for VoiceOver, which
    /// reads "⇧⌘B" or "= −" badly or not at all: "Shift Command B",
    /// "Equals, Minus". The keys of a row are separated by commas.
    nonisolated static func spokenKeys(_ keys: String) -> String {
        let modifiers: [Character: String] = ["⌘": "Command", "⇧": "Shift", "⌥": "Option", "⌃": "Control"]
        let names = [
            "←": "Left Arrow", "→": "Right Arrow", "↑": "Up Arrow", "↓": "Down Arrow",
            "⌫": "Delete", "Esc": "Escape", ",": "Comma", ".": "Period",
            "=": "Equals", "−": "Minus", "+": "Plus", "\\": "Backslash",
            "[": "Left Bracket", "]": "Right Bracket",
        ]
        return keys.split(separator: " ").map { key in
            var words: [String] = []
            var rest = Substring(key)
            while let first = rest.first, let modifier = modifiers[first] {
                words.append(modifier)
                rest = rest.dropFirst()
            }
            if !rest.isEmpty { words.append(names[String(rest)] ?? String(rest)) }
            return words.joined(separator: " ")
        }
        .joined(separator: ", ")
    }

    private func section(_ group: Group) -> some View {
        VStack(alignment: .leading, spacing: Design.Space.close) {
            Text(group.title)
                .font(Design.Typeface.bodyEmphasis)
                .foregroundStyle(Design.textPrimary)
                .accessibilityAddTraits(.isHeader)
            ForEach(group.shortcuts) { shortcut in
                HStack(alignment: .firstTextBaseline, spacing: Design.Space.step) {
                    Text(shortcut.keys)
                        .font(Design.Typeface.numericSmall)
                        .foregroundStyle(Design.textPrimary)
                        .frame(width: 104, alignment: .trailing)
                    Text(shortcut.does)
                        .font(Design.Typeface.body)
                        .foregroundStyle(Design.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Self.spokenKeys(shortcut.keys) + ", " + shortcut.does.replacingOccurrences(of: "⇧", with: "Shift").replacingOccurrences(of: "⌥", with: "Option"))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
