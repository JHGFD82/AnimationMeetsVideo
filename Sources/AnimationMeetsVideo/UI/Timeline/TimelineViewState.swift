import CoreMedia
import SwiftUI

// What `TimelineView` keeps for itself, in groups that change together,
// each one piece of its state. They are values and know nothing of the
// view, so what they decide is tested without it.

/// Which rows the layers show under their clips.
struct RevealedRows: Equatable {
    /// Layers showing a Sound or Music layer's volume, and the parameters
    /// their clips have put in the timeline (docs/parameter-rows.md).
    private(set) var layers: Set<UUID> = []
    /// Layers showing their video clips' linked audio.
    private(set) var linkedAudio: Set<UUID> = []
    /// Layers whose sound shows each channel apart: the clips of sound
    /// layers, or the linked audio lane of video layers.
    private(set) var channels: Set<UUID> = []
    /// U's or UU's filter over the parameter rows, while one is on.
    private(set) var filter: ParameterRowFilter?
    /// When U was last pressed, to tell UU from two presses.
    private var lastFilterPress: Date?

    /// How soon U is pressed again to be UU, in seconds.
    static let doublePress: TimeInterval = 0.4

    /// Whether `layer` shows its parameter rows, if it has any: opened, or
    /// by the filter, which shows them on every layer.
    func showsParameters(of layer: UUID) -> Bool { filter != nil || layers.contains(layer) }

    /// Whether any layer could be showing a volume or parameter row.
    var isAnyShown: Bool { filter != nil || !layers.isEmpty }

    mutating func setShown(_ shown: Bool, of layer: UUID) {
        if shown { layers.insert(layer) } else { layers.remove(layer) }
    }

    mutating func toggleLinkedAudio(of layer: UUID) { linkedAudio.formSymmetricDifference([layer]) }

    mutating func toggleChannels(of layer: UUID) { channels.formSymmetricDifference([layer]) }

    /// U: the animated parameters' rows on every layer, the changed ones'
    /// when pressed again soon, or back to the rows picked.
    mutating func pressFilter(at now: Date = Date()) {
        if filter == .animated, let last = lastFilterPress, now.timeIntervalSince(last) < Self.doublePress {
            filter = .changed
            lastFilterPress = nil
        } else {
            filter = filter == nil ? .animated : nil
            lastFilterPress = now
        }
    }

    /// `filter`, picked by name in the View menu, or none.
    mutating func setFilter(_ filter: ParameterRowFilter?) { self.filter = filter }
}

/// What a drag under way shows across the layers, before it ends and edits
/// the project.
struct TimelineDrags: Equatable {
    struct Layer: Equatable {
        var id: UUID
        var dy: CGFloat
    }

    struct Resize: Equatable {
        var id: UUID
        var startHeight: CGFloat
    }

    struct Pushed: Equatable {
        var layerID: UUID
        var clips: [UUID: PushedClip]
    }

    /// The layer whose header is being dragged, and how far.
    var layer: Layer?
    /// The layer being resized, and its height when the drag began.
    var resize: Resize?
    /// The layer of a clip being dragged, drawn above the others so the
    /// clip stays visible over the layer it is moving to.
    var clipLayerID: UUID?
    /// Clips moving aside for the clip being dragged, by layer.
    var pushed: Pushed?
    /// Where the clips picked together are being dragged, for the rows
    /// to draw them there; nil when no group is being dragged.
    var group: GroupMovePreview?

    /// Where a layer's row is drawn among the others: clips drawn over
    /// another row stay above it, the one being dragged above the rest.
    func zIndex(ofLayer id: UUID) -> Double {
        if clipLayerID == id { return 2 }
        return group?.targets[id] != nil ? 1 : 0
    }
}

/// How a gesture has the areas and the names column while it lasts: written
/// to the defaults once, when it ends.
struct LiveTimelineLayout: Equatable {
    /// The areas while a boundary drag, the layer height slider or a
    /// vertical pinch is under way; nil otherwise.
    var areas: TimelineAreaLayout?
    /// The names column's widths while its edge is dragged.
    var names: NamesColumnWidths?
    /// Area heights when a drag of the boundary between two areas began.
    var boundaryStart: [LayerKind: CGFloat]?
    /// Whether the layer height slider is being dragged. A change without a
    /// drag (VoiceOver, the keyboard) has no end to wait for.
    var isDraggingLayerHeight = false
}

/// The markers of the layer whose beats are shown.
struct ShownBeats {
    private(set) var markers: [BeatMarker] = []
    /// Counts each time `markers` changes, for what is built from them (the
    /// snap targets) to tell they did without comparing every beat.
    private(set) var version: UInt64 = 0

    mutating func show(_ markers: [BeatMarker]) {
        self.markers = markers
        version &+= 1
    }
}

/// The marker being named, and the name typed for it so far.
struct MarkerRenaming: Equatable {
    var marker: PlacedMarker?
    var name = ""

    init(_ marker: PlacedMarker? = nil) {
        self.marker = marker
        name = marker?.name ?? ""
    }

    /// The marker and its new name, unless that is the one it has. An empty
    /// name is one too: the marker goes without.
    var change: (id: PlacedMarker.ID, name: String)? {
        guard let marker else { return nil }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name == marker.name ? nil : (marker.id, name)
    }
}

/// The clip asked for from Find All, as far as the timeline has shown it.
struct ShownFocus: Equatable {
    /// The last one shown, so a redraw doesn't zoom to it again.
    private(set) var shownID: UUID?
    /// The one whose clip is lit, until its light has faded.
    private(set) var lit: TimelineClipFocus?

    func hasShown(_ focus: TimelineClipFocus) -> Bool { shownID == focus.id }

    mutating func show(_ focus: TimelineClipFocus) {
        shownID = focus.id
        lit = focus
    }

    /// Lights up a clip not asked for from Find All, whose own stays as
    /// shown as it was.
    mutating func light(_ focus: TimelineClipFocus) { lit = focus }

    /// The light of `id` has faded; another's stays lit.
    mutating func faded(_ id: UUID) {
        if lit?.id == id { lit = nil }
    }

    mutating func putOut() { lit = nil }
}
