import CoreMedia
import SwiftUI

/// The settings of the pattern open in the editor, shown while nothing on
/// it is selected: its layout, its cell and its Offset
/// (docs/pattern-designer.md, "A pattern"). They are keyframed here, in the
/// pattern's own time, since the effects panel shows only clips.
struct PatternInspectorGroups: View {
    @Binding var project: EditingProject
    let timelineID: UUID
    let playhead: PlayheadState
    let onSeek: (CMTime) -> Void
    @Environment(KeyframeGraphHUDs.self) private var graphs: KeyframeGraphHUDs?
    @Environment(PatternDesignController.self) private var design: PatternDesignController?

    /// Animates the Offset by `loop`. The designer then shows the finished
    /// pattern, since its other views leave the Offset out.
    private func setLoop(_ loop: PatternLoop) {
        if let timeline = project.timeline(id: timelineID), let refusal = project.refusal(of: loop, on: timeline) {
            return RefusalNotice.shared.tell(refusal)
        }
        guard project.setLoop(loop, onPattern: timelineID) else { return }
        if let design, design.session?.timelineID == timelineID { design.view = .pattern }
        AccessibilityNotification.Announcement("The pattern loops: \(loop.name)").post()
    }

    /// Picks a layout. Another has other lines, so it lets go of the Joins,
    /// and says so.
    private func arrange(_ picked: PatternArrangement) {
        let joined = project.timeline(id: timelineID)?.joinedPointCount ?? 0
        project.editPattern(timelineID) { $0.arrange(picked) }
        guard joined > 0, project.timeline(id: timelineID)?.joinedPointCount == 0 else { return }
        RefusalNotice.shared.tell("Another layout has other lines, so \(joined == 1 ? "a Join was" : "\(joined) Joins were") released.")
    }

    var body: some View {
        if let timeline = project.timeline(id: timelineID), let pattern = timeline.pattern {
            VStack(alignment: .leading, spacing: Design.Space.group) {
                PatternDurationGroup(project: $project, timeline: timeline)
                if !timeline.hasClips {
                    PatternStarterGroup { starter in
                        guard project.start(timelineID, with: starter) else { return }
                        AccessibilityNotification.Announcement("\(starter.name) added").post()
                    }
                }
                InspectorGroup("Pattern") {
                    PatternRow("Layout") {
                        PatternLayoutPicker(
                            project: project, timeline: timeline, selection: pattern.arrangement, playhead: playhead, onPick: arrange
                        )
                    }
                    rows(pattern.freeControls, of: pattern, in: timeline)
                    // With every clip joined there is no art left to follow.
                    rows(
                        timeline.hasUnjoinedArt || pattern.cell.choice(.cellFollowsArt) == OnOff.on || timeline.joinedPointCount == 0
                            ? [.cellFollowsArt, .cellSpacing] : [.cellSpacing],
                        of: pattern, in: timeline, keyframing: false
                    )
                    note(pattern.cell.choice(.cellFollowsArt) == OnOff.on
                         ? "The cell is as large as the art and its Spacing in each frame. Its Center stays where it is set."
                         : "Spacing is the room Fit Cell to Art and Follow Art leave between the art and the cell\u{2019}s edge. Below zero, art overhangs.")
                }
                colors(of: pattern, in: timeline)
                PatternRippleGroup(project: $project, timeline: timeline, playhead: playhead, onSeek: onSeek)
                InspectorGroup("Offset") {
                    rows([.offsetPosition, .offsetScale, .offsetRotation], of: pattern, in: timeline)
                    PatternRow("Loop") { loopMenu(of: pattern) }
                    note("Moves every instance at once, for a scroll or a zoom the cell and its art don't follow.")
                }
            }
        }
    }

    /// The colorings the instances take turns between: the art's own, and
    /// what the others make of it.
    private func colors(of pattern: PatternSetup, in timeline: Timeline) -> some View {
        let count = pattern.coloringCount.number
        return InspectorGroup("Colors") {
            PatternRow("Palette") {
                PatternPalettePicker(project: project, timeline: timeline, setup: pattern, playhead: playhead) { picked in
                    project.editPattern(timelineID) { $0.paint(picked) }
                }
            }
            rows([.colorings], of: pattern, in: timeline, keyframing: false)
            ForEach(0..<(count - 1), id: \.self) { index in
                rows(ControlKind.coloringControls[index], of: pattern, in: timeline)
            }
            if count > 1 {
                let resolved = pattern.resolved(at: playhead.actionTime)
                note(resolved.geometry.hasAlikeNeighbors(resolved.coloring)
                     ? "With this layout \(count == 2 ? "two" : "three") can\u{2019}t keep every neighbor different.\(count == 2 ? " Three can." : "")"
                     : "The first is the art\u{2019}s own colors, and no neighbor has the same. A layer can keep its colors: select a clip on it.")
            } else {
                note("Neighboring instances take turns between the art\u{2019}s own colors and others.")
            }
        }
    }

    private func loopMenu(of pattern: PatternSetup) -> some View {
        Menu("Add a Loop") {
            ForEach(PatternLoop.scrolls, id: \.self) { loop in Button(loop.name) { setLoop(loop) } }
            Divider()
            ForEach(PatternLoop.turns, id: \.self) { loop in Button(loop.name) { setLoop(loop) } }
            Divider()
            Button("Stop Moving") { project.stopLoops(onPattern: timelineID) }
                .disabled(!pattern.offsetMoves)
        }
        .controlSize(.small)
        .fixedSize()
        .help("Scroll the pattern until it looks the same again, or turn it once, over its whole Duration. Replaces the keyframes of the Offset\u{2019}s Position or Rotation.")
    }

    private func rows(_ kinds: [ControlKind], of pattern: PatternSetup, in timeline: Timeline, keyframing: Bool = true) -> some View {
        ForEach(kinds.compactMap { pattern.cell.control($0) }) { control in
            InspectorControlRow(
                control: control, playhead: PlayheadTime(playhead) { timeline.snappedToFrame($0) }, keyframing: keyframing,
                onEdit: { change in project.editPattern(timelineID) { $0.cell.changeControl(control.kind, change) } },
                onSeek: onSeek
            )
            .modifier(GraphItem(show: control.isAnimated ? graphs.map { graphs in
                { graphs.show(ParameterKey(timelineID: timelineID, parameter: .patternCell(control.kind))) }
            } : nil))
        }
    }

}

/// Show Keyframe Graph in the menu of a pattern's row with keyframes.
struct GraphItem: ViewModifier {
    let show: (() -> Void)?

    func body(content: Content) -> some View {
        if let show {
            content
                .contextMenu { Button("Show Keyframe Graph", action: show) }
                .accessibilityAction(named: "Show keyframe graph", show)
        } else {
            content
        }
    }
}

/// Ready-made patterns for one with nothing in it, each a picture to click.
private struct PatternStarterGroup: View {
    let onPick: (PatternStarter) -> Void

    var body: some View {
        InspectorGroup("Start With") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Design.Space.step), count: 3), spacing: Design.Space.step) {
                ForEach(PatternStarter.allCases) { starter in
                    Button { onPick(starter) } label: {
                        VStack(spacing: Design.Space.tight) {
                            // Smaller in a panel too narrow for three.
                            Image(nsImage: PatternStarterPicture.image(starter))
                                .resizable()
                                .aspectRatio(PatternStarterPicture.size, contentMode: .fit)
                                .frame(maxWidth: PatternStarterPicture.size.width)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                            Text(starter.name)
                                .font(Design.Typeface.label)
                                .foregroundStyle(Design.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Fill this pattern with \(starter.name.lowercased()), to change as you like")
                    .accessibilityLabel(starter.name)
                }
            }
            note("Or leave these and draw your own.")
        }
    }
}

/// How long a pattern lasts, in frames, first of its settings and larger
/// than the rest: a new one is a single frame, and gets longer here.
private struct PatternDurationGroup: View {
    @Binding var project: EditingProject
    let timeline: Timeline

    var body: some View {
        InspectorGroup("Duration") {
            InspectorRowLayout(least: 0, spacing: Design.Space.step) {
                PatternDurationField(project: $project, timeline: timeline, isLarge: true)
                // Of one frame it says nothing more, and its button needs the
                // room.
                if !timeline.isOnePicture {
                    Text(timeline.duration.timecode(frameRate: timeline.frameRate))
                        .font(Design.Typeface.numericSmall)
                        .foregroundStyle(Design.textSecondary)
                        .fixedSize()
                        .accessibilityLabel("Duration as timecode")
                        .accessibilityValue(timeline.duration.timecode(frameRate: timeline.frameRate))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            if !timeline.hasClips {
                note("It has no art yet. Shapes, text and stills added to it last this long.")
            } else if project.shortestLength(of: timeline) == nil {
                note("It lasts as long as what is in it. Trim that to change it.")
            } else if project.framesToOffer(timeline) != nil {
                note("It has keyframes, but a single frame to show them in.")
            } else if timeline.isOnePicture {
                note("It is one picture, with no end where it is placed. Give it more frames to animate it.")
            } else if project.isStill(timeline) {
                note("Nothing in it moves, so it has no end where it is placed.")
            } else {
                note("It loops, holds or stops after this, as each clip of it says.")
            }
        }
    }
}

/// A selected pattern clip's Pattern group: the Size of its bounds and its
/// Contents, animated in the effects panel as a shape's settings are.
struct PatternClipInspectorGroup: View {
    @Binding var project: EditingProject
    let timelineID: UUID
    let clip: TimelineClip
    let playhead: PlayheadState
    let onSeek: (CMTime) -> Void
    /// Contents are closed at first, so they aren't taken for Transform's.
    @State private var showsContents: Bool

    init(
        project: Binding<EditingProject>, timelineID: UUID, clip: TimelineClip, playhead: PlayheadState,
        showsContents: Bool = false, onSeek: @escaping (CMTime) -> Void
    ) {
        _project = project
        self.timelineID = timelineID
        self.clip = clip
        self.playhead = playhead
        self.onSeek = onSeek
        _showsContents = State(initialValue: showsContents)
    }

    var body: some View {
        if let timeline = project.timeline(id: timelineID), let placement = clip.patternPlacement {
            let now = PlayheadTime(playhead) {
                timeline.snappedToFrame(clip.shownSourceTime(atTimelineTime: $0, frame: timeline.frameDuration))
            }
            InspectorGroup("Pattern", rowsOf: placement.id) {
                Toggle("Fit to Frame", isOn: Binding(
                    get: { placement.control(.patternSize)?.enabled != true },
                    set: { fits in edit(placement) { $0.setPatternSize(isOwn: !fits, in: timeline.frameSize) } }
                ))
                .toggleStyle(.checkbox)
                .font(Design.Typeface.label)
                .foregroundStyle(Design.textSecondary)
                .help("Fill the timeline\u{2019}s frame, whatever its size. Off, the pattern has a size of its own.")
                if placement.control(.patternSize)?.enabled == true {
                    controls([.patternSize], of: placement, now)
                }
                DisclosureGroup(isExpanded: $showsContents) {
                    VStack(alignment: .leading, spacing: Design.Space.close) {
                        controls([.contentsPosition, .contentsUnits, .contentsScale, .contentsRotation], of: placement, now)
                        Button("Actual Size") {
                            let time = now.current
                            project.setActualSize(ofPatternClips: [clip.id], in: timelineID) { _ in time }
                        }
                        .controlSize(.small)
                        .help("Set the Scale at which a pixel of the pattern is a pixel of the timeline")
                        note("Moves the pattern inside its bounds. Transform moves the bounds with it.")
                        if placement.control(.contentsPosition)?.isAnimated == true, project.pattern(of: clip)?.pattern?.ripples.contains(where: \.enabled) == true {
                            note("The pattern\u{2019}s ripples are carried along, so a scroll here may not end as it began. One of the pattern\u{2019}s own Offset does.")
                        }
                    }
                    .padding(.top, Design.Space.close)
                } label: {
                    Text("Contents").font(Design.Typeface.label).foregroundStyle(Design.textSecondary)
                }
            }
            .environment(\.parameterRowMenuTarget, ParameterRowMenuTarget(timelineID: timelineID, clip: clip))
        }
    }

    private func controls(_ kinds: [ControlKind], of placement: Effect, _ now: PlayheadTime) -> some View {
        InspectorControls(
            effect: placement, kinds: kinds, playhead: now, onEdit: { edit(placement, $0) },
            onSeek: { [clip] time in
                guard let timeline = project.timeline(id: timelineID) else { return }
                onSeek(clip.timelineTime(forShownSourceTime: time, frame: timeline.frameDuration))
            }
        )
    }

    private func edit(_ placement: Effect, _ change: (inout Effect) -> Void) {
        project.editEffect(placement.id, ofClip: clip.id, in: timelineID, change)
    }
}

/// In a pattern: whether the selected clip's layer stops at the cell's edge.
struct CellReachGroup: View {
    @Binding var project: EditingProject
    let timelineID: UUID
    let layerID: UUID

    var body: some View {
        if let timeline = project.timeline(id: timelineID), let layer = timeline.layer(id: layerID), layer.kind == .video {
            InspectorGroup("Its Layer") {
                PatternRow("At the Cell\u{2019}s Edge") {
                    PanelMenuField(
                        glyph: nil, name: "At the Cell\u{2019}s Edge", options: CellReach.allCases.map { ($0, $0.name) }, selection: layer.cellReach
                    ) { picked in project.updateLayer(layerID, in: timelineID) { $0.cellReach = picked } }
                }
                if timeline.pattern.map({ $0.cell.choice(.colorings) != ColoringCount.one || $0.ripplesColors }) == true || layer.keepsColors {
                    toggle("Same Colors in Every Instance", layer.keepsColors) { $0.keepsColors = $1 }
                }
                if timeline.pattern?.ripples.isEmpty == false || layer.holdsStill {
                    toggle("Not in the Ripple", layer.holdsStill) { $0.holdsStill = $1 }
                        .help("Leave the layer as it is while ripples pass, as a background in the gaps they open")
                }
                note(layer.cellReach == .cutToCell
                     ? "The layer stops at the cell\u{2019}s edge, as a background does."
                     : "The layer\u{2019}s art reaches whole into the neighboring instances.")
            }
        }
    }

    private func toggle(_ name: String, _ isOn: Bool, _ set: @escaping (inout TimelineLayer, Bool) -> Void) -> some View {
        Toggle(name, isOn: Binding(get: { isOn }, set: { on in project.updateLayer(layerID, in: timelineID) { set(&$0, on) } }))
            .toggleStyle(.checkbox)
            .font(Design.Typeface.label)
            .foregroundStyle(Design.textSecondary)
    }
}

/// A named control in a pattern's groups, as wide as the others' names.
struct PatternRow<Content: View>: View {
    let name: String
    @ViewBuilder let content: () -> Content

    init(_ name: String, @ViewBuilder content: @escaping () -> Content) {
        self.name = name
        self.content = content
    }

    var body: some View {
        InspectorRowLayout {
            Text(name)
                .font(Design.Typeface.label)
                .foregroundStyle(Design.textSecondary)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: InspectorControlRow.nameWidth, alignment: .leading)
            HStack(spacing: 4) { content() }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A line under a pattern's settings that says what they do.
struct PatternNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Design.Typeface.label)
            .foregroundStyle(Design.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private func note(_ text: String) -> some View {
    PatternNote(text: text)
}
