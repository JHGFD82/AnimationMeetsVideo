import CoreMedia
import SwiftUI

struct InspectorPanel: View {
    @Binding var project: EditingProject
    let timelineID: UUID
    var selection: TimelineSelection?
    let info: ResolvedClipInfo?
    let timelineClip: TimelineClip?
    /// Where the playhead is parked. Not read as this body is built, so a
    /// step of it redraws only the rows that show a value at the playhead.
    let playhead: PlayheadState
    let onSeek: (CMTime) -> Void
    let onDeleteSelection: () -> Void
    /// The assets' scene scores, so a trim typed in stops at a cut as a
    /// dragged one does.
    let sceneTracks: () -> [UUID: ChangeScoreTrack]
    /// The surface's graph editor panels.
    @Environment(KeyframeGraphHUDs.self) private var graphs: KeyframeGraphHUDs?
    @Environment(BeatMatchController.self) private var beatMatch: BeatMatchController?
    /// Read for the sound rows during a drag held to one side of the project.
    @Environment(ProjectState.self) private var projectState: ProjectState?
    /// What is picked in the effects panel: here, a gradient whose handles
    /// the viewer shows.
    @Environment(EffectsPanelState.self) private var effectsState: EffectsPanelState?
    @Environment(\.musicView) private var musicView

    init(
        project: Binding<EditingProject>, timelineID: UUID, selection: TimelineSelection? = nil, info: ResolvedClipInfo?,
        timelineClip: TimelineClip?, playhead: PlayheadState, onSeek: @escaping (CMTime) -> Void,
        onDeleteSelection: @escaping () -> Void, sceneTracks: @escaping () -> [UUID: ChangeScoreTrack] = { [:] }
    ) {
        _project = project
        self.timelineID = timelineID
        self.selection = selection
        self.info = info
        self.timelineClip = timelineClip
        self.playhead = playhead
        self.onSeek = onSeek
        self.onDeleteSelection = onDeleteSelection
        self.sceneTracks = sceneTracks
    }

    /// An inspector with the playhead parked at `playheadTime`.
    init(
        project: Binding<EditingProject>, timelineID: UUID, selection: TimelineSelection? = nil, info: ResolvedClipInfo?,
        timelineClip: TimelineClip?, playheadTime: CMTime, onSeek: @escaping (CMTime) -> Void,
        onDeleteSelection: @escaping () -> Void
    ) {
        self.init(
            project: project, timelineID: timelineID, selection: selection, info: info, timelineClip: timelineClip,
            playhead: PlayheadState(time: playheadTime), onSeek: onSeek, onDeleteSelection: onDeleteSelection
        )
    }

    /// The song of a selected clip on a Music layer, which can be beat matched.
    private var beatMatchAsset: MediaClip? {
        guard let selection, case .media(let clip) = info, clip.url != nil, clip.hasAudio,
              project.timeline(id: selection.timelineID)?.layer(id: selection.layerID)?.kind == .music
        else { return nil }
        return clip
    }

    var body: some View {
        // Tab goes from value to value within this panel.
        panelContent.numericFieldTabOrder()
    }

    @ViewBuilder private var panelContent: some View {
        VStack(spacing: 0) {
            if info == nil, project.timeline(id: timelineID)?.isPattern == true {
                ScrollView {
                    PatternInspectorGroups(project: $project, timelineID: timelineID, playhead: playhead, onSeek: onSeek)
                        .padding(Design.Space.group)
                        .keepingLeadingEdge()
                }
            } else if info == nil {
                ContentUnavailableView(
                    "Nothing selected",
                    systemImage: "square.dashed",
                    description: Text("Select a clip on the timeline to see and change what it does.")
                )
                .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    groups.padding(Design.Space.group).keepingLeadingEdge()
                        .onMouseDown { _ in effectsState?.pressedInInspector(of: timelineClip) }
                }
                    .lockedForMotionDesigner(isLocked)
            }
        }
        .panelSurface(.base)
    }

    /// Whether the clip is open in the motion designer, which alone may
    /// change it meanwhile.
    private var isLocked: Bool {
        timelineClip.map { projectState?.lockedClipIDs.contains($0.id) == true } ?? false
    }

    @ViewBuilder
    private var groups: some View {
        VStack(alignment: .leading, spacing: Design.Space.group) {
            sourceSettings

            if let asset = beatMatchAsset, let beatMatch {
                InspectorGroup("Beats") {
                    Text(asset.beatMap.hasNoBeat
                         ? "You marked this song as having no beat, so the timeline shows none."
                         : asset.beatMap.hasConfirmedBeats
                         ? "Beat matched: the timeline shows the beats you confirmed."
                         : "Not beat matched: the timeline shows detected beats, which may be wrong.")
                        .font(Design.Typeface.label)
                        .foregroundStyle(Design.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Beat Match…") { beatMatch.open(assetID: asset.id, in: project) }
                        .help("Open the song in Beat Match to correct its tempo and beats")
                }
            }

            shapeGroups

            if let timelineClip, project.pattern(of: timelineClip) != nil {
                PatternClipInspectorGroup(project: $project, timelineID: timelineID, clip: timelineClip, playhead: playhead, onSeek: onSeek)
            }
            if let selection, let timeline = project.timeline(id: timelineID), timeline.isPattern {
                CellReachGroup(project: $project, timelineID: timelineID, layerID: selection.layerID)
            }

            if let selection, let timelineClip, info != nil {
                InspectorGroup("Trim") {
                    if let timeline = project.timeline(id: timelineID) {
                        ForEach(TrimPoint.allCases, id: \.self) { point in
                            TrimPointRow(
                                project: $project, point: point, clip: timelineClip, timeline: timeline,
                                layerID: selection.layerID, sceneTracks: sceneTracks
                            )
                        }
                    }
                }
                // Its trims run on past its footage; the Loop tool moves
                // its edges.
                .disabled(timelineClip.loop != nil)

                if let timeline = project.timeline(id: timelineID) {
                    if project.playsAudio(timelineClip) {
                        let sourceNow = PlayheadTime(playhead) {
                            timeline.snappedToFrame(timelineClip.sourceTime(atTimelineTime: $0))
                        }
                        InspectorGroup("Sound") {
                            ForEach([AudioProperty.volume, .pan], id: \.self) { property in
                                let keyPath: WritableKeyPath<TimelineClip, AnimatedValue<Double>> = property == .volume ? \.volume : \.pan
                                AudioPropertyRow(
                                    property: property,
                                    value: timelineClip[keyPath: keyPath],
                                    playhead: sourceNow,
                                    onEdit: { change in
                                        project.editClip(timelineClip.id, in: timelineID) { change(&$0[keyPath: keyPath]) }
                                    },
                                    onSeek: { onSeek(timelineClip.timelineTime(forSourceTime: $0)) },
                                    held: { projectState?.held(in: musicView)?.clipAndLayer(timelineClip.id, in: timelineID)?.clip[keyPath: keyPath] },
                                    // A clip's sound is keyframed in the effects panel.
                                    keyframing: false
                                )
                            }
                        }
                    }
                    if let layer = timeline.layer(id: selection.layerID), layer.kind.isAudio {
                        let frameTime = PlayheadTime(playhead) { timeline.snappedToFrame($0) }
                        // Keeps its keyframe buttons: the effects panel shows
                        // a clip, not its layer, so a layer's pan and sound
                        // effects are keyframed nowhere else.
                        InspectorGroup("Layer sound") {
                            AudioPropertyRow(
                                value: layer.volume,
                                playhead: frameTime,
                                onEdit: { change in project.editVolume(of: layer.id, in: timelineID, change) },
                                onSeek: onSeek,
                                onShowGraph: graphs.map { graphs in
                                    { graphs.show(ParameterKey(timelineID: timelineID, parameter: .layerVolume(layerID: layer.id))) }
                                },
                                held: { projectState?.held(in: musicView)?.timeline(id: timelineID)?.layer(id: layer.id)?.volume }
                            )
                            AudioPropertyRow(
                                property: .pan,
                                value: layer.pan,
                                playhead: frameTime,
                                onEdit: { change in project.editPan(of: layer.id, in: timelineID, change) },
                                onSeek: onSeek,
                                onShowGraph: graphs.map { graphs in
                                    { graphs.show(ParameterKey(timelineID: timelineID, parameter: .layerPan(layerID: layer.id))) }
                                },
                                held: { projectState?.held(in: musicView)?.timeline(id: timelineID)?.layer(id: layer.id)?.pan }
                            )
                            LayerSoundEffectsList(project: $project, timelineID: timelineID, layer: layer, playhead: frameTime)
                        }
                    }
                }

                if timelineClip.transitionIn != nil || timelineClip.transitionOut != nil {
                    InspectorGroup("Transitions") {
                        transitionRow(.leading, of: timelineClip, selection: selection)
                        transitionRow(.trailing, of: timelineClip, selection: selection)
                    }
                }

                InspectorGroup("Arrange") {
                    if project.canDetachAudio(timelineClip), project.timeline(id: timelineID)?.isPattern != true {
                        Button("Detach Audio") {
                            project.detachAudio(of: [timelineClip.id], in: timelineID, layer: selection.layerID)
                        }
                        .frame(maxWidth: .infinity)
                        .help("Put the clip\u{2019}s sound on a sound layer of its own, and mute the clip")
                    }
                    Button("Delete Clip", role: .destructive) {
                        project.deleteClip(selection.timelineClipID, in: timelineID, layer: selection.layerID)
                        onDeleteSelection()
                    }
                    .frame(maxWidth: .infinity)
                    .help("Take the clip off the timeline, leaving a gap; its file stays in the project (\u{232B})")
                }
            }

            sourceFacts
        }
    }

    /// What a clip sets of its source: which page of a document it shows,
    /// or how far down an adjustment reaches.
    @ViewBuilder
    private var sourceSettings: some View {
        switch info {
        case .media(let clip):
            if let timelineClip, let count = clip.url.flatMap(DocumentPages.pageCount), count > 1 {
                InspectorGroup("Document") {
                    PageStepper(count: count, page: timelineClip.page) { page in
                        project.editClip(timelineClip.id, in: timelineID) { $0.page = page }
                    }
                }
            }
        case .adjustment:
            if selection != nil, timelineClip != nil {
                InspectorGroup("Adjustment") { reachPicker }
            }
        case .timeline, .graphic, nil:
            EmptyView()
        }
    }

    /// What the source is, last: it can only be read, and what can be
    /// changed comes first.
    private var sourceFacts: some View {
        InspectorGroup("Source") {
            switch info {
            case .media(let clip):
                InspectorRow("Duration", value: clip.duration.formatted, numeric: true)
                if clip.frameRate > 0 {
                    InspectorRow("Frame rate", value: String(format: "%.2f fps", clip.frameRate), numeric: true)
                }
                InspectorRow("Codec", value: clip.codecName)
                InspectorRow("Colour", value: clip.colorSpace.rawValue)
            case .timeline(let timeline):
                InspectorRow("Duration", value: timeline.duration.formatted, numeric: true)
                InspectorRow("Frame size", value: "\(Int(timeline.frameSize.width))×\(Int(timeline.frameSize.height))", numeric: true)
                InspectorRow("Frame rate", value: String(format: "%.2f fps", timeline.frameRate), numeric: true)
                InspectorRow("Colour", value: timeline.colorSpace.rawValue)
            case .adjustment:
                InspectorRow("Kind", value: "Adjustment")
            case .graphic(let title):
                InspectorRow("Kind", value: title == nil ? "Shapes" : "Text")
            case nil:
                EmptyView()
            }
        }
    }

    /// A transition's kind and length, a frame per step, with a way to
    /// remove it.
    @ViewBuilder
    private func transitionRow(_ edge: TransitionEdge, of clip: TimelineClip, selection: TimelineSelection) -> some View {
        if let transition = clip.transition(at: edge), let timeline = project.timeline(id: timelineID) {
            let frames = Int((transition.duration.seconds / timeline.frameDuration.seconds).rounded())
            VStack(alignment: .leading, spacing: Design.Space.close) {
                HStack(spacing: Design.Space.close) {
                    Image(systemName: transition.kind.systemImage)
                        .font(Design.Typeface.label)
                        .foregroundStyle(Design.textSecondary)
                    Text("\(edge == .leading ? "Start" : "End") · \(transition.kind.name)")
                        .font(Design.Typeface.bodyEmphasis)
                        .foregroundStyle(Design.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if let graphs, !transition.kind.isAudio {
                        Button {
                            graphs.openTransitionDesigner(KeyframeDesignerKey(timelineID: timelineID, clipID: clip.id), edge: edge)
                        } label: {
                            Image(systemName: Design.ToolTone.transitionDesigner.systemImage)
                        }
                        .buttonStyle(.icon)
                        .help("Open in the Transition Designer")
                        .accessibilityLabel("Open \(transition.kind.name) at the \(edge == .leading ? "start" : "end") in the Transition Designer")
                    }
                    Button {
                        project.removeTransition(at: edge, of: clip.id, in: timelineID, layer: selection.layerID)
                    } label: {
                        Image(systemName: Design.Symbol.remove)
                    }
                    .buttonStyle(.icon)
                    .help("Remove transition")
                    .accessibilityLabel("Remove \(transition.kind.name) at the \(edge == .leading ? "start" : "end")")
                }
                Stepper(
                    value: Binding(
                        get: { frames },
                        set: { newFrames in
                            project.setTransitionDuration(
                                CMTimeMultiply(timeline.frameDuration, multiplier: Int32(max(1, newFrames))),
                                at: edge, of: clip.id, in: timelineID, layer: selection.layerID, sceneTracks: sceneTracks()
                            )
                        }
                    ),
                    in: 1...Int.max
                ) {
                    Text("\(frames) frames")
                        .font(Design.Typeface.numericSmall)
                        .foregroundStyle(Design.textSecondary)
                }
                TransitionSettingsControls(transition: transition, videos: project.clips.filter { $0.kind == .video }) { options in
                    project.setTransitionOptions(options, at: edge, of: clip.id, in: timelineID, layer: selection.layerID)
                }
                // A transition of sound fades with its kind's shape instead.
                if !transition.kind.isAudio {
                    Menu("Curve: \(transition.curve.preset?.name ?? "Custom")") {
                        ForEach(TransitionCurve.Preset.allCases) { preset in
                            Button("\(preset.name) — \(preset.detail)") {
                                project.setTransitionCurve(
                                    TransitionCurve(preset: preset),
                                    at: edge, of: clip.id, in: timelineID, layer: selection.layerID
                                )
                            }
                        }
                        EaseTemplateMenu(subject: .transition) { template, _ in
                            project.setTransitionCurve(
                                TransitionCurve(template), at: edge, of: clip.id, in: timelineID, layer: selection.layerID
                            )
                        }
                    }
                    .help("The Transition Designer has its points, as does the transition itself, selected on the timeline and zoomed in on")
                }
            }
        }
    }
}

// The shapes and text of a selected clip.
extension InspectorPanel {
    /// For each shape in the clip's stack, in order: a Text effect's words
    /// and type (`TextInspectorGroup`), another shape's own settings
    /// (`ShapeInspectorGroup`), and the fill and stroke of either
    /// (`PaintInspectorGroup`). A Stroke effect has one group, of its
    /// stroke. With more than one shape, each group is titled with its
    /// effect's name.
    @ViewBuilder
    var shapeGroups: some View {
        if let timelineClip, let timeline = project.timeline(id: timelineID) {
            let shapes = timelineClip.effects.filter { $0.kind.isShape && $0.missing == nil }
            let sourceNow = PlayheadTime(playhead) {
                timeline.snappedToFrame(timelineClip.shownSourceTime(atTimelineTime: $0, frame: timeline.frameDuration))
            }
            let named = shapes.count > 1
            ForEach(shapes) { effect in
                let onEdit: ((inout Effect) -> Void) -> Void = { change in
                    project.editEffect(effect.id, ofClip: timelineClip.id, in: timelineID, change)
                }
                let onSeek: (CMTime) -> Void = { onSeek(timelineClip.timelineTime(forShownSourceTime: $0, frame: timeline.frameDuration)) }
                if effect.kind == .text {
                    TextInspectorGroup(
                        effect: effect, prefix: named ? effect.displayName : nil, playhead: sourceNow, onEdit: onEdit, onSeek: onSeek
                    )
                } else {
                    ShapeInspectorGroup(
                        effect: effect, frameSize: timeline.frameSize, playhead: sourceNow, onEdit: onEdit, onSeek: onSeek,
                        combiningNote: timelineClip.effects.combiningNote(for: effect) ?? timelineClip.effects.followingNote(for: effect)
                    )
                }
                if effect.kind == .waveform {
                    WaveformListenGroup(
                        effect: effect, options: project.audioSourceOptions(current: effect.listensTo, in: timeline), onEdit: onEdit
                    )
                }
                // An SVG paints in its file's own colors.
                // A Solid's color is among its own settings. A shape joined
                // to another is painted as that one is.
                if effect.kind.drawsShape, effect.kind != .svg, effect.kind != .solid, !timelineClip.effects.isPainted(byAnother: effect) {
                    PaintInspectorGroup(
                        effect: effect, title: named ? "\(effect.displayName) · Fill & Stroke" : "Fill & Stroke",
                        playhead: sourceNow, onEdit: onEdit, onSeek: onSeek
                    )
                }
            }
            .environment(\.parameterRowMenuTarget, ParameterRowMenuTarget(timelineID: timelineID, clip: timelineClip))
            .environment(\.gradientHost, GradientHost(clip: timelineClip, frameSize: timeline.frameSize))
        }
    }
}

// The reach of a selected adjustment clip.
extension InspectorPanel {
    /// How far down the adjustment clip reaches: every layer below, or down
    /// to a video layer below, as in its context menu.
    @ViewBuilder
    var reachPicker: some View {
        if let selection, let timelineClip, timelineClip.source == .adjustment,
           let timeline = project.timeline(id: timelineID), let layer = timeline.layer(id: selection.layerID) {
            let options = project.reachOptions(below: layer, in: timeline)
            HStack(alignment: .firstTextBaseline, spacing: Design.Space.step) {
                Text("Reach")
                    .font(Design.Typeface.label)
                    .foregroundStyle(Design.textTertiary)
                Spacer(minLength: Design.Space.step)
                Picker("Reach", selection: Binding(
                    get: { timelineClip.reach },
                    set: { project.setReach(ofClip: timelineClip.id, in: timelineID, toLayer: $0) }
                )) {
                    Text("All Layers Below").tag(UUID?.none)
                    ForEach(options) { option in
                        Text("Down to \(project.displayName(of: option, in: timeline))").tag(UUID?.some(option.id))
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                .help("How far down the layers this adjustment changes the picture")
            }
            if project.reachesNothing(timelineClip, on: layer, in: timeline) {
                Text("The layer this adjustment reaches down to is above it, so it reaches nothing.")
                    .font(Design.Typeface.label)
                    .foregroundStyle(Design.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}


private extension View {
    /// Never wider than the panel: a row that doesn't fit runs out at the
    /// right, rather than moving every name past the left edge.
    func keepingLeadingEdge() -> some View {
        frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }
}

/// A block of related controls in the inspector. Each is a raised card on
/// the panel, which is what separates one group of options from the next —
/// the panel itself stays flat so the cards are the only thing with edges.
struct InspectorGroup<Content: View>: View {
    let title: String
    /// The effect whose controls the group shows, and which of them (nil:
    /// all), for Show All in Timeline in the title's context menu.
    var rows: (effectID: UUID, controlIDs: [UUID]?)?
    @ViewBuilder let content: () -> Content
    @Environment(\.parameterRowMenuTarget) private var rowsTarget

    init(_ title: String, rowsOf effectID: UUID? = nil, controls: [UUID]? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.rows = effectID.map { ($0, controls) }
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.close) {
            Text(title)
                .font(Design.Typeface.groupTitle)
                .foregroundStyle(Design.textSecondary)
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .contextMenu {
                    if let rowsTarget, let rows {
                        ParameterRowMenuItems(
                            timelineID: rowsTarget.timelineID, clip: rowsTarget.clip, effectID: rows.effectID, groupControlIDs: rows.controlIDs
                        )
                    }
                }
            VStack(alignment: .leading, spacing: Design.Space.close) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Design.Space.step + 2)
            .beveledChip(fill: Design.Surface.overlay.color, radius: Design.Radius.panel)
        }
    }
}

/// A fact about the selection: its name on the left, its value on the
/// right. Values that are quantities are monospaced, so a column of them
/// lines up and doesn't shuffle as the playhead moves.
struct InspectorRow: View {
    let label: String
    let value: String
    var numeric = false

    init(_ label: String, value: String, numeric: Bool = false) {
        self.label = label
        self.value = value
        self.numeric = numeric
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Design.Space.step) {
            Text(label)
                .font(Design.Typeface.label)
                .foregroundStyle(Design.textTertiary)
            Spacer(minLength: Design.Space.step)
            Text(value)
                .font(numeric ? Design.Typeface.numericSmall : Design.Typeface.label)
                .foregroundStyle(Design.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}
