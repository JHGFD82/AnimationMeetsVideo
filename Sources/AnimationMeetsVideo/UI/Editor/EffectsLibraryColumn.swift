import SwiftUI

/// The Effects Library at the right end of the timeline, as wide as it was
/// dragged.
struct EffectsLibraryColumn: View {
    @Binding var project: EditingProject
    let timelineID: UUID
    let selection: TimelineSelection?
    let effects: EffectsPanelState
    let activePanel: ActivePanel
    /// How wide the window is.
    let available: CGFloat
    let onClose: () -> Void

    @AppStorage(Preferences.effectsLibraryTab) private var tab = EffectsLibraryTab.effects
    @AppStorage(Preferences.effectsLibraryWidth) private var storedWidth = Self.defaultWidth

    static let defaultWidth = 280.0
    private static let minWidth: CGFloat = 220

    /// The widest it gets, so the timeline keeps room.
    private static func maxWidth(in available: CGFloat) -> CGFloat { max(minWidth, available * 0.4) }

    /// Its width: as dragged (`stored`), held to a window that may have
    /// been narrowed since.
    static func width(_ stored: Double, in available: CGFloat) -> CGFloat {
        CGFloat(PanelResizeHandle.clamped(stored, min: minWidth, max: maxWidth(in: available)))
    }

    private var width: CGFloat { Self.width(storedWidth, in: available) }

    var body: some View {
        EffectsLibrary(project: $project, timelineID: timelineID, selection: selection, state: effects, tab: $tab, onClose: onClose)
            .frame(width: width)
            .editorPanel(.effectsLibrary, activePanel)
            .overlay(alignment: .leading) {
                PanelResizeHandle(
                    width: Binding(get: { Double(width) }, set: { storedWidth = $0 }),
                    minWidth: Self.minWidth, maxWidth: Self.maxWidth(in: available),
                    edge: .leading, help: "Drag to resize the effects library"
                )
            }
            .grooved(.leading)
    }
}
