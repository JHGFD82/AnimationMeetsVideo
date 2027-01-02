import SwiftUI

/// A Combined Mask's parts, under its own controls (docs/mask-designer.md,
/// "Parts"): each a row with its way of joining the ones above it, its
/// settings folded, and what is in a region indented below it.
extension EffectsPanel {
    @ViewBuilder
    func maskPartRows(_ mask: Effect, _ c: RowContext, effectDimmed: Bool) -> some View {
        let parts = c.clip.effects.maskParts(of: mask.id)
        labelled(
            MaskPartsHeader(
                count: c.clip.effects.everyMaskPart(of: mask.id).count,
                onDesign: onlyEffect == nil ? graphs.map { graphs in
                    { graphs.openMaskDesigner(KeyframeDesignerKey(timelineID: timelineID, clipID: c.clip.id), mask: mask.id) }
                } : nil
            ) { addPartItems(to: mask.id, in: c.clip) },
            lane: emptyLane(c)
        )
        ForEach(parts) { part in
            maskPartRow(part, c, effectDimmed: effectDimmed)
            ForEach(c.clip.effects.maskParts(of: mask.id, within: part.id)) { inner in
                maskPartRow(inner, c, effectDimmed: effectDimmed || !part.enabled)
            }
        }
    }

    @ViewBuilder
    private func maskPartRow(_ effect: Effect, _ c: RowContext, effectDimmed: Bool) -> some View {
        let clip = c.clip
        let expanded = state.expandedParts.contains(effect.id)
        let dimmed = effectDimmed || !effect.enabled
        let key = MaskPartRowKey(
            timelineID: timelineID, clipID: clip.id, effect: effect, expanded: expanded, dimmed: dimmed,
            isRenaming: renamingEffectID == effect.id, showsLanes: showsKeyframeLanes, laneWidth: c.geometry.laneWidth
        )
        VStack(alignment: .leading, spacing: 0) {
            StackRow(key: key) {
                labelled(
                    MaskPartRow(
                        effect: effect,
                        isExpanded: expanded,
                        isDimmed: dimmed,
                        onToggleExpanded: {
                            if expanded { state.expandedParts.remove(effect.id) } else { state.expandedParts.insert(effect.id) }
                        },
                        onSetEnabled: { value in editEffect(effect.id, in: clip) { $0.enabled = value } },
                        onSetMode: { mode in editEffect(effect.id, in: clip) { $0.part?.mode = mode } },
                        onSelect: { state.click(effect: effect.id, in: rowOrder(live(clip))) },
                        onRename: { name in editEffect(effect.id, in: clip) { $0.name = name } },
                        isRenaming: Binding(
                            get: { renamingEffectID == effect.id },
                            set: { renamingEffectID = $0 && effect.missing == nil ? effect.id : nil }
                        )
                    ) { partMenu(effect, in: live(clip)) },
                    lane: emptyLane(c)
                )
            }
            .equatable()
            if expanded, effect.missing == nil {
                controlSections(effect, c, effectDimmed: dimmed)
                if effect.kind == .subjectMask {
                    PlayheadReader(playhead: playhead) { _ in besideLane(subjectMaskSection(effect, c)) }
                }
                if effect.kind.takesInput { inputRow(effect, c, effectDimmed: dimmed) }
            }
        }
        .modifier(SelectedLaneRow(isSelected: state.isPicked(effect.id), showsLanes: showsKeyframeLanes))
        .rowPicking(isSelected: state.isPicked(effect.id), onToggle: { state.click(effect: effect.id, in: rowOrder(clip), as: .toggle) })
    }

    /// `clip` as it is now: a part's row is kept while the parts round it
    /// change (`MaskPartRowKey`), and with it the clip it was drawn from.
    private func live(_ clip: TimelineClip) -> TimelineClip {
        project.clipAndLayer(clip.id, in: timelineID)?.clip ?? clip
    }

    @ViewBuilder
    private func addPartItems(to mask: UUID, within region: UUID? = nil, in clip: TimelineClip) -> some View {
        ForEach(EffectRegistry.current.effects.map(\.kind).filter(\.canBeMaskPart)) { kind in
            Button(kind.name, systemImage: kind.systemImage) {
                guard let added = project.addMaskPart(kind, to: mask, within: region, ofClip: clip.id, in: timelineID) else { return }
                state.expandedParts.insert(added)
                state.select(effect: added)
            }
        }
    }

    @ViewBuilder
    private func partMenu(_ effect: Effect, in clip: TimelineClip) -> some View {
        if let part = effect.part {
            let listed = clip.effects.maskParts(of: part.mask, within: part.within).map(\.id)
            let inside = clip.effects.maskParts(of: part.mask, within: effect.id)
            Button("Move Up") { project.moveMaskPart(effect.id, by: -1, ofClip: clip.id, in: timelineID) }
                .disabled(listed.first == effect.id)
            Button("Move Down") { project.moveMaskPart(effect.id, by: 1, ofClip: clip.id, in: timelineID) }
                .disabled(listed.last == effect.id)
            if part.within == nil {
                Menu("Select Within") { addPartItems(to: part.mask, within: effect.id, in: clip) }
                    .help("Add a part that counts only inside this one")
                let regions = clip.effects.maskParts(of: part.mask).filter { $0.id != effect.id }
                if inside.isEmpty, !regions.isEmpty {
                    Menu("Move Inside") {
                        ForEach(regions) { region in
                            Button(region.displayName) { project.setRegion(region.id, ofPart: effect.id, ofClip: clip.id, in: timelineID) }
                        }
                    }
                }
                Button("Split Off") {
                    guard let made = project.splitOffPart(effect.id, onClip: clip.id, in: timelineID) else { return }
                    state.select(effect: made)
                }
                .disabled(!project.canSplitOffPart(effect.id, onClip: clip.id, in: timelineID))
                .help("Make it a mask of its own in the stack, so effects can go between it and the others. There it only cuts what is left, whatever way it joined.")
            } else {
                Button("Move Out") { project.setRegion(nil, ofPart: effect.id, ofClip: clip.id, in: timelineID) }
            }
            Divider()
        }
        lineSnapItems(effect, in: clip)
        Button("Duplicate") { duplicate(effect, in: clip) }
        Button("Copy") { copy(effect, from: clip) }
        if effect.missing == nil {
            Button("Rename") { renamingEffectID = effect.id }
            keyframeDesignerItem(effect, in: clip)
        }
        Divider()
        Button("Delete", role: .destructive) { delete(effect, from: clip) }
    }

    /// Combine into Mask, Combine All Masks and Separate, in an effect's menu.
    @ViewBuilder
    func maskItems(_ effect: Effect, actedOn: [Effect], in clip: TimelineClip) -> some View {
        let picked = actedOn.map(\.id), all = clip.effects.stackMasks.map(\.id)
        if effect.kind.cutsPicture, effect.missing == nil, effect.kind != .combinedMask || picked.count > 1 {
            Button("Combine into Mask") { combine(picked, in: clip) }
                .disabled(!project.canCombineIntoMask(picked, onClip: clip.id, in: timelineID))
                .help("Make the picked keys and masks one Combined Mask, whose parts can add, subtract and intersect, to work on in the Mask Designer. A Combined Mask picked with them takes them in.")
        }
        if effect.kind.cutsPicture, onlyEffect == nil, all.count > 1, Set(all) != Set(picked) {
            Button("Combine All Masks") { combine(all, in: clip) }
                .disabled(!project.canCombineIntoMask(all, onClip: clip.id, in: timelineID))
                .help("Make every key and mask on this clip one Combined Mask, to work on in the Mask Designer")
        }
        if effect.kind == .combinedMask {
            Button("Separate") {
                project.separateMask(effect.id, onClip: clip.id, in: timelineID)
                state.clear()
            }
            .disabled(!project.canSeparateMask(effect.id, onClip: clip.id, in: timelineID))
            .help(
                "Make each part a mask of its own in the stack, so effects can go between them" + (
                    project.separatesExactly(effect.id, onClip: clip.id, in: timelineID)
                        ? "" : ". Masks in a stack only cut what is left, so what Add or Difference kept can go"
                )
            )
        }
    }

    private func combine(_ ids: [UUID], in clip: TimelineClip) {
        guard let made = project.gatherMasks(ids, onClip: clip.id, in: timelineID) else { return }
        state.select(effect: made.mask)
        if let told = made.told { RefusalNotice.shared.tell(told) }
    }
}

/// What a part's row shows, so it is redrawn only when that changes (see
/// `StackRow`). Not the clip, which every mask drawn in the designer
/// changes: with it in here each new mask redrew the row of every other, so
/// drawing got slower with each one. The row's menu and its clicks read the
/// clip as they are used.
private struct MaskPartRowKey: Equatable {
    var timelineID: UUID
    var clipID: UUID
    var effect: Effect
    var expanded: Bool
    var dimmed: Bool
    var isRenaming: Bool
    var showsLanes: Bool
    var laneWidth: CGFloat
}

extension MaskGathering {
    /// What of it needs a look, in words; nil when the picture is as it was
    /// and nothing was left out.
    var told: String? {
        func list(_ names: [String]) -> String {
            // Several can have one name.
            var seen = Set<String>()
            return names.filter { seen.insert($0).inserted }.map { "\u{201C}\($0)\u{201D}" }.formatted(.list(type: .and))
        }
        var said: [String] = []
        if !passed.isEmpty { said.append("\(list(passed)) \(Set(passed).count == 1 ? "was" : "were") between the masks, so the picture may have changed: check it, or undo.") }
        if !readers.isEmpty { said.append("\(list(readers)) read the picture before one of the masks, and now \(Set(readers).count == 1 ? "reads" : "read") it before all of them: check it, or undo.") }
        if sharesSettings { said.append("The Combined Mask\u{2019}s own settings now work on all of its parts.") }
        if !left.isEmpty { said.append("\(list(left)) stayed apart, since its parts add or its settings differ.") }
        return said.isEmpty ? nil : said.joined(separator: " ")
    }
}

/// The line above a Combined Mask's parts: how many, and a menu to add one.
struct MaskPartsHeader<Items: View>: View {
    let count: Int
    /// Opens the Mask Designer; nil in it.
    var onDesign: (() -> Void)?
    @ViewBuilder let items: () -> Items

    var body: some View {
        HStack(spacing: 6) {
            Text(count == 0 ? "No parts yet, so nothing is cut" : count == 1 ? "1 part" : "\(count) parts")
                .font(Design.Typeface.micro)
                .foregroundStyle(Design.textTertiary)
            Spacer(minLength: 2)
            if let onDesign {
                Button("Mask Designer…", action: onDesign)
                    .controlSize(.small)
                    .help("Draw, combine and step through this mask frame by frame, with the viewer beside it")
            }
            // The designer has its own ways to, over the list.
            if onDesign != nil {
                Menu("Add Part", content: items)
                    .fixedSize()
                    .controlSize(.small)
                    .help("Add a mask, key or matte that joins the others")
            }
        }
        .padding(.leading, EffectsPanelMetrics.controlIndent)
        .padding(.trailing, 8)
        .frame(height: EffectsPanelMetrics.rowHeight + 4)
    }
}

/// One part: its settings' arrow, its switch, how it joins, its name and
/// its menu. One in a region is set further in.
struct MaskPartRow<MenuContent: View>: View {
    let effect: Effect
    let isExpanded: Bool
    let isDimmed: Bool
    let onToggleExpanded: () -> Void
    let onSetEnabled: @MainActor (Bool) -> Void
    let onSetMode: @MainActor (MaskCombining) -> Void
    let onSelect: () -> Void
    let onRename: (String?) -> Void
    @Binding var isRenaming: Bool
    @ViewBuilder let menu: () -> MenuContent

    @State private var draft = ""
    @FocusState private var nameFocused: Bool

    private var mode: MaskCombining { effect.part?.mode ?? .add }

    var body: some View {
        HStack(spacing: 4) {
            DisclosureChevron(isExpanded: isExpanded, label: "\(effect.displayName)'s settings", action: onToggleExpanded)
            Toggle("", isOn: Binding(get: { effect.enabled }, set: { onSetEnabled($0) }))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .controlSize(.small)
                .help(effect.enabled ? "Leave this part out" : "Count this part")
                .accessibilityLabel("\(effect.displayName) on")
            Picker("", selection: Binding(get: { mode }, set: { onSetMode($0) })) {
                ForEach(MaskCombining.allCases) { Label($0.name, systemImage: $0.systemImage).tag($0) }
            }
            .labelsHidden()
            .controlSize(.small)
            .frame(width: 104)
            .help(mode.help)
            .accessibilityLabel("How \(effect.displayName) joins the parts above it")
            Image(systemName: effect.kind.systemImage)
                .font(Design.Typeface.glyphSmall)
                .foregroundStyle(Design.textSecondary)
                .frame(width: 16)
                .accessibilityHidden(true)
            if isRenaming {
                TextField("Name", text: $draft)
                    .textFieldStyle(.plain)
                    .focused($nameFocused)
                    .onSubmit(commitRename)
                    .onExitCommand { isRenaming = false }
                    .onChange(of: nameFocused) { _, focused in if !focused { commitRename() } }
                    .onAppear {
                        draft = effect.displayName
                        nameFocused = true
                    }
            } else {
                Text(effect.displayName)
                    .foregroundStyle(effect.enabled ? Design.textPrimary : Design.textTertiary)
                    .lineLimit(1)
                    .onMouseDown { clicks in if clicks == 2 { isRenaming = true } }
                    .accessibilityLabel("\(effect.displayName), \(mode.name)" + (effect.part?.within == nil ? "" : ", in a region"))
            }
            Spacer(minLength: 2)
            RowMenu(name: effect.displayName, content: menu)
        }
        .font(Design.Typeface.label)
        .opacity(isDimmed ? 0.5 : 1)
        .padding(.leading, effect.part?.within == nil ? 16 : 32)
        .padding(.trailing, 4)
        .frame(height: EffectsPanelMetrics.rowHeight)
        .onMouseDown { _ in onSelect() }
        .background(Design.Surface.raised.color.opacity(0.35))
        .contextMenu { DeferredMenu(menu) }
    }

    private func commitRename() {
        guard isRenaming else { return }
        isRenaming = false
        let name = draft.trimmingCharacters(in: .whitespaces)
        onRename(name.isEmpty || name == effect.kind.name ? nil : name)
    }
}
