import CoreMedia
import SwiftUI

struct LayerHeaderRow: View {
    let number: Int
    let layer: TimelineLayer
    /// The layer's custom name, or its default. See `displayName(of:in:)`.
    let displayName: String
    let height: CGFloat
    let canMoveUp: Bool
    let canMoveDown: Bool
    /// Nil for layers with no properties to show (no pictures and no
    /// sound), which get no arrow.
    let isExpanded: Bool?
    let onToggleExpanded: () -> Void
    /// Nil for layers with no video still carrying its sound.
    let isAudioExpanded: Bool?
    let onToggleAudio: () -> Void
    let onDetachAudio: () -> Void
    /// Whether the layer's sound shows each channel apart; nil for layers
    /// with no sound to show (or linked audio that is hidden).
    let isChannelsExpanded: Bool?
    let onToggleChannels: () -> Void
    let onRename: (String?) -> Void
    let onMove: (Int) -> Void
    /// Dragging the header up or down reorders the layers; these get the
    /// vertical distance dragged.
    let onDragChanged: (CGFloat) -> Void
    let onDragEnded: (CGFloat) -> Void
    /// Escape during the drag: the layers stay as they are.
    let onDragCancelled: () -> Void
    /// Selected by clicking the header; Delete then removes the layer.
    let isSelected: Bool
    let onSelect: () -> Void
    let onDelete: () -> Void
    /// Whether a clip of the layer is open in the Motion Designer, which
    /// holds back Clear Layer as it does Delete.
    var hasLockedClip = false
    /// The layer's Color menu: every clip it has now takes the color (the
    /// layer keeps none of its own), and Other… opens the color picker
    /// on them.
    var onSetColor: (BarColor?) -> Void = { _ in }
    var onPickColor: () -> Void = {}
    /// Clear Layer: every clip deleted, the layer kept.
    var onClear: () -> Void = {}
    /// Remove Unused Layers of the layer's area, and whether it has any.
    var hasUnusedLayers = false
    var onRemoveUnused: () -> Void = {}
    /// Hide Layer and Show Layer, for a video layer (`TimelineLayer.canHide`).
    var onToggleHidden: () -> Void = {}
    /// Remove Vocals, for a Music layer (`TimelineLayer.canRemoveVocals`).
    var onToggleVocals: () -> Void = {}
    /// Whether the layer is in a pattern, where it can stop at the cell.
    var inPattern = false
    var onSetCellReach: (CellReach) -> Void = { _ in }
    /// What masks the layer and what it masks, and what the menus about
    /// them do.
    var masks = LayerMaskSummary()
    var maskActions = LayerMaskActions()
    /// For saying where the layer's mask has no clip.
    var playhead: PlayheadState?

    @State private var isEditingName = false
    @State private var draftName: String = ""
    @FocusState private var isNameFieldFocused: Bool
    @State private var escape = EscapableDrag()

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if let isExpanded {
                    DisclosureChevron(
                        isExpanded: isExpanded, label: "Volume of \(displayName)",
                        help: isExpanded ? "Hide volume (⇧L)" : "Show volume (⇧L)",
                        action: onToggleExpanded
                    )
                } else {
                    Color.clear
                }
            }
            .font(Design.Typeface.tag)
            .foregroundStyle(Design.textTertiary)
            .frame(width: 12)
            Text("\(number)")
                .font(Design.Typeface.numericSmall)
                .foregroundStyle(Design.textTertiary)
                .frame(width: 18, alignment: .trailing)
            if layer.isAdjustment {
                Image(systemName: "slider.horizontal.below.rectangle")
                    .font(Design.Typeface.label)
                    .foregroundStyle(Design.ClipTone.adjustment.color)
                    .help("Adjustment layer")
            }
            if isEditingName {
                TextField(displayName, text: $draftName)
                    .font(Design.Typeface.label)
                    .textFieldStyle(.plain)
                    .focused($isNameFieldFocused)
                    .onSubmit { commitRename() }
                    .onExitCommand { isEditingName = false }
                    .onAppear { isNameFieldFocused = true }
                    // A click elsewhere ends editing (`TextEditEnding`),
                    // which commits here, falling back to the footage name
                    // when left blank.
                    .onChange(of: isNameFieldFocused) { _, focused in
                        if !focused { commitRename() }
                    }
            } else {
                Text(displayName)
                    .font(Design.Typeface.label)
                    .foregroundStyle(layer.isHidden ? Design.textTertiary : Design.textPrimary)
                    .lineLimit(1)
                    .onTapGesture(count: 2) {
                        beginRename()
                    }
            }
            Spacer(minLength: 0)
            LayerMaskIcons(summary: masks, displayName: displayName, actions: maskActions, playhead: playhead)
            if layer.canHide {
                Button(action: onToggleHidden) {
                    Image(systemName: layer.isHidden ? "eye.slash" : "eye")
                        .font(Design.Typeface.label)
                        .foregroundStyle(layer.isHidden ? Design.accent : Design.textTertiary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(layer.isHidden ? "Show layer: its clips play again" : "Hide layer: its clips play as gaps")
                .accessibilityLabel("Hide \(displayName)")
                .accessibilityValue(layer.isHidden ? "Hidden" : "Shown")
            }
            if layer.canRemoveVocals { vocalsButton }
            if let isAudioExpanded {
                Button(action: onToggleAudio) {
                    Image(systemName: "waveform")
                        .font(Design.Typeface.label)
                        .foregroundStyle(isAudioExpanded ? Design.accent : Design.textTertiary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isAudioExpanded ? "Hide linked audio" : "Show linked audio")
                .accessibilityLabel("Linked audio of \(displayName)")
                .accessibilityValue(isAudioExpanded ? "Shown" : "Hidden")
            }
            if let isChannelsExpanded {
                Button(action: onToggleChannels) {
                    Image(systemName: "square.split.1x2")
                        .font(Design.Typeface.label)
                        .foregroundStyle(isChannelsExpanded ? Design.accent : Design.textTertiary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isChannelsExpanded ? "Show the sound as one waveform" : "Show each channel (left and right) apart")
                .accessibilityLabel("Separate channels of \(displayName)")
                .accessibilityValue(isChannelsExpanded ? "On" : "Off")
            }
        }
        .padding(.horizontal, Design.Space.step)
        .frame(height: height, alignment: .leading)
        .selectedRow(isSelected)
        .editorAnimation(Design.Motion.select, value: isSelected)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .global)
                .onChanged { value in
                    guard escape.follow(onEscape: onDragCancelled) else { return }
                    onDragChanged(value.translation.height)
                }
                .onEnded { value in
                    guard escape.end() else { return }
                    onDragEnded(value.translation.height)
                }
        )
        .simultaneousGesture(TapGesture().onEnded { onSelect() })
        .help("Click to select, then Delete to remove the layer. Drag to reorder layers.")
        .contextMenu {
            Button("Move Layer Up") { onMove(-1) }
                .disabled(!canMoveUp)
            Button("Move Layer Down") { onMove(1) }
                .disabled(!canMoveDown)
            if layer.canHide {
                Divider()
                Button(layer.isHidden ? "Show Layer" : "Hide Layer", action: onToggleHidden)
                Menu("Masked By") { LayerMaskMenuItems(summary: masks, actions: maskActions) }
                if !masks.masked.isEmpty {
                    Toggle("Also Show", isOn: Binding(get: { masks.showsAsMask }, set: { maskActions.onSetShowsAsMask($0) }))
                }
                if inPattern {
                    Picker("At the Cell\u{2019}s Edge", selection: Binding(get: { layer.cellReach }, set: { onSetCellReach($0) })) {
                        ForEach(CellReach.allCases, id: \.self) { Text($0.name).tag($0) }
                    }
                }
            }
            if layer.canRemoveVocals {
                Divider()
                Toggle("Remove Vocals", isOn: Binding(get: { layer.removesVocals }, set: { _ in onToggleVocals() }))
            }
            if let isAudioExpanded {
                Divider()
                Button(isAudioExpanded ? "Hide Linked Audio" : "Show Linked Audio", action: onToggleAudio)
                if !inPattern { Button("Detach Audio", action: onDetachAudio) }
            }
            if let isChannelsExpanded {
                Divider()
                Button(isChannelsExpanded ? "Hide Channels" : "Show Channels", action: onToggleChannels)
            }
            Divider()
            BarColorMenu(current: clipsColor.color, isMixed: clipsColor.isMixed, onSet: onSetColor, onPickOther: onPickColor)
                .disabled(layer.clips.isEmpty)
            Divider()
            Button("Clear Layer", role: .destructive, action: onClear)
                .disabled(!canClear)
            Button("Delete Layer", role: .destructive, action: onDelete)
            RemoveUnusedLayersButton(kind: layer.kind, hasUnused: hasUnusedLayers, action: onRemoveUnused)
        }
        // A group, so its buttons stay reachable inside it, with the
        // layer's own actions on the group.
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Layer \(number), \(displayName)\(layer.isHidden ? ", hidden" : "")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction { onSelect() }
        .accessibilityActions {
            if canMoveUp { Button("Move layer up") { onMove(-1) } }
            if canMoveDown { Button("Move layer down") { onMove(1) } }
            Button("Rename layer") {
                beginRename()
            }
            if layer.canHide { Button(layer.isHidden ? "Show layer" : "Hide layer", action: onToggleHidden) }
            if layer.canRemoveVocals { Button(layer.removesVocals ? "Bring vocals back" : "Remove vocals", action: onToggleVocals) }
            if inPattern, layer.canHide {
                let other: CellReach = layer.cellReach == .overhangs ? .cutToCell : .overhangs
                Button(other == .overhangs ? "Let it overhang the cell" : "Cut it to the cell") { onSetCellReach(other) }
            }
            if masks.mask != nil {
                Button("Remove mask") { maskActions.onSetSource(nil) }
            } else if let above = masks.aboveName {
                Button("Mask by \(above), the layer above") { maskActions.onSetSource(.above) }
            }
            if !layer.clips.isEmpty {
                Button("Choose color for its clips…", action: onPickColor)
                Button("Use default color for its clips") { onSetColor(nil) }
            }
            if canClear { Button("Clear layer", action: onClear) }
            Button("Delete layer", action: onDelete)
            if hasUnusedLayers { Button("Remove unused layers", action: onRemoveUnused) }
        }
    }

    /// Takes a Music layer's vocals out, or brings them back.
    private var vocalsButton: some View {
        Button(action: onToggleVocals) {
            Image(systemName: layer.removesVocals ? "mic.slash" : "mic")
                .font(Design.Typeface.label)
                .foregroundStyle(layer.removesVocals ? Design.accent : Design.textTertiary)
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(layer.removesVocals ? "Bring the vocals back" : "Remove vocals: the layer's songs play without their singing")
        .accessibilityLabel("Remove vocals of \(displayName)")
        .accessibilityValue(layer.removesVocals ? "On" : "Off")
    }

    /// The color the layer's clips share, for its Color menu: nil when
    /// none has one; mixed when they differ, which marks nothing.
    var clipsColor: (color: BarColor?, isMixed: Bool) {
        let colors = Set(layer.clips.map(\.color))
        return colors.count == 1 ? (colors.first ?? nil, false) : (nil, colors.count > 1)
    }

    /// Clear Layer is offered with clips to clear, none of them open in
    /// the Motion Designer.
    var canClear: Bool { !layer.clips.isEmpty && !hasLockedClip }

    /// The field starts with the name shown, default or not, for its
    /// whole value to be selected and typed over.
    private func beginRename() {
        draftName = displayName
        isEditingName = true
    }

    /// The name as it was changes nothing, so a default name keeps
    /// following the footage; an empty one goes back to the default.
    private func commitRename() {
        guard isEditingName else { return }
        isEditingName = false
        guard draftName != displayName else { return }
        onRename(draftName.isEmpty ? nil : draftName)
    }
}

extension LayerHeaderRow: Equatable {
    /// Whether the header would draw the same, so it needn't be redrawn
    /// (the timeline marks it `.equatable()`). Its closures act on the
    /// layer by ID, so they aren't compared.
    nonisolated static func == (lhs: LayerHeaderRow, rhs: LayerHeaderRow) -> Bool {
        MainActor.assumeIsolated {
            lhs.number == rhs.number && lhs.layer == rhs.layer && lhs.displayName == rhs.displayName
                && lhs.height == rhs.height && lhs.canMoveUp == rhs.canMoveUp && lhs.canMoveDown == rhs.canMoveDown
                && lhs.isExpanded == rhs.isExpanded && lhs.isAudioExpanded == rhs.isAudioExpanded
                && lhs.isChannelsExpanded == rhs.isChannelsExpanded && lhs.isSelected == rhs.isSelected
                && lhs.hasLockedClip == rhs.hasLockedClip && lhs.masks == rhs.masks
                && lhs.hasUnusedLayers == rhs.hasUnusedLayers
        }
    }
}
