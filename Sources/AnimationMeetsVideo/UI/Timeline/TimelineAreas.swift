import AppKit
import CoreMedia
import SwiftUI

/// One layer of an area as it is laid out: where it starts, how tall each
/// of its rows is, and what it shows. Worked out once per redraw of the
/// area (`TimelineView.blocks(for:)`), as the header column, the tracks
/// and their drops all lay the layers out alike, and what goes into it
/// (whether a layer has sound, an open joint) walks the layer's clips.
struct LayerBlock: Identifiable {
    let layer: TimelineLayer
    /// Its place among the layers of its area, from the top.
    let index: Int
    /// Where it starts, from the top of its area.
    let top: CGFloat
    let displayName: String
    let clipRowHeight: CGFloat
    /// The incoming clip of the open joint, when it is on this layer.
    let expandedJoint: UUID?
    /// The joining transition whose footage is open on this layer.
    let joint: TransitionJoint?
    /// Whether the open joint has a sound lane, to choose how the sound
    /// crossfades: either clip's sound is still attached to its picture. A
    /// transition of sound has its kind's shape, and no lane.
    let jointHasSound: Bool
    let hasLinkedAudio: Bool
    let showsLinkedAudio: Bool
    let audioLaneHeight: CGFloat
    /// Whether the layer's sound has channels to show apart: sound layers
    /// always, video layers while their linked audio is shown.
    let canShowChannels: Bool
    let showsChannels: Bool
    /// Whether the layer has rows to show: Sound and Music layers have a
    /// layer volume, video layers only their clips'; and any layer whose
    /// clips have put parameters in the timeline.
    let hasProperties: Bool
    let showsVolume: Bool
    /// The parameters its clips have put in the timeline, by effect, and
    /// whether they show (docs/parameter-rows.md).
    let parameterGroups: [ParameterRowGroup]
    let showsParameters: Bool
    /// Whether the layer's clips draw their volume across them: while ⇧L is
    /// on, for every layer with sound.
    let showsVolumeLines: Bool
    /// Everything the layer shows, top to bottom, separator included. The
    /// header column and the track area lay out the same rows, so this is
    /// its height in both.
    let height: CGFloat

    var id: UUID { layer.id }
    var bottom: CGFloat { top + height }
}

/// The timeline's areas: how tall each layer's rows are, and each area's
/// layer headers beside their tracks, scrolling up and down on its own.
extension TimelineView {
    // MARK: - Heights

    /// The layers an area shows, top to bottom.
    func areaLayers(_ kind: LayerKind) -> [TimelineLayer] {
        timeline.layers.filter { $0.kind == kind }
    }

    /// The layers an area shows, top to bottom, laid out.
    func blocks(for kind: LayerKind) -> [LayerBlock] {
        let layout = shownAreaLayout
        let rows = parameterRows
        let selected = selectedClipIDs
        var blocks: [LayerBlock] = []
        var top: CGFloat = 0
        for layer in timeline.layers where layer.kind == kind {
            let layerHeight = layout.height(of: layer.id, kind: layer.kind)
            let expanded = expandedJoint.flatMap { id in layer.clips.contains { $0.id == id } ? id : nil }
            let joint = expanded.flatMap { project.joint(at: $0, in: timelineID, layer: layer.id) }
            let jointHasSound = joint.map {
                !$0.transition.kind.isAudio && (project.playsAudio($0.outgoing) || project.playsAudio($0.incoming))
            } ?? false
            let hasLinkedAudio = project.layerHasLinkedAudio(layer)
            let showsLinkedAudio = revealed.linkedAudio.contains(layer.id) && hasLinkedAudio
            let canShowChannels = layer.kind == .video ? showsLinkedAudio : true
            let showsChannels = revealed.channels.contains(layer.id) && canShowChannels
            // Linked audio is shown under video, at a little over half its
            // height, or tall enough for two channels when they're apart.
            let lane = max(22, (layerHeight * 0.6).rounded())
            let audioLaneHeight = showsChannels ? max(lane, Self.channelBandHeight) * 2 : lane
            let playsAudio = project.layerPlaysAudio(layer)
            let parameterGroups = project.parameterRows(
                on: layer, rows: rows, addsKeyframed: addsKeyframedParameters, selected: selected,
                filter: revealed.filter, frame: timeline.frameSize
            )
            let hasVolume = layer.kind.isAudio && playsAudio
            let hasProperties = hasVolume || !parameterGroups.isEmpty
            let showsVolume = revealed.layers.contains(layer.id) && hasVolume
            // U and UU show their rows on every layer.
            let showsParameters = revealed.showsParameters(of: layer.id) && !parameterGroups.isEmpty
                && !hidesParameterRows
            let clipRowHeight = Self.clipRowHeight(of: layer, height: layerHeight, showsChannels: showsChannels)
            let height = clipRowHeight
                + (joint == nil ? 0 : TransitionFootageLane.height + (jointHasSound ? TransitionSoundLane.height : 0))
                + (showsLinkedAudio ? audioLaneHeight : 0)
                + (showsVolume ? VolumeLane.height : 0)
                + (showsParameters ? ParameterRowMetrics.height(of: parameterGroups) { rows.isClosed($0, on: layer.id) } : 0)
                + separatorHeight
            blocks.append(LayerBlock(
                layer: layer,
                index: blocks.count,
                top: top,
                displayName: project.displayName(of: layer, in: timeline),
                clipRowHeight: clipRowHeight,
                expandedJoint: expanded,
                joint: joint,
                jointHasSound: jointHasSound,
                hasLinkedAudio: hasLinkedAudio,
                showsLinkedAudio: showsLinkedAudio,
                audioLaneHeight: audioLaneHeight,
                canShowChannels: canShowChannels,
                showsChannels: showsChannels,
                hasProperties: hasProperties,
                showsVolume: showsVolume,
                parameterGroups: parameterGroups,
                showsParameters: showsParameters,
                showsVolumeLines: revealed.layers.contains(layer.id) && playsAudio,
                height: height
            ))
            top += height
        }
        return blocks
    }

    /// The shortest band one channel gets when a layer shows them apart.
    private static let channelBandHeight: CGFloat = 32

    /// Adjustment layers' one fixed height: their clips have no picture or
    /// sound to show, only a name, so they aren't resized.
    static let adjustmentRowHeight: CGFloat = 28

    /// The clips' row: the layer's height, doubled (with a floor) on sound
    /// layers showing their channels, so each gets a band. Adjustment
    /// layers are always `adjustmentRowHeight`.
    private static func clipRowHeight(of layer: TimelineLayer, height: CGFloat, showsChannels: Bool) -> CGFloat {
        if layer.isAdjustment { return adjustmentRowHeight }
        guard layer.kind != .video, showsChannels else { return height }
        return max(height, channelBandHeight) * 2
    }

    /// Whether `layer` shows parameter rows now.
    func showsParameterRows(of layer: TimelineLayer) -> Bool {
        guard revealed.showsParameters(of: layer.id), !hidesParameterRows else { return false }
        return !project.parameterRows(
            on: layer, rows: parameterRows, addsKeyframed: addsKeyframedParameters, selected: selectedClipIDs,
            filter: revealed.filter, frame: timeline.frameSize
        ).isEmpty
    }

    /// Which parameters each clip of the timeline has in its rows.
    var parameterRows: TimelineParameterRows {
        viewMemory?.parameterRows.rows(of: timelineID) ?? TimelineParameterRows()
    }

    /// The clips selected in this timeline: the one selected and those
    /// picked with a lasso.
    var selectedClipIDs: Set<UUID> {
        var ids = groupSelection
        if let selection, selection.timelineID == timelineID { ids.insert(selection.timelineClipID) }
        return ids
    }

    func showsVolume(of layer: TimelineLayer) -> Bool {
        revealed.layers.contains(layer.id) && layer.kind.isAudio && project.layerPlaysAudio(layer)
    }

    // MARK: - Actions

    // The host's actions as the closures the rows take, typed, so the
    // rows' long initializers don't have to infer them.

    var scrubAction: (CMTime) -> Void {
        { [host] time in host.dispatch(.scrub(time)) }
    }

    private var openTimelineAction: (UUID, UUID) -> Void {
        { [host] id, clipID in host.dispatch(.openTimeline(id, clip: clipID)) }
    }

    private var sceneTracksAction: () -> [UUID: ChangeScoreTrack] {
        { [host] in host.sceneTracks() }
    }

    private var trimPreviewAction: (TimelineClip?, TrimPreviewFrames) -> Void {
        { [host] clip, frames in host.dispatch(.trimPreview(clip, frames)) }
    }

    // MARK: - Areas

    /// One area: its layers' names beside their tracks, scrolling up and
    /// down on its own. `labelColumnWidth` is the surface's, worked out
    /// once for every area.
    func area(
        _ kind: LayerKind, height: CGFloat, viewport: TimelineViewport, structure: EditingProject, labelColumnWidth: CGFloat
    ) -> some View {
        let blocks = blocks(for: kind)
        let layersHeight = blocks.last?.bottom ?? 0
        let newLayer = newLayerToShow(among: blocks)
        let hasUnused = !timeline.unusedLayers(kind).isEmpty
        return ScrollViewReader { scroller in
            ScrollView(.vertical) {
                HStack(alignment: .top, spacing: 0) {
                    layerHeaders(blocks, hasUnused: hasUnused)
                        .frame(width: labelColumnWidth, alignment: .topLeading)
                        .frame(minHeight: height, alignment: .top)
                        .grooved(.trailing)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                            geometryStore.headerColumns[kind] = frame
                        }
                        // Media from the library dropped on the names goes on
                        // a new layer of the kind under the pointer.
                        .onDrop(of: [.text], delegate: NewLayerDropDelegate(
                            column: { geometryStore.namesColumn },
                            viewFrame: { geometryStore.headerColumns[kind] ?? .zero },
                            isAudio: { project.mediaClip(id: $0)?.kind == .audio },
                            takesAudio: !timeline.isPattern,
                            onHover: { hover in if hover != newLayerHover { newLayerHover = hover } },
                            onDrop: { payloads, kind in _ = host.dropScenes(payloads, onLayer: nil, at: playheadTime, newLayer: NewLayerPlace(kind: kind)) }
                        ))
                    layerTracks(kind, blocks: blocks, areaHeight: height, viewport: viewport, structure: structure)
                        .overlay(alignment: .topLeading) { focusHighlight(blocks, pixelsPerSecond: viewport.pixelsPerSecond) }
                        .offset(x: -viewport.scrollX)
                        .frame(width: viewport.width, alignment: .topLeading)
                        .rubberBandStretch(viewportModel.zoomBand)
                        .rubberBandScroll(viewportModel.scrollBand, length: viewportModel.trackAreaWidth)
                        .clipped()
                        // Clipping hides what is scrolled out of sight but
                        // still lets it take clicks, and to the left that is
                        // over the names: a transition's footage lane, as
                        // wide as the timeline, hid the Done beside it.
                        .contentShape(Rectangle())
                }
                .overlay(alignment: .topLeading) { layerDropIndicator(blocks) }
                .overlay(alignment: .topLeading) { newLayerMark(newLayer, among: blocks) }
                .background(alignment: .topLeading) {
                    LayersGround(height: layersHeight, showsBackdrop: timeline.isPattern)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                            geometryStore.layers[kind] = frame
                        }
                }
                .background(alignment: .topLeading) {
                    LayerEdgeRow(
                        model: layerEdge, place: NewLayerPlace(kind: kind, end: .bottom),
                        height: newLayerHeight(kind), labelColumnWidth: labelColumnWidth
                    )
                    .offset(y: layersHeight)
                }
                .partedByLayerEdge(layerEdge, kind: kind, height: newLayerHeight(kind), labelColumnWidth: labelColumnWidth)
                .edgeAutoScroll(areaScroller(kind))
                // Beside a scroll bar that always shows, the room is narrower
                // than the rows, which go on under it. Asking for their whole
                // width made the area, and the timeline with it, wider than
                // the window by the bar, which was pushed out of sight.
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                // Empty space, on the layers and under them; a clip and a
                // layer's name have menus of their own, which come first.
                .contentShape(Rectangle())
                .contextMenu { RemoveUnusedLayersButton(kind: kind, hasUnused: hasUnused) { removeUnusedLayers(kind) } }
            }
            .onScrollGeometryChange(for: AreaWindow.self) {
                AreaWindow(top: $0.contentOffset.y, height: $0.containerSize.height)
            } action: { _, window in
                areaWindows.show(window, of: kind)
            }
            // A clip focused from Find All comes to the middle of its area,
            // once its highlight is laid out to scroll to. Only the area
            // holding it has the ID.
            .onChange(of: shownFocus.lit?.id) { _, id in
                guard let id else { return }
                Task { scroller.scrollTo(id, anchor: .center) }
            }
            .onChange(of: newLayer?.id) { _, _ in
                guard let newLayer, let block = blocks.first(where: { $0.id == newLayer.layerID }) else { return }
                showNewLayer(newLayer, block, in: scroller)
            }
        }
        .frame(height: height)
        // A vertical pinch past the layer heights stretches this area.
        .rubberBandStretch(
            viewportModel.layerHeightBandKind == kind ? viewportModel.layerHeightBand : RubberBandZoom(), axis: .vertical
        )
        .overlay(alignment: .topLeading) {
            hiddenClipsEdge(kind, .top, blocks: blocks, viewport: viewport, labelColumnWidth: labelColumnWidth)
        }
        .overlay(alignment: .bottomLeading) {
            hiddenClipsEdge(kind, .bottom, blocks: blocks, viewport: viewport, labelColumnWidth: labelColumnWidth)
        }
        .clipped()
        // The Pattern Designer's timeline is this one, with its art behind
        // the layers' tracks.
        .background { if timeline.isPattern { DesignerBackdrop(art: .patternDesigner) } }
        // Deeper than the layers' own ground (`LayersGround`), so where
        // they end is plain to see.
        .sunken(.well)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            geometryStore.areas[kind] = frame
        }
    }

    private func layerHeaders(_ blocks: [LayerBlock], hasUnused: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(blocks) { block in
                let layer = block.layer
                let index = block.index
                let isDragged = drags.layer?.id == layer.id
                VStack(alignment: .leading, spacing: 0) {
                    LayerHeaderRow(
                        number: index + 1,
                        layer: layer,
                        displayName: block.displayName,
                        height: block.clipRowHeight,
                        canMoveUp: index > 0,
                        canMoveDown: index < blocks.count - 1,
                        isExpanded: block.hasProperties ? revealed.layers.contains(layer.id) : nil,
                        onToggleExpanded: { toggleExpanded(layer) },
                        isAudioExpanded: block.hasLinkedAudio ? block.showsLinkedAudio : nil,
                        onToggleAudio: { toggleLinkedAudio(layer) },
                        onDetachAudio: { host.dispatch(TimelineAction.detachAudio(layer: layer.id, clips: nil)) },
                        isChannelsExpanded: block.canShowChannels ? block.showsChannels : nil,
                        onToggleChannels: { toggleChannels(layer) },
                        onRename: { name in host.dispatch(TimelineAction.renameLayer(layer.id, name)) },
                        onMove: { offset in host.dispatch(TimelineAction.moveLayer(layer.id, offset)) },
                        onDragChanged: { dy in dragLayer(layer, by: dy) },
                        onDragEnded: { dy in endLayerDrag(layer.id, dy: dy + areaScroller(layer.kind).scrolled) },
                        onDragCancelled: { cancelLayerDrag(layer.kind) },
                        isSelected: selectedLayerID == layer.id,
                        onSelect: {
                            selectedLayerID = layer.id
                            pickedSections.clear()
                            groupSelection = []
                            host.dispatch(TimelineAction.selectLayer)
                        },
                        onDelete: { deleteLayer(layer.id) },
                        hasLockedClip: !lockedClipIDs.isEmpty && layer.clips.contains { lockedClipIDs.contains($0.id) },
                        onSetColor: { color in
                            let ids = Set(layer.clips.map(\.id))
                            host.dispatch(TimelineAction.editProject { $0.setColor(color, ofClips: ids, in: timelineID) })
                        },
                        onPickColor: { pickColor(ofLayer: layer.id) },
                        onClear: { clearLayer(layer.id) },
                        hasUnusedLayers: hasUnused,
                        onRemoveUnused: { removeUnusedLayers(layer.kind) },
                        onToggleHidden: {
                            host.dispatch(TimelineAction.editProject { $0.setLayerHidden(!layer.isHidden, layer.id, in: timelineID) })
                        },
                        onToggleVocals: {
                            host.dispatch(TimelineAction.editProject { $0.setVocalsRemoved(!layer.removesVocals, ofLayer: layer.id, in: timelineID) })
                        },
                        inPattern: timeline.isPattern,
                        onSetCellReach: { reach in
                            host.dispatch(TimelineAction.editProject { $0.updateLayer(layer.id, in: timelineID) { $0.cellReach = reach } })
                        },
                        masks: LayerMaskSummary(of: layer, in: timeline, project: project),
                        maskActions: LayerMaskActions(
                            onSetSource: { source in
                                host.dispatch(TimelineAction.editProject { project in
                                    if let source {
                                        project.setMaskSource(source, ofLayer: layer.id, in: timelineID)
                                    } else {
                                        project.setMask(nil, ofLayer: layer.id, in: timelineID)
                                    }
                                })
                            },
                            onSetMode: { mode in
                                host.dispatch(TimelineAction.editProject { project in
                                    project.updateLayer(layer.id, in: timelineID) { $0.mask?.mode = mode }
                                })
                            },
                            onSetShowsAsMask: { shows in
                                host.dispatch(TimelineAction.editProject { $0.setShowsAsMask(shows, ofLayer: layer.id, in: timelineID) })
                            }
                        ),
                        playhead: playhead
                    )
                    .equatable()
                    if let joint = block.joint {
                        jointHeader(joint, hasSound: block.jointHasSound, on: layer)
                    }
                    if block.showsLinkedAudio {
                        Label("Linked audio", systemImage: "waveform")
                            .font(Design.Typeface.label)
                            .foregroundStyle(Design.textSecondary)
                            .padding(.leading, 30)
                            .frame(height: block.audioLaneHeight, alignment: .leading)
                            .contextMenu {
                                if !timeline.isPattern {
                                    Button("Detach Audio") { host.dispatch(TimelineAction.detachAudio(layer: layer.id, clips: nil)) }
                                }
                            }
                    }
                    if block.showsVolume {
                        volumeHeader(of: layer)
                    }
                    if block.showsParameters {
                        parameterHeaders(of: block)
                    }
                    separator
                }
                .overlay(alignment: .bottom) {
                    // Adjustment layers keep one height.
                    if !layer.isAdjustment {
                        LayerResizeDivider(
                            onChanged: { dy, flags in resizeLayer(block, by: dy, flags: flags) },
                            onEnded: { drags.resize = nil },
                            onStep: { step in
                                areaLayout.setHeight(areaLayout.height(of: layer.id, kind: layer.kind) + step, of: layer.id, kind: layer.kind)
                            }
                        )
                        .offset(y: LayerResizeDivider.hitHeight / 2)
                    }
                }
                // Alternating tone, faint enough to read as banding rather
                // than as two kinds of layer. With the grooves it is what
                // keeps a tall stack of layers legible at a glance. The
                // drag tint goes innermost, over the opaque base, or it
                // wouldn't show.
                .background(isDragged ? Design.accent.opacity(0.18) : .clear)
                .background(index.isMultiple(of: 2) ? Color.clear : Color.white.opacity(0.018))
                .background(Design.Surface.base.color)
                .shadow(color: .black.opacity(isDragged ? 0.45 : 0), radius: 6, y: 2)
                .offset(y: isDragged ? drags.layer?.dy ?? 0 : 0)
                .zIndex(isDragged ? 1 : 0)
            }
            Color.clear.frame(height: newLayerRowHeight)
        }
    }

    /// What an open joint shows beside its footage, and its sound when it
    /// has some: what they are, and the sound's crossfade.
    @ViewBuilder
    private func jointHeader(_ joint: TransitionJoint, hasSound: Bool, on layer: TimelineLayer) -> some View {
        HStack {
            Label(joint.transition.kind.isAudio ? "Transition audio" : "Transition video", systemImage: "square.on.square.dashed")
                .font(Design.Typeface.label)
                .foregroundStyle(Design.textSecondary)
            Spacer()
            Button("Done") { expandedJoint = nil }
                .controlSize(.small)
                .help("Close the transition\u{2019}s footage and sound rows")
        }
        .padding(.leading, 30)
        .padding(.trailing, 8)
        .frame(height: TransitionFootageLane.height)
        if hasSound {
            HStack {
                Label("Transition audio", systemImage: "waveform")
                    .font(Design.Typeface.label)
                    .foregroundStyle(Design.textSecondary)
                Spacer()
                Menu(joint.transition.audioCrossfade?.name ?? "Project (\(project.jointAudioCrossfade.name))") {
                    TransitionSoundLane.choices(
                        selected: joint.transition.audioCrossfade, project: project.jointAudioCrossfade,
                        onSet: { host.dispatch(TimelineAction.applyJointEdit(layer: layer.id, clip: joint.incoming.id, JointEdit.soundCrossfade($0))) }
                    )
                }
                .menuStyle(.borderlessButton)
                .controlSize(.small)
                .fixedSize()
                .help("The shape the two clips' sound crossfades with. Its timing follows the transition.")
                .accessibilityLabel("Sound crossfade shape")
            }
            .padding(.leading, 30)
            .padding(.trailing, 8)
            .frame(height: TransitionSoundLane.height)
        }
    }

    /// The layer volume's row in the names column.
    private func volumeHeader(of layer: TimelineLayer) -> some View {
        AudioPropertyRow(
            value: layer.volume,
            playhead: PlayheadTime(playhead) { timeline.snappedToFrame($0) },
            // The host applies the change before `dispatch` returns, so
            // the action needn't keep it.
            onEdit: { change in
                withoutActuallyEscaping(change) { host.dispatch(TimelineAction.editVolume(layer: layer.id, $0)) }
            },
            onSeek: scrubAction,
            onShowGraph: graphs.map { graphs in
                { graphs.show(ParameterKey(timelineID: timelineID, parameter: .layerVolume(layerID: layer.id))) }
            },
            held: { projectState?.held(in: musicView)?.timeline(id: timelineID)?.layer(id: layer.id)?.volume }
        )
        .padding(.leading, 30)
        .padding(.trailing, 8)
        .frame(height: VolumeLane.height)
        .contentShape(Rectangle())
        .contextMenu { volumeRowMenu(of: layer) }
    }

    /// Resizes a layer from its names-column divider, `dy` from where the
    /// drag began: the layer alone, with Option every layer of its area,
    /// with Option-Shift every shown layer, all to the same height.
    private func resizeLayer(_ block: LayerBlock, by dy: CGFloat, flags: NSEvent.ModifierFlags) {
        let layer = block.layer
        if drags.resize?.id != layer.id {
            drags.resize = .init(id: layer.id, startHeight: areaLayout.height(of: layer.id, kind: layer.kind))
        }
        guard let start = drags.resize?.startHeight else { return }
        // A layer showing its channels draws its row twice as tall.
        let height = start + dy / (layer.kind != .video && block.showsChannels ? 2 : 1)
        if flags.contains(.option), flags.contains(.shift) {
            areaLayout.setHeightOfAllShown(height, layers: timeline.layers.map(\.id))
        } else if flags.contains(.option) {
            areaLayout.setHeightOfAll(height, kind: layer.kind, layers: areaLayers(layer.kind).map(\.id))
        } else {
            areaLayout.setHeight(height, of: layer.id, kind: layer.kind)
        }
    }

    /// A box under each adjustment clip, spanning its time and reaching
    /// down over the layers it adjusts (those in the same area), so what an
    /// adjustment affects can be read off the timeline. Brighter while the
    /// clip is selected; dashed around the clip alone when the layer it
    /// reaches down to is above it. Only clips in or near `visibleX` (as
    /// `LayerClipRow` culls them) get one.
    @ViewBuilder
    private func reachBoxes(of blocks: [LayerBlock], pixelsPerSecond: CGFloat, visibleX: ClosedRange<CGFloat>) -> some View {
        if blocks.contains(where: { $0.layer.isAdjustment }) {
            let indexByID = Dictionary(uniqueKeysWithValues: blocks.map { ($0.id, $0.index) })
            ZStack(alignment: .topLeading) {
                ForEach(blocks.filter { $0.layer.isAdjustment }) { block in
                    let layer = block.layer
                    ForEach(layer.clips.filter { LayerClipRow.isVisible($0, pixelsPerSecond: pixelsPerSecond, in: visibleX) }) { clip in
                        let reached = project.reachedLayers(of: clip, on: layer, in: timeline)
                        let bottom = reached.compactMap { indexByID[$0.id] }.max() ?? block.index
                        let isSelected = selection?.timelineClipID == clip.id
                        let tone = Design.ClipTone.adjustment.color
                        let shape = RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous)
                        let y0 = block.top
                        let y1 = blocks[bottom].bottom - separatorHeight
                        shape
                            .fill(tone.opacity(reached.isEmpty ? 0 : isSelected ? 0.12 : 0.06))
                            .overlay {
                                shape.strokeBorder(
                                    tone.opacity(reached.isEmpty ? 0.4 : isSelected ? 0.95 : 0.55),
                                    style: StrokeStyle(lineWidth: isSelected ? 1.5 : 1, dash: reached.isEmpty ? [4, 3] : [])
                                )
                            }
                            .frame(
                                width: max(2, CGFloat(CMTimeSubtract(clip.endOffset, clip.startOffset).seconds) * pixelsPerSecond),
                                height: max(4, y1 - y0)
                            )
                            .offset(x: clip.startOffset.seconds * pixelsPerSecond, y: y0)
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// Changes each of the clips, as one edit. The host applies an edit
    /// before `dispatch` returns, so it needn't keep `change`.
    func editClips(_ ids: Set<UUID>, _ change: (inout TimelineClip) -> Void) {
        withoutActuallyEscaping(change) { change in
            host.dispatch(TimelineAction.editProject { project in
                for id in ids { project.editClip(id, in: timelineID, change) }
            })
        }
    }

    /// The same for how each plays its footage: its speed, frame blending,
    /// echo and sound.
    func editTime(ofClips ids: Set<UUID>, _ change: (inout ClipTime) -> Void) {
        withoutActuallyEscaping(change) { change in
            host.dispatch(TimelineAction.editProject { project in
                for id in ids {
                    guard let layerID = project.clipAndLayer(id, in: timelineID)?.layer.id else { continue }
                    project.editTime(ofClip: id, in: timelineID, layer: layerID, change)
                }
            })
        }
    }

    /// Leaves each looped clip among `ids` one iteration, as one edit.
    func removeLoops(of ids: Set<UUID>) {
        host.dispatch(TimelineAction.editProject { project in
            for id in ids {
                guard let layerID = project.clipAndLayer(id, in: timelineID)?.layer.id else { continue }
                project.removeLoop(id, in: timelineID, layer: layerID)
            }
        })
    }

    /// Breaks the looped clips among `ids` apart as one edit, saying why for
    /// one with too many iterations, which stays.
    func breakApartLoops(of ids: Set<UUID>) {
        let project = host.readProject()
        let refused = ids.compactMap { id in
            project.clipAndLayer(id, in: timelineID).flatMap { project.breakingApartRefusal(of: $0.clip) }
        }
        if let reason = refused.first {
            RefusalNotice.shared.tell(reason)
        }
        host.dispatch(TimelineAction.editProject { project in
            for id in ids {
                guard let layerID = project.clipAndLayer(id, in: timelineID)?.layer.id else { continue }
                project.breakApartLoop(id, in: timelineID, layer: layerID)
            }
        })
    }

    /// Carries out `edit` of a clip and says whether it was made: whether
    /// the clip, or the layer it is on, is different afterwards. The host
    /// applies an edit before `dispatch` returns, so the project read back
    /// has it; one it refused leaves the clip as it was.
    func clipEdit(_ clipID: UUID, _ edit: () -> Void) -> Bool {
        let before = host.readProject().clipAndLayer(clipID, in: timelineID)
        edit()
        let after = host.readProject().clipAndLayer(clipID, in: timelineID)
        return before?.clip != after?.clip || before?.layer.id != after?.layer.id
    }

    /// A fixed-height groove between layers, so the two columns line up and
    /// layer positions can be worked out for dragging.
    private var separator: some View {
        Groove(subtle: true)
            .frame(height: separatorHeight)
    }

    /// This area's clips picked with the lasso, by layer.
    private func groupSelected(in blocks: [LayerBlock]) -> [UUID: Set<UUID>] {
        guard !groupSelection.isEmpty else { return [:] }
        var picked: [UUID: Set<UUID>] = [:]
        for block in blocks {
            let ids = block.layer.clips.lazy.map(\.id).filter(groupSelection.contains)
            if !ids.isEmpty { picked[block.id] = Set(ids) }
        }
        return picked
    }

    /// Every layer's clips and keyframe lanes, laid out across the whole
    /// span in unscrolled coordinates; the caller shifts them into view.
    /// `structure` is `project.structure`, which the rows compare.
    private func layerTracks(
        _ kind: LayerKind, blocks: [LayerBlock], areaHeight: CGFloat, viewport: TimelineViewport, structure: EditingProject
    ) -> some View {
        let pixelsPerSecond = viewport.pixelsPerSecond
        let contentWidth = viewport.contentWidth
        let visibleX = viewport.visibleContentX
        let snapTolerance = snapTolerance(viewport)
        let frameRate = timeline.frameRate
        let layersHeight = blocks.last?.bottom ?? 0
        let groupSelected = groupSelected(in: blocks)
        let groupSpansLayers = Set(timeline.layers.filter { $0.clips.contains { groupSelection.contains($0.id) } }.map(\.id)).count > 1
        // Rows compare these, so a row is handed only what is on its own
        // layer: selecting or pushing on another layer leaves it as it was.
        let pushed = drags.pushed
        let musicMarks = kind == .music ? selectedMusicMarks : [:]
        let locked = lockedClipIDs
        let openTimeline = openTimelineAction
        let sceneTracks = sceneTracksAction
        let trimPreview = trimPreviewAction
        let scrub = scrubAction
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(blocks) { block in
                let layer = block.layer
                VStack(spacing: 0) {
                    LayerClipRow(
                        layer: layer,
                        name: block.displayName,
                        frameRate: frameRate,
                        project: project,
                        structure: structure,
                        timelineID: timelineID,
                        selection: selection?.layerID == layer.id ? selection : nil,
                        groupSelected: groupSelected[layer.id] ?? [],
                        onToggleGroup: { toggleInGroup($0) },
                        onSelectRange: { selectRange(to: $0) },
                        groupSpansLayers: groupSpansLayers,
                        locked: locked.isEmpty ? [] : Set(layer.clips.lazy.map(\.id).filter(locked.contains)),
                        isOnePicture: timeline.isOnePicture,
                        groupMove: groupSelected[layer.id] == nil ? nil : drags.group?.delta,
                        groupOffsetY: drags.group?.targets[layer.id]?.offsetY ?? 0,
                        resolveGroupMove: { resolveGroupMove($0, from: layer.id, pointer: $1) },
                        onGroupMovePreview: { move in
                            drags.group = move
                            layerEdge.show(move?.edge)
                        },
                        onMoveGroup: { moveGroup(by: $0, across: $1) },
                        onCopyGroup: { copyGroup(by: $0, across: $1) },
                        onMoveLayers: { moveAcrossLayers(clipsActedOn($0), by: $1) },
                        onOpenTimeline: openTimeline,
                        pixelsPerSecond: pixelsPerSecond,
                        width: contentWidth,
                        height: block.clipRowHeight,
                        showsChannels: layer.kind != .video && block.showsChannels,
                        visibleX: visibleX,
                        startsNearView: block.top <= areaHeight + LayerClipRow.cullMargin,
                        expandedJoint: block.expandedJoint,
                        onSelectClip: { clip in
                            editPoint = nil
                            host.dispatch(TimelineAction.selectClip(layer: layer.id, clip: clip))
                        },
                        resolveMove: { clip, pointer, start in resolveMove(clip, from: layer.id, pointer: pointer, to: start) },
                        onMoveClip: { clipID, target, newStart in
                            clipEdit(clipID) { host.dispatch(TimelineAction.moveClip(layer: layer.id, clip: clipID, toLayer: target, start: newStart)) }
                        },
                        onMoveClipToNewLayer: { clipID, place, start in
                            newLayerHover = nil
                            let made = clipEdit(clipID) {
                                host.dispatch(TimelineAction.moveClipToNewLayer(layer: layer.id, clip: clipID, at: place, start: start))
                            }
                            if made { layerEdge.layerWasMade() }
                            return made
                        },
                        onDraggingClip: { dragging in
                            drags.clipLayerID = dragging ? layer.id : nil
                            if !dragging { layerEdge.show(nil) }
                        },
                        pushed: pushed?.layerID == layer.id ? pushed?.clips ?? [:] : [:],
                        onMovePreview: { preview in showMovePreview(preview, from: layer.id) },
                        onDropScenes: { payloads, time in host.dropScenes(payloads, onLayer: layer.id, at: time, newLayer: nil) },
                        onDropObjects: { payloads, time in dropObjects(payloads, in: kind, onLayer: layer.id, end: .top, at: time) },
                        onEditJoint: { clipID in
                            expandedJoint = clipID
                            if let clip = layer.clips.first(id: clipID) {
                                host.dispatch(TimelineAction.selectTransition(layer: layer.id, clip: clip, .leading))
                            }
                        },
                        onTrimClipStart: { clipID, newStart in
                            clipEdit(clipID) { host.dispatch(TimelineAction.trimClipStart(layer: layer.id, clip: clipID, newStart)) }
                        },
                        onTrimClipEnd: { clipID, newEnd in
                            clipEdit(clipID) { host.dispatch(TimelineAction.trimClipEnd(layer: layer.id, clip: clipID, newEnd)) }
                        },
                        onRetimeClip: { clipID, edge, time in
                            clipEdit(clipID) { host.dispatch(TimelineAction.retimeClip(layer: layer.id, clip: clipID, edge, to: time)) }
                        },
                        onLoopClip: { clipID, edge, time in
                            let looped = clipEdit(clipID) { host.dispatch(TimelineAction.loopClip(layer: layer.id, clip: clipID, edge, to: time)) }
                            if looped { freezeLoopOfOneFrame(clipID) }
                            return looped
                        },
                        onSetIteration: { clipID, length in
                            let set = clipEdit(clipID) { host.dispatch(TimelineAction.setIteration(layer: layer.id, clip: clipID, lasting: length)) }
                            if set { freezeLoopOfOneFrame(clipID) }
                            return set
                        },
                        sceneTracks: sceneTracks,
                        onSetTransition: { clipID, kind, edge in
                            activePanel?.current = .timeline
                            host.dispatch(TimelineAction.setTransition(layer: layer.id, clip: clipID, kind, edge))
                        },
                        onRemoveTransition: { clipID, edge in host.dispatch(TimelineAction.removeTransition(layer: layer.id, clip: clipID, edge)) },
                        onSelectTransition: { clip, edge in
                            // The lane open for one goes on to the other;
                            // what was done in it was kept as it was done.
                            if expandedJoint != nil, edge == .leading, project.joint(at: clip.id, in: timelineID, layer: layer.id) != nil {
                                expandedJoint = clip.id
                            }
                            host.dispatch(TimelineAction.selectTransition(layer: layer.id, clip: clip, edge))
                        },
                        onSetTransitionCurve: { clipID, edge, curve in host.dispatch(TimelineAction.setTransitionCurve(layer: layer.id, clip: clipID, edge, curve)) },
                        onDetachAudio: timeline.isPattern ? nil : { clipID in detachAudio(of: clipsActedOn(clipID)) },
                        tool: tool,
                        snap: { timeline.snappedToFrame($0) },
                        onBlade: { clipID, time in host.dispatch(TimelineAction.bladeClip(layer: layer.id, clip: clipID, at: time)) },
                        onSlip: { clipID, delta in
                            clipEdit(clipID) { host.dispatch(TimelineAction.slipClip(layer: layer.id, clip: clipID, by: delta)) }
                        },
                        onTrimEdit: { clipID, edit, delta in
                            clipEdit(clipID) { host.dispatch(TimelineAction.trimEdit(layer: layer.id, clip: clipID, edit, by: delta)) }
                        },
                        onCutPreview: { [host] in host.dispatch(TimelineAction.cutPreview(outgoing: $0, incoming: $1)) },
                        onPickEditPoint: { clip, edit in
                            host.dispatch(TimelineAction.selectClip(layer: layer.id, clip: clip))
                            editPoint = EditPoint(layerID: layer.id, clipID: clip.id, edit: edit)
                        },
                        editPoint: editPoint?.layerID == layer.id ? editPoint : nil,
                        liveSnap: liveSnap,
                        snapTolerance: snapTolerance,
                        onSnapIndicator: { viewportModel.snapIndicator = $0 },
                        onTrimPreview: trimPreview,
                        onApplyJointEdit: { clipID, edit in host.dispatch(TimelineAction.applyJointEdit(layer: layer.id, clip: clipID, edit)) },
                        onSetTransitionDuration: { clipID, edge, duration in host.dispatch(TimelineAction.setTransitionDuration(layer: layer.id, clip: clipID, edge, duration)) },
                        // Dropped on a clip picked with others, an effect or
                        // preset goes on them all.
                        onAddEffect: { clipID, kind in
                            activePanel?.current = .timeline
                            let ids = clipsActedOn(clipID)
                            host.dispatch(TimelineAction.editProject { $0.addEffect(kind, toClips: ids, in: timelineID) })
                        },
                        onApplyPreset: { clipID, presetID in
                            guard let preset = try? PresetStore.read(PresetStore.fileURL(presetID)) else { return }
                            activePanel?.current = .timeline
                            let ids = clipsActedOn(clipID)
                            host.dispatch(TimelineAction.editProject { project in
                                for id in ids { project.paste(preset.bundle, ontoClip: id, in: timelineID) }
                            })
                        },
                        onPasteEffects: { clipID in pasteEffects(onto: clipsActedOn(clipID)) },
                        onClipboard: { clipID, command in clipboard(command, layerID: layer.id, clipID: clipID) },
                        onCopyClip: { clipID, start, target, place in copyClip(clipID, from: layer.id, to: start, onto: target, newLayer: place) },
                        onDropFiles: { urls, time in host.dropFiles(urls, onLayer: layer.id, at: time, newLayer: NewLayerPlace(kind: layer.kind)) },
                        onDropGenerator: { kind, time in addGenerator(kind, above: layer.id, at: time) },
                        onDropShape: { shape, time in addShape(shape, onLayer: nil, at: time) },
                        onSetPassThrough: { clipID, value in
                            let ids = clipsActedOn(clipID)
                            host.dispatch(TimelineAction.editProject { project in
                                for id in ids {
                                    guard case .timeline = project.clipAndLayer(id, in: timelineID)?.clip.source else { continue }
                                    project.editClip(id, in: timelineID) { $0.passThrough = value }
                                }
                            })
                        },
                        showsVolumeLines: block.showsVolumeLines,
                        // A clip picked with others passes the change on to
                        // them all, as one edit.
                        onEditTime: { clipID, change in editTime(ofClips: clipsActedOn(clipID), change) },
                        onEditClip: { clipID, change in editClips(clipsActedOn(clipID), change) },
                        onSetAfterItsEnd: { clipID, mode in
                            let ids = clipsActedOn(clipID)
                            host.dispatch(TimelineAction.editProject { $0.setAfterItsEnd(mode, ofClips: ids, in: timelineID) })
                        },
                        onBreakApartLoop: { clipID in breakApartLoops(of: clipsActedOn(clipID)) },
                        onRemoveLoop: { clipID in removeLoops(of: clipsActedOn(clipID)) },
                        onSetReach: { clipID, bottom in
                            host.dispatch(TimelineAction.editProject { $0.setReach(ofClip: clipID, in: timelineID, toLayer: bottom) })
                        },
                        onCorrectSinging: { clip, sung in correctSinging(of: clip, to: sung) },
                        onSingingCommand: { clip, command in correctSinging(of: clip, by: command) },
                        onAttachToMusic: { clipID, at in
                            let time = at ?? livePlayheadTime
                            host.dispatch(TimelineAction.editProject { $0.attachToMusic(clipID, in: timelineID, at: time) })
                        },
                        musicMarks: musicMarks,
                        onMotionDesign: { clipID in
                            let ids = groupSelection.contains(clipID) ? groupSelection : [clipID]
                            motionDesign?.open(clips: ids, in: timelineID, of: project)
                        },
                        onMaskDesign: { clipID in graphs?.openMaskDesigner(KeyframeDesignerKey(timelineID: timelineID, clipID: clipID)) },
                        onAddFreezeFrame: { clipID in addFreezeFrame(ofClip: clipID) },
                        onDesignEffect: { kind, clipID in graphs?.openEffectDesigner(kind, KeyframeDesignerKey(timelineID: timelineID, clipID: clipID)) },
                        onDesignTransition: { clipID, edge in
                            graphs?.openTransitionDesigner(KeyframeDesignerKey(timelineID: timelineID, clipID: clipID), edge: edge)
                        },
                        onConformTimeline: { clip in conformTimeline(to: clip) },
                        onPickColor: { clipID in pickColor(ofClips: clipsActedOn(clipID), like: clipID) },
                        stillReimport: stillReimport,
                        markers: markerActions(tolerance: snapTolerance)
                    )
                    // Rows that would draw the same aren't redrawn, so
                    // dragging one clip's value redraws only its layer.
                    .equatable()
                    // The project's music past a nested timeline's end
                    // isn't played there.
                    .overlay(alignment: .trailing) {
                        if layer.shared?.actsAsMain == false {
                            Color.black.opacity(0.45)
                                .frame(width: max(0, contentWidth - CGFloat(timeline.duration.seconds) * pixelsPerSecond))
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    // Recorded for drags that cross areas; see
                    // `TimelineGeometryStore`.
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                        geometryStore.layerRows[layer.id] = frame
                        autoScroll.layersMoved()
                    }
                    if let joint = block.joint {
                        TransitionFootageLane(
                            // Its spare footage as the clips' scenes have it.
                            joint: project.joint(at: joint.incoming.id, in: timelineID, layer: layer.id, sceneTracks: sceneTracks()) ?? joint,
                            frameRate: frameRate,
                            outgoingName: project.resolvedInfo(for: joint.outgoing.source)?.name ?? "Clip",
                            incomingName: project.resolvedInfo(for: joint.incoming.source)?.name ?? "Clip",
                            pixelsPerSecond: pixelsPerSecond,
                            width: contentWidth,
                            visibleX: visibleX,
                            preview: { edit in
                                var copy = project
                                copy.applyJointEdit(edit, at: joint.incoming.id, in: timelineID, layer: layer.id, sceneTracks: sceneTracks())
                                return copy.joint(at: joint.incoming.id, in: timelineID, layer: layer.id, sceneTracks: sceneTracks())
                            },
                            onCommit: { edit in host.dispatch(TimelineAction.applyJointEdit(layer: layer.id, clip: joint.incoming.id, edit)) },
                            tool: tool,
                            onTrimPreview: trimPreview
                        )
                        if block.jointHasSound {
                            TransitionSoundLane(
                                joint: joint,
                                projectCrossfade: project.jointAudioCrossfade,
                                pixelsPerSecond: pixelsPerSecond,
                                width: contentWidth,
                                onSetCrossfade: { host.dispatch(TimelineAction.applyJointEdit(layer: layer.id, clip: joint.incoming.id, JointEdit.soundCrossfade($0))) }
                            )
                        }
                    }
                    if block.showsLinkedAudio {
                        LinkedAudioLane(
                            layer: layer,
                            project: project,
                            pixelsPerSecond: pixelsPerSecond,
                            width: contentWidth,
                            height: block.audioLaneHeight,
                            showsChannels: block.showsChannels,
                            visibleX: visibleX,
                            onSelectClip: { clip in host.dispatch(TimelineAction.selectClip(layer: layer.id, clip: clip)) },
                            onDetachAudio: timeline.isPattern ? nil : { clipID in host.dispatch(TimelineAction.detachAudio(layer: layer.id, clips: [clipID])) }
                        )
                    }
                    if block.showsVolume {
                        PlayheadReader(playhead: playhead) { parked in
                            VolumeLane(
                                volume: layer.volume,
                                currentTime: timeline.snappedToFrame(parked),
                                pixelsPerSecond: pixelsPerSecond,
                                width: contentWidth,
                                visibleX: visibleX,
                                snap: { timeline.snappedToFrame($0) },
                                onSeek: scrub,
                                onMove: { from, to, copy in host.dispatch(TimelineAction.editVolume(layer: layer.id) { $0.moveKeyframe(at: from, to: to, copying: copy) }) },
                                onDelete: { time in host.dispatch(TimelineAction.editVolume(layer: layer.id) { $0.removeKeyframe(at: time) }) },
                                onEase: { time, choice in host.dispatch(TimelineAction.editVolume(layer: layer.id) { $0.applyEase(choice, at: [time]) }) },
                                clipboard: volumeClipboard(of: layer.id, at: timeline.snappedToFrame(parked))
                            )
                        }
                    }
                    if block.showsParameters {
                        parameterLanes(of: block, pixelsPerSecond: pixelsPerSecond, width: contentWidth)
                    }
                    separator
                }
                // The same banding as the header column, so a layer reads
                // as one band all the way across the window.
                .background(block.index.isMultiple(of: 2) ? Color.clear : Color.white.opacity(0.018))
                .zIndex(drags.zIndex(ofLayer: layer.id))
            }
            // Fills the rest of the area, so media dropped anywhere below the
            // layers (or in an empty area) gets a new layer of its kind there.
            NewLayerDropRow(height: max(newLayerRowHeight, areaHeight - layersHeight), kind: kind, edge: layerEdge) { payloads, x in
                host.dropScenes(
                    payloads, onLayer: nil, at: CMTime(seconds: max(0, Double(x / pixelsPerSecond)), preferredTimescale: 600),
                    newLayer: NewLayerPlace(kind: kind, end: .bottom)
                )
            } onDropObjects: { payloads, x in
                dropObjects(
                    payloads, in: kind, onLayer: nil, end: .bottom,
                    at: CMTime(seconds: max(0, Double(x / pixelsPerSecond)), preferredTimescale: 600)
                )
            }
        }
        .frame(width: contentWidth, alignment: .topLeading)
        .overlay(alignment: .topLeading) { reachBoxes(of: blocks, pixelsPerSecond: pixelsPerSecond, visibleX: visibleX) }
        // The layers' rows and the room below them take what is dropped on
        // them; this is for what lies between, such as an open volume lane.
        // Shapes, generators and files travel as URLs, media as text, so
        // this doesn't catch media.
        .dropDestination(for: ClipDropPayload.self) { payloads, location in
            let time = CMTime(seconds: max(0, Double(location.x / pixelsPerSecond)), preferredTimescale: 600)
            return dropObjects(
                payloads, in: kind, onLayer: blocks.first { location.y >= $0.top && location.y < $0.bottom }?.id,
                end: location.y >= layersHeight ? .bottom : .top, at: time
            )
        }
    }

    /// Puts files, or a shape or a generator (text or a shape) from the
    /// browser, dropped on an area but not on a clip (which handles them
    /// itself) where they landed: a shape or a generator on the layer under
    /// it, or for nil on a new one at `end`; files on a new one. False for
    /// what doesn't go there.
    @discardableResult
    func dropObjects(_ payloads: [ClipDropPayload], in kind: LayerKind, onLayer layerID: UUID?, end: LayerEnd, at time: CMTime) -> Bool {
        let files = payloads.compactMap(\.file)
        if !files.isEmpty {
            host.dropFiles(files, onLayer: nil, at: time, newLayer: NewLayerPlace(kind: kind, end: end))
            return true
        }
        guard kind == .video else { return false }
        if let shape = payloads.first?.shape {
            addShape(shape, onLayer: layerID, end: end, at: time)
            return true
        }
        guard let generator = payloads.first?.generator?.kind else { return false }
        addGenerator(generator, onLayer: layerID, end: end, at: time)
        return true
    }
}
