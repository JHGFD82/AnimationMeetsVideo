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
                InspectorGroup("Pattern") {
                    PatternRow("Layout") {
                        PanelMenuField(
                            glyph: nil, name: "Layout", options: PatternArrangement.offered.map { ($0, $0.name) }, selection: pattern.arrangement,
                            picture: PatternLayoutPicture.image
                        ) { picked in arrange(picked) }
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
                InspectorGroup("Offset") {
                    rows([.offsetPosition, .offsetScale, .offsetRotation], of: pattern, in: timeline)
                    note("Moves every instance at once, for a scroll or a zoom the cell and its art don't follow.")
                }
            }
        }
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

    /// Show Keyframe Graph in the menu of a row with keyframes.
    private struct GraphItem: ViewModifier {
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
}

/// How long a pattern lasts, in frames, first of its settings and larger
/// than the rest: a new one is a single frame, and gets longer here.
private struct PatternDurationGroup: View {
    @Binding var project: EditingProject
    let timeline: Timeline

    var body: some View {
        let frames = timeline.durationInFrames
        let shortest = project.shortestLength(of: timeline)
        InspectorGroup("Duration") {
            HStack(spacing: Design.Space.step) {
                if let shortest {
                    let range = framesAllowed(from: shortest)
                    NumericField(
                        value: Double(frames), unit: " frames", fractionDigits: 0, typeface: Design.Typeface.display,
                        label: { Self.name(Int($0.rounded())) }, dragStep: 0.1, dragRange: Double(range.lowerBound)...Double(range.upperBound),
                        accessibilityName: "Duration"
                    ) { setFrames($0, within: range) }
                    Stepper("Duration", value: Binding(get: { frames }, set: { setFrames(Double($0), within: range) }), in: range)
                        .labelsHidden()
                        .controlSize(.small)
                        .accessibilityValue(Self.name(frames))
                } else {
                    Text(Self.name(frames))
                        .font(Design.Typeface.display)
                        .foregroundStyle(Design.textPrimary)
                        .accessibilityLabel("Duration")
                        .accessibilityValue(Self.name(frames))
                }
                Spacer(minLength: 0)
                Text(timeline.duration.timecode(frameRate: timeline.frameRate))
                    .font(Design.Typeface.numericSmall)
                    .foregroundStyle(Design.textSecondary)
                    .accessibilityLabel("Duration as timecode")
                    .accessibilityValue(timeline.duration.timecode(frameRate: timeline.frameRate))
            }
            if !timeline.hasClips {
                note("It has no art yet. Shapes, text and stills added to it last this long.")
            } else if shortest == nil {
                note("It lasts as long as what is in it. Trim that to change it.")
            } else if frames == 1 {
                note("It is one picture, with no end where it is placed. Give it more frames to animate it.")
            } else if project.isStill(timeline) {
                note("Nothing in it moves, so it has no end where it is placed.")
            } else {
                note("It loops, holds or stops after this, as each clip of it says.")
            }
        }
    }

    /// From the shortest it can be to a day.
    private func framesAllowed(from shortest: CMTime) -> ClosedRange<Int> {
        let least = max(1, Int((shortest.seconds / timeline.frameDuration.seconds).rounded()))
        return least...max(least, Int(86_400 / timeline.frameDuration.seconds))
    }

    private func setFrames(_ frames: Double, within range: ClosedRange<Int>) {
        let frames = frames.rounded().clamped(between: Double(range.lowerBound), and: Double(range.upperBound))
        guard frames.isFinite else { return }
        project.setLength(ofPattern: timeline.id, to: CMTimeMultiply(timeline.frameDuration, multiplier: Int32(frames)))
    }

    private static func name(_ frames: Int) -> String { frames == 1 ? "1 frame" : "\(frames) frames" }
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
        if let layer = project.timeline(id: timelineID)?.layer(id: layerID), layer.kind == .video {
            InspectorGroup("Its Layer") {
                PatternRow("At the Cell\u{2019}s Edge") {
                    PanelMenuField(
                        glyph: nil, name: "At the Cell\u{2019}s Edge", options: CellReach.allCases.map { ($0, $0.name) }, selection: layer.cellReach
                    ) { picked in project.updateLayer(layerID, in: timelineID) { $0.cellReach = picked } }
                }
                note(layer.cellReach == .cutToCell
                     ? "The layer stops at the cell\u{2019}s edge, as a background does."
                     : "The layer\u{2019}s art reaches whole into the neighboring instances.")
            }
        }
    }
}

/// A named control in a pattern's groups, as wide as the others' names.
private struct PatternRow<Content: View>: View {
    let name: String
    @ViewBuilder let content: () -> Content

    init(_ name: String, @ViewBuilder content: @escaping () -> Content) {
        self.name = name
        self.content = content
    }

    var body: some View {
        HStack(spacing: 4) {
            Text(name)
                .font(Design.Typeface.label)
                .foregroundStyle(Design.textSecondary)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: InspectorControlRow.nameWidth, alignment: .leading)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private func note(_ text: String) -> some View {
    Text(text)
        .font(Design.Typeface.label)
        .foregroundStyle(Design.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
}
