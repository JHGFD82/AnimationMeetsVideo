import CoreMedia
import SwiftUI

/// The ripples of the pattern open in the editor (docs/pattern-ripples.md):
/// each one's switch and name, opened to show its settings, keyframed in the
/// pattern's time, and a menu to add one.
struct PatternRippleGroup: View {
    @Binding var project: EditingProject
    let timeline: Timeline
    let playhead: PlayheadState
    let onSeek: (CMTime) -> Void
    @Environment(KeyframeGraphHUDs.self) private var graphs: KeyframeGraphHUDs?
    @Environment(PatternDesignController.self) private var design: PatternDesignController?
    @State private var open: Set<UUID>
    @State private var renamed: UUID?
    @State private var draftName = ""
    @FocusState private var nameIsFocused: Bool

    init(
        project: Binding<EditingProject>, timeline: Timeline, playhead: PlayheadState, open: Set<UUID> = [], onSeek: @escaping (CMTime) -> Void
    ) {
        _project = project
        self.timeline = timeline
        self.playhead = playhead
        self.onSeek = onSeek
        _open = State(initialValue: open)
    }

    /// The designer, while this pattern is open in it.
    private var openDesign: PatternDesignController? { design?.session?.timelineID == timeline.id ? design : nil }

    var body: some View {
        if let pattern = timeline.pattern {
            InspectorGroup("Ripple") {
                ForEach(Array(pattern.ripples.enumerated()), id: \.element.id) { index, ripple in
                    header(ripple, at: index, of: pattern.ripples.count)
                    if open.contains(ripple.id) {
                        settings(of: ripple)
                            .opacity(ripple.enabled ? 1 : 0.5)
                    }
                }
                Menu("Add a Ripple") {
                    ForEach(PatternRippleStart.allCases) { start in Button(start.name) { add(start) } }
                }
                .controlSize(.small)
                .fixedSize()
                .help("Send a wave across the pattern that changes each instance as it passes")
                ForEach(notes(on: pattern), id: \.self) { PatternNote(text: $0) }
            }
            // Shown again after a clip was selected, as it was.
            .onAppear { if let id = openDesign?.openRipple { open.insert(id) } }
        }
    }

    private func notes(on pattern: PatternSetup) -> [String] {
        guard !pattern.ripples.isEmpty else { return ["A wave that crosses the pattern and changes each instance as it passes."] }
        var notes: [String] = []
        if !pattern.ripplesThatOpenGaps.isEmpty, !timeline.layers.contains(where: \.holdsStill) {
            notes.append("Smaller, turned or moved instances leave gaps that show what is behind. To fill them, select a clip on a background layer and turn on Not in the Ripple.")
        }
        if pattern.randomScrolls {
            notes.append("Random goes with each instance, so a scroll doesn\u{2019}t end as it began. Point and Direction do.")
        }
        if pattern.ripples.contains(where: \.hasMovingWaves), timeline.isOnePicture {
            notes.append("The pattern is a single frame. Give it more for the waves to move.")
        }
        return notes
    }

    private func add(_ start: PatternRippleStart) {
        if let refusal = project.refusalOfRipple(on: timeline) { return RefusalNotice.shared.tell(refusal) }
        guard let id = project.addRipple(start, toPattern: timeline.id) else { return }
        // One at a time: each has a long list of settings.
        open = [id]
        // Its art's views are at rest, so the ripple would seem to do nothing.
        openDesign?.openRipple = id
        openDesign?.seesRipple = true
        AccessibilityNotification.Announcement("\(start.name) ripple added").post()
    }

    // MARK: One ripple

    private func header(_ ripple: Effect, at index: Int, of count: Int) -> some View {
        let isOpen = open.contains(ripple.id), name = ripple.displayName
        return HStack(spacing: Design.Space.step) {
            DisclosureChevron(isExpanded: isOpen, label: "\(name)'s settings") {
                toggle(ripple.id)
            }
            Toggle(name, isOn: Binding(get: { ripple.enabled }, set: { on in edit(ripple.id) { $0.enabled = on } }))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .help(ripple.enabled ? "Turn \(name) off" : "Turn \(name) on")
            if renamed == ripple.id {
                TextField("Name", text: $draftName)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .focused($nameIsFocused)
                    .onSubmit { rename(ripple.id) }
                    .onExitCommand { renamed = nil }
                    .onChange(of: nameIsFocused) { _, isFocused in if !isFocused { rename(ripple.id) } }
                    .accessibilityLabel("Name of \(name)")
            } else {
                Text(name)
                    .lineLimit(1)
                    .foregroundStyle(Design.textPrimary)
                    .onTapGesture(count: 2) { beginRename(ripple) }
                    // The switch is called by it.
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 0)
            RowMenu(name: name, help: "Rename, move, duplicate or remove \(name)") {
                Button("Rename\u{2026}") { beginRename(ripple) }
                Button("Duplicate") { duplicate(ripple, at: index) }
                Divider()
                Button("Move Up") { project.moveRipple(ripple.id, ofPattern: timeline.id, toIndex: index - 1) }
                    .disabled(index == 0)
                Button("Move Down") { project.moveRipple(ripple.id, ofPattern: timeline.id, toIndex: index + 1) }
                    .disabled(index == count - 1)
                Divider()
                Button("Remove", role: .destructive) { project.removeRipple(ripple.id, fromPattern: timeline.id) }
            }
        }
        .font(Design.Typeface.label)
    }

    /// The one opened last has its handles in the viewer.
    private func toggle(_ id: UUID) {
        if open.remove(id) != nil {
            if let design = openDesign, design.openRipple == id { design.openRipple = nil }
        } else {
            open.insert(id)
            openDesign?.openRipple = id
        }
    }

    private func beginRename(_ ripple: Effect) {
        draftName = ripple.displayName
        renamed = ripple.id
        nameIsFocused = true
    }

    /// An empty name keeps the one it had.
    private func rename(_ id: UUID) {
        guard renamed == id else { return }
        renamed = nil
        let name = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != timeline.pattern?.ripples.first(id: id)?.displayName else { return }
        edit(id) { $0.name = name }
    }

    private func duplicate(_ ripple: Effect, at index: Int) {
        guard let id = project.duplicateRipple(ripple.id, ofPattern: timeline.id) else { return }
        open = [id]
        openDesign?.openRipple = id
    }

    private func edit(_ id: UUID, _ change: (inout Effect) -> Void) {
        project.editPattern(timeline.id) { $0.changeEffect(id, change) }
    }

    @ViewBuilder
    private func settings(of ripple: Effect) -> some View {
        VStack(alignment: .leading, spacing: Design.Space.close) {
            rows(ControlKind.rippleWaveControls(from: ripple.choice(.rippleFrom) ?? .point), of: ripple)
            caption("At the Top of a Wave")
            rows([.rippleScale, .rippleTurn, .rippleMove, .rippleOpacity], of: ripple)
            rows([.rippleTint, .rippleTintAmount, .rippleHue, .rippleSaturation, .rippleBrightness], of: ripple)
        }
        .padding(.bottom, Design.Space.close)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(Design.Typeface.label)
            .foregroundStyle(Design.textTertiary)
            .accessibilityAddTraits(.isHeader)
            .padding(.top, Design.Space.tight)
    }

    private func rows(_ kinds: [ControlKind], of ripple: Effect) -> some View {
        ForEach(kinds.compactMap { ripple.control($0) }) { control in
            InspectorControlRow(
                // A wave whose speed changed wouldn't come round.
                control: control, playhead: PlayheadTime(playhead) { timeline.snappedToFrame($0) }, keyframing: control.kind != .rippleWaves,
                onEdit: { change in
                    edit(ripple.id) { effect in
                        effect.changeControl(control.kind, change)
                        if control.kind == .rippleWaves { effect.roundWaves() }
                    }
                },
                onSeek: onSeek
            )
            // As far in as the rows with a stopwatch.
            .padding(.leading, control.kind == .rippleWaves ? 22 : 0)
            .modifier(GraphItem(show: control.isAnimated ? graphs.map { graphs in
                { graphs.show(ParameterKey(timelineID: timeline.id, parameter: .patternRipple(control.kind, rippleID: ripple.id))) }
            } : nil))
        }
    }
}

extension ControlKind {
    /// The settings of a ripple's waves that say something, by where they
    /// come from.
    static func rippleWaveControls(from source: RippleSource) -> [ControlKind] {
        let place: [ControlKind] = switch source {
        case .point: [.ripplePoint, .rippleLength]
        case .direction: [.rippleAngle, .rippleLength]
        case .random: []
        }
        return [.rippleFrom] + place + [.rippleWidth, .rippleWaves, .rippleShift, .rippleAmount]
    }
}
