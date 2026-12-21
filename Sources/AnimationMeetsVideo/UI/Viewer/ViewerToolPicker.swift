import SwiftUI

/// The viewer's tools in its rail, built as `TimelineToolPicker` is: Arrow,
/// Pen (P), Trace (⇧P), the Subject Mask's Brush and, with a player to scrub, the Tape
/// Scrubber. Beside them, while the pen is picked, Shape | Mask, which says
/// what a new path becomes, and the well of the path color (see
/// docs/pen-tool.md, "Picking the pen"); while the brush is, ⊕ and ⊖,
/// which say whether it adds to the mask or removes from it, and its size;
/// while the tape scrubber is, its dial.
struct ViewerToolPicker: View {
    let state: ViewerCanvasState
    /// The player the tape scrubber plays, and whether it can (Main is
    /// open); nil where there is none, which leaves the tool out.
    var tape: (playback: PlaybackModel, isAvailable: Bool)?

    private var tools: [ViewerTool] {
        ViewerTool.allCases.filter { $0 != .tape || tape != nil }
    }

    @AppStorage(Preferences.penColor) private var penColor = Preferences.defaultPenColor

    var body: some View {
        HStack(spacing: Design.Space.close) {
            Picker("Tool", selection: Binding(get: { state.tool }, set: { state.pick($0) })) {
                ForEach(tools) { tool in
                    Image(systemName: tool.systemImage)
                        .help(tool.help)
                        .accessibilityLabel(tool.name)
                        .tag(tool)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help(state.tool.help)
            .accessibilityLabel("Viewer Tool")
            .accessibilityValue(state.tool.name)
            if state.tool == .pen {
                Picker("New Path", selection: Binding(get: { state.pen.mode }, set: { state.pen.mode = $0 })) {
                    ForEach(PenState.Mode.allCases) { mode in
                        Text(mode.name).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .controlSize(.small)
                .help("What a new path becomes: a shape on its own layer, or a mask on the selected clip")
                .accessibilityLabel("New Path")
                .accessibilityValue(state.pen.mode.name)
                PenColorWell(hex: $penColor)
            }
            if state.tool == .trace { TraceControls(model: state.trace) }
            if state.tool == .brush {
                BrushModeControl(state: state)
                BrushSizeControl()
            }
            if state.tool == .tape, let tape {
                TapeScrubberView(playback: tape.playback, isAvailable: tape.isAvailable)
            }
        }
    }
}

/// The path color's well: a swatch that opens the 64 colors bars have and
/// the Mac's color picker (`BarColorPanel`). Remembered per Mac.
private struct PenColorWell: View {
    @Binding var hex: String

    private var color: BarColor { BarColor(hex: hex) ?? BarColor(hex: Preferences.defaultPenColor)! }

    var body: some View {
        Menu {
            Button("Magenta (Default)") { hex = Preferences.defaultPenColor }
            Divider()
            ForEach(BarColor.presetRows.indices, id: \.self) { row in
                Picker("Colors, row \(row + 1)", selection: Binding<BarColor?>(
                    get: { color },
                    set: { if let picked = $0 { hex = picked.hex } }
                )) {
                    ForEach(BarColor.presetRows[row]) { preset in
                        Image(nsImage: ColorSwatch.image(preset.color, checked: preset.color == color))
                            .help(preset.name)
                            .accessibilityLabel(preset.name)
                            .tag(Optional(preset.color))
                    }
                }
                .pickerStyle(.palette)
                .paletteSelectionEffect(.custom)
                .labelsHidden()
            }
            Divider()
            Button("Other…") {
                BarColorPanel.shared.show(current: color) { picked in hex = picked.hex }
            }
        } label: {
            // Its own picture: a menu button draws a symbol as a template.
            Image(nsImage: ColorSwatch.image(color, side: 16))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("The color paths are drawn in over the picture")
        .accessibilityLabel("Path Color")
        .accessibilityValue(color.name)
    }
}

/// Whether the brush adds to the Subject Mask or removes from it: a circle
/// with a plus, a circle with a minus. The one lit is what a stroke does
/// now, so it swaps while Option is held, which turns the brush the other
/// way for that stroke; a click picks the way it goes without Option.
private struct BrushModeControl: View {
    let state: ViewerCanvasState

    var body: some View {
        HStack(spacing: 0) {
            ForEach(SubjectBrush.Mode.allCases) { mode in
                let lit = state.brushPaints == mode
                Button {
                    state.brushMode = mode
                } label: {
                    Image(systemName: lit ? mode.systemImage + ".fill" : mode.systemImage)
                }
                .buttonStyle(IconButtonStyle(isOn: lit))
                .help(Self.help(mode))
                .accessibilityLabel(mode.name)
                .accessibilityAddTraits(state.brushMode == mode ? .isSelected : [])
            }
        }
    }

    private static func help(_ mode: SubjectBrush.Mode) -> String {
        switch mode {
        case .add: "Add to Mask: strokes make what they cover the subject (hold Option to remove instead)"
        case .remove: "Remove from Mask: strokes make what they cover the background (hold Option to add instead)"
        }
    }
}

/// The Subject Mask brush's size (`SubjectBrush`): a slider that moves
/// evenly through small sizes and large, and the size in pixels. [ and ]
/// change it too, from the viewer.
private struct BrushSizeControl: View {
    @AppStorage(Preferences.subjectBrushSize) private var stored = SubjectBrush.defaultSize

    private var size: Double { SubjectBrush.held(stored) }

    var body: some View {
        HStack(spacing: Design.Space.close) {
            Slider(
                value: Binding(get: { log(size) }, set: { stored = SubjectBrush.held(exp($0)) }),
                in: log(SubjectBrush.sizes.lowerBound)...log(SubjectBrush.sizes.upperBound)
            )
            .controlSize(.small)
            .frame(width: 90)
            .accessibilityLabel("Brush Size")
            .accessibilityValue("\(Int(size)) pixels")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: stored = SubjectBrush.larger(than: size)
                case .decrement: stored = SubjectBrush.smaller(than: size)
                @unknown default: break
                }
            }
            Text("\(Int(size)) px")
                .font(Design.Typeface.micro)
                .monospacedDigit()
                .foregroundStyle(Design.textSecondary)
                .frame(minWidth: 40, alignment: .leading)
                .accessibilityHidden(true)
        }
        .help("The brush's size, in the frame's pixels: [ and ] change it while the viewer is active")
    }
}
