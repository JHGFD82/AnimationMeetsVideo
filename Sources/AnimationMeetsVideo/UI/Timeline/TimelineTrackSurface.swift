import CoreMedia
import SwiftUI

/// Everything under the timeline's header: the time rail, the areas, and
/// what is drawn across them. A view of its own so that it, and the views
/// it hands the viewport to, are the ones that follow the zoom and the
/// scroll (`TimelineViewportModel`): a step of a scroll, a pinch or a
/// bounce runs their bodies, not `TimelineView`'s.
struct TimelineTrackSurface: View {
    let parent: TimelineView
    let geometry: GeometryProxy

    var body: some View {
        parent.trackSurface(in: geometry)
    }
}

extension TimelineView {
    @ViewBuilder
    func trackSurface(in geometry: GeometryProxy) -> some View {
        // Read throughout, and each read asks every revealed layer whether
        // it has sound.
        let labelColumnWidth = labelColumnWidth
        let trackWidth = geometry.size.width - labelColumnWidth
        let viewport = viewport(width: trackWidth)
        let scrollbarHeight = viewport.maxScrollX > 0 ? TimelineScrollbar.height : 0
        let shownAreas = shownAreaLayout.shown
        // A groove parts the loop bar from the sections when both show.
        let partsLoopFromSections = shownAreaLayout.hasLoopRow && shownAreaLayout.hasSectionsRow
        // One picture has no time to rule.
        let hasRail = !shownAreaLayout.isOnePicture
        let railHeight = !hasRail ? 0 : rulerHeight + (shownAreaLayout.hasLoopRow ? LoopBar.height : 0)
            + (partsLoopFromSections ? separatorHeight : 0)
            + (shownAreaLayout.hasSectionsRow ? SectionLane.height : 0) + separatorHeight
        // Whatever height the timeline is given goes to the areas,
        // split by their shares: a taller timeline shows more
        // layers, it doesn't make them taller.
        let areasAvailable = max(0, geometry.size.height - railHeight - scrollbarHeight
            - CGFloat(shownAreas.count) * AreaTitleBar.height)
        let areaHeights = shownAreaLayout.heights(splitting: areasAvailable)
        let trackHeight = max(railHeight, geometry.size.height - scrollbarHeight)
        // Once for every area's rows, which compare it to skip
        // redrawing; without where this timeline's clips are, which
        // a row's actions read as they act (`liveSnap`, `resolveMove`).
        // Kept until the project is edited.
        let structure = derived.structure(of: project, withoutClipsIn: timelineID)
        // What edges snap to, built once per edit or zoom, not once per
        // area: it walks every clip and beat. The playhead is read as a
        // drag snaps, so moving it doesn't change what the rows compare.
        let snapKey = SnapKey(
            editCount: project.editCount, timelineID: timelineID, snapping: snapping,
            pixelsPerSecond: viewport.pixelsPerSecond, beatMarkersVersion: beats.version
        )

        VStack(alignment: .leading, spacing: 0) {
            // The time rail: the ruler, the loop bar and the sections
            // under it are one raised assembly, lit along its top, and
            // the only part of the timeline that stands proud of the
            // track area below. Its rows start where the tracks do,
            // however wide it is: centred, they put the ruler's ticks
            // beside the frames they name.
            if hasRail {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 0) {
                        TimelineColumnHeaderRow(height: rulerHeight)
                            .frame(width: labelColumnWidth, alignment: .leading)
                        TimelineRulerLane(parent: self, width: trackWidth)
                    }
                    if shownAreaLayout.hasLoopRow {
                        HStack(spacing: 0) {
                            Text("Loop")
                                .font(Design.Typeface.micro)
                                .foregroundStyle(Design.textTertiary)
                                .padding(.leading, Design.Space.step)
                                .frame(width: labelColumnWidth, height: LoopBar.height, alignment: .leading)
                                .accessibilityHidden(true)
                            TimelineLoopLane(parent: self, width: trackWidth, isSelected: isLoopSelected)
                        }
                    }
                    if partsLoopFromSections {
                        Groove()
                            .frame(height: separatorHeight)
                    }
                    if shownAreaLayout.hasSectionsRow {
                        HStack(spacing: 0) {
                            Text("Sections")
                                .font(Design.Typeface.micro)
                                .foregroundStyle(Design.textTertiary)
                                .padding(.leading, Design.Space.step)
                                .frame(width: labelColumnWidth, height: SectionLane.height, alignment: .leading)
                            TimelineSectionLane(parent: self, width: trackWidth, picks: sectionPicks)
                        }
                    }
                }
                .background(Design.Surface.raised.color)
                .overlay(alignment: .top) { Design.bevelLight.frame(height: 1) }
                Groove()
            }

            // Video, sound and music, top to bottom, each with its
            // own title bar (which resizes it against the area
            // above) and its own vertical scrolling.
            VStack(alignment: .leading, spacing: 0) {
                ForEach(shownAreas) { kind in
                    AreaTitleBar(
                        kind: kind,
                        layerCount: areaLayers(kind).count,
                        isShared: kind == .music && project.timelines.count > 1,
                        labelColumnWidth: labelColumnWidth,
                        isResizable: kind != shownAreas.first,
                        onResize: { dy in
                            let start = liveLayout.boundaryStart ?? areaHeights
                            liveLayout.boundaryStart = start
                            var layout = shownAreaLayout
                            layout.moveBoundary(above: kind, by: dy, from: start, available: areasAvailable)
                            liveLayout.areas = layout
                        },
                        onResizeEnded: {
                            liveLayout.boundaryStart = nil
                            commitLiveAreaLayout()
                        },
                        hasUnusedLayers: !timeline.unusedLayers(kind).isEmpty,
                        onRemoveUnused: { removeUnusedLayers(kind) }
                    )
                    .newLayerDrop(at: NewLayerPlace(kind: kind), edge: layerEdge) { payloads, x in
                        host.dropScenes(payloads, onLayer: nil, at: timeAboveLayers(x, viewport), newLayer: NewLayerPlace(kind: kind))
                    } onDropObjects: { payloads, x in
                        dropObjects(payloads, in: kind, onLayer: nil, end: .top, at: timeAboveLayers(x, viewport))
                    }
                    area(kind, height: areaHeights[kind] ?? 0, viewport: viewport, structure: structure, labelColumnWidth: labelColumnWidth)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .overlay(alignment: .topLeading) {
                if let newLayerHover {
                    NewLayerZone(hover: newLayerHover)
                        .frame(width: labelColumnWidth)
                        .frame(maxHeight: .infinity)
                }
            }
            // The column's width is kept apart from the frame: this runs
            // only when the frame changes, which it doesn't as the column
            // widens, so a width noted here would be left behind.
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { geometryStore.areasFrame = $0 }
            .overlay {
                if shownAreas.isEmpty {
                    Text("Every area is hidden. Show one in View Options.")
                        .font(Design.Typeface.label)
                        .foregroundStyle(Design.textTertiary)
                }
            }

            // Right under the layers, and only while there is
            // something to scroll to.
            if scrollbarHeight > 0 {
                HStack(spacing: 0) {
                    Color.clear.frame(width: labelColumnWidth)
                    TimelineScrollbarLane(parent: self, width: trackWidth)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .topLeading) {
            if hasRail {
                TimelineTrackOverlay(parent: self, width: trackWidth, height: trackHeight, beatMarkersVersion: beats.version)
                    .offset(x: labelColumnWidth)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .topLeading) {
            NamesColumnHandle(parent: self, total: geometry.size.width)
                .offset(x: labelColumnWidth - PanelResizeHandle.thickness)
        }
        .background(
            TimelineInputMonitor(
                onMagnify: { factor, axis, x, pointer in
                    switch axis {
                    case .horizontal:
                        guard x >= labelColumnWidth else { return }
                        zoom(viewport, by: factor, aboutX: x - labelColumnWidth, pinching: true)
                    case .vertical:
                        zoomLayerHeight(by: factor, at: pointer)
                    }
                },
                onScroll: { deltaX, deltaY, flags, x, phase in
                    guard x >= labelColumnWidth else { return false }
                    if flags.contains(.option) {
                        zoom(viewport, by: exp(deltaY * 0.01), aboutX: x - labelColumnWidth)
                        return true
                    }
                    // Also without movement, so a lift lets go of the edge.
                    scrollTracks(by: deltaX, phase: phase, width: viewport.width)
                    return false
                },
                onMagnifyEnded: {
                    viewportModel.zoomBand.endPinch()
                    viewportModel.layerHeightBand.endPinch()
                    commitLiveAreaLayout()
                },
                onHover: { x in skim(atX: x, viewport: viewport) }
            )
        )
        .background(lassoMonitor(viewport: viewport))
        .overlay { LassoOverlay(lasso: lasso) }
        .onChange(of: geometry.size.width - labelColumnWidth, initial: true) { _, width in viewportModel.trackAreaWidth = width }
        // The names column widens while a volume or parameter row shows.
        // Scrolled by as much, the tracks stay where they were in the
        // window, and so does the playhead under the pointer, rather than
        // all of it being pushed right with the column's edge. Narrowing
        // near the start leaves empty room before 0:00 until scrolled.
        // Showing another timeline can change the width too, but that one
        // comes back as it was left, and isn't moved from there. A drag of
        // the column's edge has done this already, in the same step.
        .onChange(of: ShownColumn(timelineID: timelineID, width: labelColumnWidth), initial: true) { before, after in
            if before.timelineID != after.timelineID { viewportModel.namesColumnShown(at: after.width) }
            namesColumnMoved(to: after.width, in: geometry.size.width)
        }
        // Here rather than in `TimelineView`'s body, which would follow
        // the zoom to read it.
        .onChange(of: snapKey, initial: true) { _, key in
            liveSnap.targets = key.snapping
                ? derived.snapTargets(
                    of: project, in: timelineID, live: snapPlayhead,
                    markers: drawnBeats(pixelsPerSecond: key.pixelsPerSecond), markersVersion: key.beatMarkersVersion,
                    pixelsPerSecond: key.pixelsPerSecond
                ) : nil
        }
    }
}

/// The names column's width, and the timeline it is that wide for.
private struct ShownColumn: Equatable {
    var timelineID: UUID
    var width: CGFloat
}

/// What the snap targets are built from. The beat markers go by their
/// version (`ShownBeats.version`), since choosing another
/// beat layer changes them without an edit, and comparing the markers
/// themselves on every scroll step would cost a walk over every beat.
private struct SnapKey: Equatable {
    var editCount: UInt64
    var timelineID: UUID
    var snapping: Bool
    var pixelsPerSecond: CGFloat
    var beatMarkersVersion: UInt64
}

/// The ruler, with the render status along its foot. It reads the zoom
/// and the scroll itself, so they redraw it without its parent.
struct TimelineRulerLane: View {
    let parent: TimelineView
    let width: CGFloat

    var body: some View {
        let model = parent.viewportModel
        let viewport = parent.viewport(width: width)
        TimelineRuler(duration: parent.timeline.duration, frameRate: parent.timeline.frameRate, viewport: viewport)
            .frame(width: viewport.width, height: parent.rulerHeight)
            .overlay(alignment: .bottom) {
                VStack(spacing: 1) {
                    CopyStatusStrip(viewport: viewport)
                    RenderStatusStrip(viewport: viewport)
                }
            }
            .rubberBandStretch(model.zoomBand)
            .rubberBandScroll(model.scrollBand, length: model.trackAreaWidth)
            .clipped()
            .contentShape(Rectangle())
            .gesture(parent.scrubGesture())
            // To VoiceOver the ruler is the playhead:
            // adjusting it steps a frame.
            .accessibilityHidden(true)
            .overlay {
                PlayheadAccessibilityElement(playhead: parent.playhead, frameRate: parent.timeline.frameRate) {
                    parent.stepPlayhead(byFrames: $0)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if !parent.timeline.markers.isEmpty { TimelineMarkerLane(parent: parent, width: width).padding(.bottom, 2) }
            }
    }
}

/// The sections row under the ruler.
struct TimelineSectionLane: View {
    let parent: TimelineView
    let width: CGFloat
    /// The timeline's own state, handed over rather than read from `parent`:
    /// `TimelineView`'s `==` can't tell a change of its state, so with that
    /// alone the lane went on showing the section selected before, or none,
    /// until a clip was selected or let go.
    let picks: SectionPicks

    var body: some View {
        let model = parent.viewportModel
        parent.sectionLane(viewport: parent.viewport(width: width), picks: picks)
            .rubberBandStretch(model.zoomBand)
            .rubberBandScroll(model.scrollBand, length: model.trackAreaWidth)
            .clipped()
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { parent.geometryStore.sectionLane = $0 }
            .onDisappear { parent.geometryStore.sectionLane = .zero }
    }
}

/// What is drawn over every area: the frame grid, the beat markers, the
/// timeline's own markers, the playhead and the skim line.
struct TimelineTrackOverlay: View {
    let parent: TimelineView
    let width: CGFloat
    let height: CGFloat
    /// So that other beats redraw it: they are the timeline's own state, as
    /// `TimelineSectionLane.selectedID` is.
    let beatMarkersVersion: UInt64

    var body: some View {
        let model = parent.viewportModel
        let viewport = parent.viewport(width: width)
        ZStack(alignment: .topLeading) {
            FrameGridOverlay(
                frameRate: parent.timeline.frameRate, markers: parent.beats.markers, framing: parent.project.beatFraming, viewport: viewport,
                rulerHeight: parent.rulerHeight, height: height
            )
            if !parent.beats.markers.isEmpty {
                BeatMarkerOverlay(
                    markers: parent.beats.markers, framing: parent.project.beatFraming, frameRate: parent.timeline.frameRate, viewport: viewport,
                    rulerHeight: parent.rulerHeight, height: height
                )
            }
            if !parent.timeline.markers.isEmpty {
                TimelineMarkerLines(markers: parent.timeline.markers, viewport: viewport, rulerHeight: parent.rulerHeight, height: height)
            }
            // The playhead and the snap line move far more
            // often than anything else here, so they are Core
            // Animation layers rather than SwiftUI shapes.
            PlayheadReader(playhead: parent.playhead) { parked in
                LivePlayheadRail(
                    playback: parent.playback,
                    parked: parked,
                    viewport: viewport,
                    onLeaveView: parent.followsPlayhead && !viewport.isFitted ? { time in parent.page(to: time) } : nil,
                    snapX: model.snapIndicator.map { viewport.x(atSeconds: $0.seconds) },
                    height: height
                )
            }
            TimelineSkimLine(playback: parent.playback, viewport: viewport, height: height)
            TimelinePageBuilder(
                ahead: parent.pageAhead, playback: parent.playback, timeline: parent.timeline,
                viewport: parent.followsPlayhead && !viewport.isFitted ? viewport : nil
            )
        }
        .frame(width: viewport.width, height: height, alignment: .topLeading)
        .rubberBandStretch(model.zoomBand)
        .rubberBandScroll(model.scrollBand, length: model.trackAreaWidth)
        .clipped()
    }
}

/// The scrollbar under the areas.
struct TimelineScrollbarLane: View {
    let parent: TimelineView
    let width: CGFloat

    var body: some View {
        let model = parent.viewportModel
        TimelineScrollbar(viewport: parent.viewport(width: width)) { model.scroll(to: $0) }
    }
}
