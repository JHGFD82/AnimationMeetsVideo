import CoreMedia
import SwiftUI

/// The pattern's layout, cell, Offset and length beside its timeline in the
/// Pattern Designer, always there whatever is selected, as the inspector's
/// are not.
struct PatternDesignerSettings: View {
    @Binding var project: EditingProject
    let timelineID: UUID
    let playhead: PlayheadState
    let onSeek: (CMTime) -> Void
    @AppStorage(Preferences.patternDesignerSettingsWidth) private var width = 340.0

    private static let widths = (min: CGFloat(330), max: CGFloat(520))
    /// The least the timeline beside it needs for its tools.
    private static let timelineWidth: CGFloat = 920

    /// Whether a window with `room` for the card's row has any for these. In
    /// a narrower one they are in the inspector, while nothing is selected.
    static func fit(in room: CGFloat) -> Bool { room >= timelineWidth + widths.min }

    var body: some View {
        ScrollView {
            PatternInspectorGroups(project: $project, timelineID: timelineID, playhead: playhead, onSeek: onSeek)
                .padding(Design.Space.group)
        }
        .frame(width: CGFloat(PanelResizeHandle.clamped(width, min: Self.widths.min, max: Self.widths.max)))
        .panelSurface(.base)
        .overlay(alignment: .leading) {
            PanelResizeHandle(
                width: $width, minWidth: Self.widths.min, maxWidth: Self.widths.max, edge: .leading, help: "Drag to resize the pattern's settings"
            )
        }
        .grooved(.leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Pattern settings")
    }
}
