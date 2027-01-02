import Foundation
import Observation

/// What makes new objects (text, shapes, SVG files), and layers for media
/// dropped or added, asks of the timeline they go in: how it is zoomed,
/// which says how short one may be beside the selected clip, and to show a
/// layer made for one, or one that clips were added to without a drag. One
/// for each editor surface, in its environment.
@MainActor
@Observable
final class NewObjects {
    /// A bar narrower than this on screen goes on a layer of its own.
    static let leastWidth: CGFloat = 50

    /// The timeline's scale, which the timeline shown keeps up to date.
    @ObservationIgnored var pixelsPerSecond: () -> CGFloat? = { nil }

    /// The layer selected by its name in the timeline, which is where a new
    /// object goes with no clip selected.
    @ObservationIgnored var currentLayerID: UUID?

    /// Puts a copy of one of the project's shapes in the design open in the
    /// Shape Designer.
    @ObservationIgnored var addToDesign: ((PlacedShape) -> Void)?
    /// Has no shape picked in that design.
    @ObservationIgnored var deselectInDesign: (() -> Void)?

    /// How long a new clip lasts at least to go on a layer that has others.
    var leastSeconds: Double {
        guard let scale = pixelsPerSecond(), scale > 0 else { return 0 }
        return Double(Self.leastWidth / scale)
    }

    /// A layer for the timeline to scroll to.
    struct Shown: Equatable {
        var id = UUID()
        var layerID: UUID
        /// Whether its row is lit up once scrolled to: nobody was looking
        /// where it went.
        var isLit = false
        /// Whether it goes there smoothly: only up to the top layer.
        var glides = true
    }

    private(set) var toShow: Shown?

    /// Scrolls the timeline to `made`, if it went on a new layer.
    func show(_ made: EditingProject.NewObject) {
        if made.isOnNewLayer { show(layer: made.layerID) }
    }

    func show(layer layerID: UUID) { toShow = Shown(layerID: layerID) }

    /// Shows the layer media went on, if there was none such in `timeline`
    /// as it was before. Media that fits no gap of the layer it is dropped
    /// on goes on a new one at the top, over everything and perhaps
    /// scrolled out of sight, so it is lit up if it was.
    func showMediaLayer(_ layerID: UUID, newTo timeline: Timeline?) {
        guard let timeline, timeline.layer(id: layerID) == nil else { return }
        toShow = Shown(layerID: layerID, isLit: true)
    }

    /// Scrolls the timeline to a layer clips were added on, wherever it is:
    /// lit up if it was out of sight and is new to `timeline`, as it was
    /// before.
    func show(layerAddedTo layerID: UUID, newTo timeline: Timeline? = nil) {
        let isNew = timeline.map { $0.layer(id: layerID) == nil } ?? false
        toShow = Shown(layerID: layerID, isLit: isNew, glides: false)
    }

    /// Shapes go in the design open in the Shape Designer of `graphs`, while
    /// it is open.
    func goInDesigns(of graphs: KeyframeGraphHUDs, canvas: ViewerCanvasState, effects: EffectsPanelState, activePanel: ActivePanel) {
        addToDesign = { shape in
            guard let design = graphs.effectDesign, design.kind == .shape, let timeline = graphs.project.timeline(holdingClip: design.clipID) else { return }
            ShapeDesignActions(
                hud: graphs, key: KeyframeDesignerKey(timelineID: timeline.id, clipID: design.clipID), canvas: canvas, effects: effects
            ).add(shape)
            // On to working on what was added.
            activePanel.current = .sidePanel
            graphs.designerCard?.focus()
        }
        deselectInDesign = {
            guard graphs.effectDesign?.kind == .shape else { return }
            canvas.shapePicks.clear()
            effects.select(effect: nil)
        }
    }
}
