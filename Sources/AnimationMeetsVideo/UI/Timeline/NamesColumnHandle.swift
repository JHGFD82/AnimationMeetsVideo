import SwiftUI

/// The strip along the right edge of the timeline's column of names, which
/// resizes it. It lies inside the column, so a press on the tracks beside
/// it is never taken for one on the edge.
struct NamesColumnHandle: View {
    let parent: TimelineView
    /// The whole timeline's width, names and tracks.
    let total: CGFloat

    var body: some View {
        let withRows = parent.showsLayerRows
        PanelResizeHandle(
            width: Binding(
                get: { Double(parent.labelColumnWidth) },
                set: { parent.resizeNamesColumn(to: CGFloat($0), in: total) }
            ),
            minWidth: NamesColumnWidths.minimum(withRows: withRows),
            maxWidth: NamesColumnWidths.maximum(withRows: withRows, in: total),
            edge: .trailing, help: "Drag to resize the layer names",
            onEnded: { parent.commitNamesColumn() }
        )
    }
}

extension TimelineView {
    /// Whether a volume or parameter row is showing. Only a revealed layer
    /// is asked whether it has one, which walks its clips.
    var showsLayerRows: Bool {
        guard !volumeRevealed.isEmpty || parameterFilter != nil else { return false }
        return timeline.layers.contains { showsVolume(of: $0) || showsParameterRows(of: $0) }
    }

    /// The column's widths as shown: those a drag is changing, if any.
    var namesColumnWidths: NamesColumnWidths {
        liveNamesColumn ?? NamesColumnWidths(names: CGFloat(savedNamesWidth), rows: CGFloat(savedRowNamesWidth))
    }

    /// How wide the column of layer names is: wider while a volume or
    /// parameter row is showing, to fit its values.
    var labelColumnWidth: CGFloat { namesColumnWidths.shown(withRows: showsLayerRows) }

    /// Drags the column's edge. The tracks are scrolled by as much in the
    /// same step, so that no frame is drawn with one moved and not the
    /// other, and the playhead, the clips and every other moment stay
    /// where they are in the window.
    func resizeNamesColumn(to width: CGFloat, in total: CGFloat) {
        var widths = namesColumnWidths
        let withRows = showsLayerRows
        widths.resize(to: width, withRows: withRows, in: total)
        namesColumnMoved(to: widths.shown(withRows: withRows), in: total)
        liveNamesColumn = widths
    }

    /// Keeps the widths a drag left, now that it has ended.
    func commitNamesColumn() {
        guard let liveNamesColumn else { return }
        savedNamesWidth = Double(liveNamesColumn.names)
        savedRowNamesWidth = Double(liveNamesColumn.rows)
        self.liveNamesColumn = nil
    }

    /// Keeps the tracks where they are in the window for a column now
    /// `width` wide. Nothing to do when they already are.
    func namesColumnMoved(to width: CGFloat, in total: CGFloat) {
        viewportModel.namesColumnMoved(
            to: width, in: total, durationSeconds: timeline.duration.seconds, frameRate: timeline.frameRate
        )
        geometryStore.namesColumnWidth = width
    }
}
