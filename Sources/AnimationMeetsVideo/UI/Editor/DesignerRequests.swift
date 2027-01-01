import CoreMedia
import SwiftUI

/// Opens the designers that work on the picture (Mask, Text, Shape,
/// Waveform, Color, Transition) as they are asked for on the timeline
/// shown (`KeyframeGraphHUDs.openMaskDesigner` and the like). Remade as the
/// surface redraws, so it opens them with the project and the timeline
/// shown then.
struct DesignerRequests: ViewModifier {
    @Binding var project: EditingProject
    /// The project for the card, which outlives the redraw it is made in
    /// (see `EditorView.liveProject`).
    let stored: LiveProject
    let timelineID: UUID
    @Binding var selection: TimelineSelection?
    let graphs: KeyframeGraphHUDs
    let effects: EffectsPanelState
    let canvas: ViewerCanvasState
    let playhead: PlayheadState
    let playback: PlaybackModel
    let analysis: AssetAnalysis
    let activePanel: ActivePanel
    let projectState: ProjectState?
    /// Where the viewer and the browser are in the window: the card leaves
    /// the first working, and the Shape Designer the second.
    let viewerFrame: CGRect
    let browserFrame: CGRect
    let scrub: (CMTime) -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: graphs.maskDesignRequest) { _, request in
                if let request, request.key.timelineID == timelineID { openMaskDesigner(request.key, mask: request.mask) }
            }
            .onChange(of: graphs.effectDesignRequest) { _, request in
                if let request, request.key.timelineID == timelineID { openEffectDesigner(request.kind, request.key, effect: request.effect) }
            }
            .onChange(of: graphs.transitionDesignRequest) { _, request in
                if let request, request.key.timelineID == timelineID { openTransitionDesigner(request.key, edge: request.edge) }
            }
    }

    // MARK: - Opening

    /// The Mask Designer on a clip, selected so the viewer's tools draw on
    /// it, with its mask picked so what they draw is a part of it.
    private func openMaskDesigner(_ key: KeyframeDesignerKey, mask maskID: UUID?) {
        guard let found = project.clipAndLayer(key.clipID, in: timelineID), project.hasEffectStack(found.clip), isAllowed(key.clipID) else { return }
        let selected = select(found.clip, on: found.layer)
        let shows = graphs.showMaskDesigner(key, mask: maskID) { design, _ in
            MaskDesigner(hud: graphs, design: design, timelineID: timelineID, effects: effects, canvas: canvas, playhead: playhead) {
                settings(of: design.maskID, selection: selected)
            }
            .environment(graphs)
            .environment(activePanel)
        }
        guard shows, let mask = graphs.maskDesign?.maskID else { return }
        workOnPicture()
        let picked = effects.selectedEffectID
        let isPart = picked.flatMap { project.clipAndLayer(key.clipID, in: timelineID)?.clip.effect(id: $0) }?.part?.mask == mask
        // The selection's change clears what is picked, in its own turn.
        Task { @MainActor in if !isPart || effects.selectedEffectID == nil { effects.select(effect: isPart ? picked : mask) } }
        goInside(found.clip)
    }

    /// The Text Designer, or another that works on one effect of a clip, on
    /// the one named or that it finds, the clip selected for the handles.
    private func openEffectDesigner(_ kind: EffectDesignerKind, _ key: KeyframeDesignerKey, effect named: UUID?) {
        // What is picked as it opens, which selecting the clip clears.
        let picked = named ?? effects.selectedEffectID
        guard let found = project.clipAndLayer(key.clipID, in: timelineID), project.hasEffectStack(found.clip) else { return }
        let worked = kind.effect(in: found.clip, picked: picked)
        guard worked != nil || kind.adds != nil, isAllowed(key.clipID) else { return }
        // The Shape Designer has all of its clip's shapes, and the Color
        // Designer its corrections: open already, they only go to the one
        // named.
        if kind == .shape || kind == .color, let open = graphs.effectDesign, open.kind == kind, open.clipID == key.clipID {
            effects.select(effect: kind.firstPick(in: found.clip, designing: worked ?? open.effectID, picked: picked))
            graphs.designerCard?.focus()
            return
        }
        let before = selection
        let selected = select(found.clip, on: found.layer)
        let width = kind == .shape ? ShapeDesigner<EffectsPanel>.controlWidth : EffectsPanelMetrics.labelWidth
        func settings(of shown: UUID) -> EffectsPanel { self.settings(of: shown, selection: selected, controlWidth: width) }
        let shows = graphs.showEffectDesigner(kind, key, effect: worked) { effectID, _ in
            Group {
                switch kind {
                case .text:
                    TextDesigner(hud: graphs, key: key, textID: effectID, effects: effects, playhead: playhead, settings: settings)
                case .shape:
                    ShapeDesigner(hud: graphs, key: key, effects: effects, canvas: canvas, playhead: playhead, settings: settings)
                case .waveform:
                    WaveformDesigner(hud: graphs, key: key, waveID: effectID, effects: effects, settings: settings)
                case .color:
                    ColorDesigner(hud: graphs, key: key, colorID: effectID, effects: effects, canvas: canvas, settings: settings)
                }
            }
            .environment(graphs)
            .environment(activePanel)
        }
        guard shows, let effectID = graphs.effectDesign?.effectID else { return }
        workOnPicture(withBrowser: kind == .shape)
        let first = kind.firstPick(in: found.clip, designing: effectID, picked: picked)
        if before != selected { effects.open(effect: first, on: selected) } else { effects.select(effect: first) }
        if kind == .shape { canvas.shapePicks.click(first) } else { canvas.shapePicks.clear() }
        goInside(found.clip)
    }

    /// The Transition Designer on the transition at an end of a clip: the
    /// one named, or picked on the timeline, or the one there is. Open on
    /// the clip already, it only turns to that one.
    private func openTransitionDesigner(_ key: KeyframeDesignerKey, edge named: TransitionEdge?) {
        let picked = named ?? (selection?.timelineClipID == key.clipID ? selection?.transitionEdge : nil)
        guard let found = project.clipAndLayer(key.clipID, in: timelineID), let edge = found.clip.designedTransition(picked: picked),
              isAllowed(key.clipID)
        else { return }
        select(found.clip, on: found.layer, edge: edge)
        let shows = graphs.showTransitionDesigner(key, edge: edge) { _ in
            TransitionDesigner(hud: graphs, key: key, canvas: canvas, sceneTracks: { [analysis] in analysis.tracks })
                .environment(graphs)
                .environment(activePanel)
        }
        guard shows else { return }
        workOnPicture()
        // Where there is something of it to see.
        if let span = project.transitionSpan(at: edge, of: key.clipID, in: timelineID), playhead.time < span.start || playhead.time >= span.end {
            scrub(project.timeline(id: timelineID)?.snappedToFrame(span.middle) ?? span.middle)
        }
    }

    // MARK: - Steps they share

    /// Whether the clip may be edited, saying so when it is locked.
    private func isAllowed(_ clipID: UUID) -> Bool {
        guard projectState?.lockedClipIDs.contains(clipID) == true else { return true }
        projectState?.onRefused(.lockedClip)
        return false
    }

    /// Selects the clip to work on, or a transition of it, with the graphs
    /// on the project as it is and the viewer on all of its effects.
    @discardableResult
    private func select(_ clip: TimelineClip, on layer: TimelineLayer, edge: TransitionEdge? = nil) -> TimelineSelection {
        graphs.update(project: project)
        effects.showUpTo = nil
        let selected = TimelineSelection(timelineID: timelineID, layerID: layer.id, timelineClipID: clip.id, transitionEdge: edge)
        if selection != selected { selection = selected }
        return selected
    }

    /// The effects panel for one effect, in the card.
    private func settings(
        of effectID: UUID, selection: TimelineSelection, controlWidth: CGFloat = EffectsPanelMetrics.labelWidth
    ) -> EffectsPanel {
        EffectsPanel(
            // Read through the graphs' project, which says when it
            // changed: the card's content isn't the surface's.
            project: Binding(get: { [graphs, stored] in _ = graphs.project; return stored.read() }, set: { [stored] in stored.write($0) }),
            timelineID: timelineID, selection: selection, playhead: playhead, state: effects,
            onSeek: scrub, onSelectTransition: { _ in }, playback: playback, onlyEffect: effectID, controlWidth: controlWidth,
            sceneTracks: { [analysis] in analysis.tracks }
        )
    }

    /// Leaves the viewer lit and live over the card that just opened, and
    /// the browser as well or not; nil leaves what the card has of it.
    private func workOnPicture(withBrowser: Bool? = nil) {
        graphs.designerCard?.liveFrame = viewerFrame
        if let withBrowser { graphs.designerCard?.assetsFrame = withBrowser ? browserFrame : .null }
        activePanel.current = .viewer
    }

    /// The playhead goes inside the clip, or there is nothing to work on.
    private func goInside(_ clip: TimelineClip) {
        guard playhead.time < clip.startOffset || playhead.time >= clip.endOffset else { return }
        let frame = project.timeline(id: timelineID)?.frameDuration ?? .zero
        scrub(playhead.time < clip.startOffset ? clip.startOffset : CMTimeSubtract(clip.endOffset, frame))
    }
}
