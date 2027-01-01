import SwiftUI

/// The viewer's tools in its rail, built as `TimelineToolPicker` is: Arrow,
/// Pen (P), Shape (⇧S), Trace (⇧P), Marquee (⇧M), Lasso (⇧O), the Subject
/// Mask's Brush and, with a player to scrub, the Tape Scrubber; in the Mask
/// Designer, those that work on its mask (`ViewerCanvasState.offers`). In a rail
/// too narrow for a button each they are one menu, which shows the tool
/// picked (`ViewerControls`). What the tool picked can be told is beside
/// them (`ViewerToolOptions`).
struct ViewerToolPicker: View {
    let state: ViewerCanvasState
    /// Whether there is a player for the tape scrubber.
    var offersTape = false
    var isMenu = false

    private var tools: [ViewerTool] {
        ViewerTool.allCases.filter { state.offers($0) && ($0 != .tape || offersTape) }
    }

    private var tool: Binding<ViewerTool> { Binding(get: { state.tool }, set: { state.pick($0) }) }

    var body: some View {
        Group {
            if isMenu {
                Menu {
                    Picker("Tool", selection: tool) {
                        ForEach(tools) { Label($0.name, systemImage: $0.systemImage).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    Image(systemName: state.tool.systemImage)
                }
                .menuStyle(.borderlessButton)
                .tint(state.tool == .arrow ? Design.textSecondary : Design.accent)
            } else {
                Picker("Tool", selection: tool) {
                    ForEach(tools) { tool in
                        Image(systemName: tool.systemImage)
                            .help(tool.help)
                            .accessibilityLabel(tool.name)
                            .tag(tool)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
        }
        .fixedSize()
        .help(state.tool.help)
        .accessibilityLabel("Viewer Tool")
        .accessibilityValue(state.tool.name)
    }
}

/// What the tool picked is told from one drag to the next: the pen's
/// Shape | Mask, which says what a new path becomes (see docs/pen-tool.md,
/// "Picking the pen"); the brush's ⊕ and ⊖, which say whether it adds to the
/// mask or removes from it, and its size; the tape scrubber's dial. All it
/// can be told, by name, is in the Tool Options button's popover
/// (`ViewerToolSettings`).
struct ViewerToolOptions: View {
    let state: ViewerCanvasState
    /// The player the tape scrubber plays, and whether it can (Main is
    /// open); nil where there is none.
    var tape: (playback: PlaybackModel, isAvailable: Bool)?
    /// Only for its size: the dial starts its sound as it appears, so its
    /// room stands in for it.
    var isMeasured = false

    /// Whether `tool` has any.
    static func has(_ tool: ViewerTool) -> Bool { tool != .arrow }

    var body: some View {
        HStack(spacing: Design.Space.close) {
            if state.tool == .pen, state.designing.mask == nil { NewPathPicker(state: state) }
            if state.tool == .shape { ShapeKindPicker(state: state) }
            if state.tool == .marquee { MarqueeShapePicker(state: state) }
            if [.trace, .marquee, .lasso].contains(state.tool) || state.tool == .pen && state.pen.mode == .mask { MaskJoinControl(state: state) }
            if state.tool == .trace { TraceControls(model: state.trace) }
            if state.tool == .brush {
                BrushModeControl(state: state)
                BrushSizeControl()
            }
            if state.tool == .tape, let tape {
                if isMeasured {
                    Color.clear.frame(width: TapeScrubberView.slit.width, height: TapeScrubberView.slit.height)
                } else {
                    TapeScrubberView(playback: tape.playback, isAvailable: tape.isAvailable)
                }
            }
        }
    }
}

/// Whether a new path of the pen's is a shape or a mask.
struct NewPathPicker: View {
    let state: ViewerCanvasState

    var body: some View {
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
    }
}

/// Which shape the marquee drags out.
struct MarqueeShapePicker: View {
    let state: ViewerCanvasState

    var body: some View {
        Picker("Marquee", selection: Binding(get: { state.marquee }, set: { state.marquee = $0 })) {
            ForEach(TraceTool.Marquee.Shape.allCases) { shape in
                Image(systemName: shape.systemImage).help(shape.name).accessibilityLabel(shape.name).tag(shape)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .controlSize(.small)
        .accessibilityLabel("Marquee")
        .accessibilityValue(state.marquee.name)
    }
}

/// Which shape the Shape tool draws.
struct ShapeKindPicker: View {
    let state: ViewerCanvasState

    var body: some View {
        Picker("Shape", selection: Binding(get: { state.drawnShape }, set: { state.drawnShape = $0 })) {
            ForEach(ShapeDrawing.kinds, id: \.self) { kind in
                Image(systemName: kind.systemImage).help(kind.name).accessibilityLabel(kind.name).tag(kind)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .controlSize(.small)
        .accessibilityLabel("Shape")
        .accessibilityValue(state.drawnShape.name)
    }
}

/// The path color's well: a swatch that opens the 64 colors bars have and
/// the Mac's color picker (`BarColorPanel`). Remembered per Mac.
struct PenColorWell: View {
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

/// How a mask drawn joins the one picked: in its place, or added to it,
/// taken from it and so on, which makes them one Combined Mask.
struct MaskJoinControl: View {
    let state: ViewerCanvasState
    /// Says which it is beside the picture.
    var isNamed = false

    var body: some View {
        Menu {
            Picker("New Shape", selection: Binding(get: { state.maskJoin }, set: { state.maskJoin = $0 })) {
                Label("Replace", systemImage: "arrow.triangle.swap").tag(MaskCombining?.none)
                ForEach(MaskCombining.allCases) { Label($0.name, systemImage: $0.systemImage).tag(Optional($0)) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            let picture = state.maskJoin?.systemImage ?? "arrow.triangle.swap"
            if isNamed { Label(name, systemImage: picture) } else { Image(systemName: picture) }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("What a shape you draw does to the mask picked in the effects panel: \(name). Hold Shift as you start to add, Option to take away, both to intersect.")
        .accessibilityLabel("New Shape")
        .accessibilityValue(name)
    }

    private var name: String { state.maskJoin?.name ?? "Replace" }
}

/// Whether the brush adds to the Subject Mask or removes from it: a circle
/// with a plus, a circle with a minus. The one lit is what a stroke does
/// now, so it swaps while Option is held, which turns the brush the other
/// way for that stroke; a click picks the way it goes without Option.
struct BrushModeControl: View {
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
struct BrushSizeControl: View {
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
