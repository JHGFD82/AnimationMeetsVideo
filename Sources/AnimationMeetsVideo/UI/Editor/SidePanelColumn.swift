import CoreMedia
import SwiftUI

/// What the area beside the viewer shows.
enum SidePanelTab: String, CaseIterable, Identifiable {
    case inspector, effects

    var id: Self { self }

    var title: String {
        switch self {
        case .inspector: "Inspector"
        case .effects: "Effects"
        }
    }
}

/// The area beside the viewer: the inspector or the effects panel, under
/// tabs that name them. Each tab keeps its own width.
struct SidePanelColumn: View {
    @Binding var project: EditingProject
    let timelineID: UUID
    @Binding var selection: TimelineSelection?
    /// The clip selected, in this timeline.
    let clip: TimelineClip?
    let playhead: PlayheadState
    let playback: PlaybackModel
    let effects: EffectsPanelState
    let analysis: AssetAnalysis
    let activePanel: ActivePanel
    /// How wide the window is, which the panel takes a share of at most.
    let available: CGFloat
    let onSeek: (CMTime) -> Void
    let onClose: () -> Void

    @AppStorage(Preferences.sidePanelTab) private var tab = SidePanelTab.inspector
    /// Whether the effects panel shows its keyframe lanes; its toggle is on
    /// the tab bar.
    @AppStorage(Preferences.effectsPanelShowsKeyframeLanes) private var showsKeyframeLanes = true
    @AppStorage(Preferences.effectsPanelWidth) private var effectsWidth = 640.0
    @AppStorage(Preferences.inspectorPanelWidth) private var inspectorWidth = 280.0

    /// The narrowest each gets: the effects panel needs room for its lanes
    /// beside its controls, and the inspector for two numbers or a text's
    /// row of alignments (`InspectorWidthTests`).
    private var minWidth: CGFloat { tab == .effects ? 480 : 280 }
    /// The widest, so the viewer keeps room.
    private var maxWidth: CGFloat { available * 0.55 }
    private var width: Binding<Double> { tab == .effects ? $effectsWidth : $inspectorWidth }

    var body: some View {
        VStack(spacing: 0) {
            // The tabs name the panel, so neither panel has a title row of
            // its own; the effects panel's one control rides on the tab bar.
            PanelTabBar(
                tabs: SidePanelTab.allCases, selection: $tab, title: \.title,
                onClose: onClose, closeHelp: "Hide the inspector and effects"
            ) {
                if tab == .effects {
                    Toggle(isOn: $showsKeyframeLanes) { Image(systemName: "timeline.selection") }
                        .toggleStyle(.icon)
                        .help(showsKeyframeLanes ? "Hide the keyframe timeline" : "Show the keyframe timeline")
                        .accessibilityLabel("Keyframe timeline")
                        .accessibilityValue(showsKeyframeLanes ? "Shown" : "Hidden")
                }
            }
            switch tab {
            case .inspector:
                InspectorPanel(
                    project: $project,
                    timelineID: timelineID,
                    selection: selection,
                    info: clip.flatMap { project.resolvedInfo(for: $0) },
                    timelineClip: clip,
                    playhead: playhead,
                    onSeek: onSeek,
                    onDeleteSelection: { selection = nil },
                    sceneTracks: { [analysis] in analysis.tracks }
                )
            case .effects:
                EffectsPanel(
                    project: $project,
                    timelineID: timelineID,
                    selection: selection,
                    playhead: playhead,
                    state: effects,
                    onSeek: onSeek,
                    onSelectTransition: selectTransition,
                    playback: playback,
                    sceneTracks: { [analysis] in analysis.tracks },
                    onEditTransition: { edge in
                        selectTransition(at: edge)
                        tab = .inspector
                    }
                )
            }
        }
        .frame(width: CGFloat(PanelResizeHandle.clamped(width.wrappedValue, min: minWidth, max: maxWidth)))
        .editorPanel(.sidePanel, activePanel)
        .overlay(alignment: .leading) {
            PanelResizeHandle(
                width: width, minWidth: minWidth, maxWidth: maxWidth, edge: .leading,
                help: tab == .effects ? "Drag to resize the effects panel" : "Drag to resize the inspector"
            )
        }
        .grooved(.leading)
    }

    /// Selects the transition at an end of the clip selected.
    private func selectTransition(at edge: TransitionEdge) {
        selection?.transitionEdge = edge
    }
}
