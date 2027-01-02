import SwiftUI

/// Everything the viewer's tool picked can be told, each with its name: the
/// popover of the Tool Options button, which is beside the tools at any
/// width (`ViewerControls`). What is changed from one drag to the next is
/// in the rail too (`ViewerToolOptions`); the rest is only here.
struct ViewerToolSettings: View {
    let state: ViewerCanvasState
    /// As `ViewerToolOptions.tape`.
    var tape: (playback: PlaybackModel, isAvailable: Bool)?

    @AppStorage(Preferences.penColor) private var penColor = Preferences.defaultPenColor
    @AppStorage(Preferences.lassoSmoothing) private var smoothing = TraceTool.defaultSmoothing

    /// Whether the rail alone leaves anything out for `tool`.
    static func has(_ tool: ViewerTool) -> Bool { tool != .arrow && tool != .tape }

    private var drawsMask: Bool {
        [.trace, .marquee, .lasso].contains(state.tool) || state.tool == .pen && state.pen.mode == .mask
    }

    var body: some View {
        PopoverFrame {
            Text("\(state.tool.name) Options")
                .font(Design.Typeface.groupTitle)
                .foregroundStyle(Design.textPrimary)
                .accessibilityAddTraits(.isHeader)
            switch state.tool {
            case .arrow: EmptyView()
            case .pen:
                if state.designing.mask == nil { ToolSettingRow("New Path") { NewPathPicker(state: state) } }
                Toggle("Show Matches", isOn: Binding(get: { state.showsMatches }, set: { state.showsMatches = $0 }))
                    .toggleStyle(.checkbox)
                    .font(Design.Typeface.label)
                    .help("On a path\u{2019}s keyframe, draw a line from each point to where it comes from on the keyframe before. Drag a line\u{2019}s end to another point there to pair the two, or press [ or ] for the point picked.")
            case .shape: ToolSettingRow("Shape") { ShapeKindPicker(state: state) }
            case .marquee: ToolSettingRow("Shape") { MarqueeShapePicker(state: state) }
            case .trace: TraceSettings(model: state.trace)
            case .lasso:
                ToolSettingRow("Smoothing", value: "\(smoothing.formatted(.number.precision(.fractionLength(0...1)))) px") {
                    Slider(value: $smoothing, in: TraceTool.smoothings, step: 0.5)
                        .accessibilityLabel("Lasso Smoothing")
                        .accessibilityValue("\(smoothing.formatted()) pixels")
                }
                .help("How far the path may be from the line you draw: more is smoother, with fewer points")
            case .brush:
                ToolSettingRow("Strokes") { BrushModeControl(state: state) }
                ToolSettingRow("Size") { BrushSizeControl() }
            case .tape:
                if let tape { TapeScrubberView(playback: tape.playback, isAvailable: tape.isAvailable) }
            }
            if drawsMask {
                ToolSettingRow("New Shape") { MaskJoinControl(state: state, isNamed: true) }
                // Trace has it among its own.
                if state.tool != .trace {
                    ReachRow(name: "Snap Reach")
                        .help("How far from the mask Snap Mask to Lines looks for a line. Raise it when a line is missed, lower it when the mask goes to the wrong one. It is Trace\u{2019}s Reach too.")
                }
                LineSnapSettings(state: state)
            }
            if [.pen, .trace, .marquee, .lasso].contains(state.tool) {
                ToolSettingRow("Line Color") { PenColorWell(hex: $penColor) }
            }
        }
        .controlSize(.small)
        .preferredColorScheme(.dark)
    }
}

/// A setting with its name before it and, for a slider, its value after.
struct ToolSettingRow<Control: View>: View {
    let name: String
    var value: String?
    let control: Control

    init(_ name: String, value: String? = nil, @ViewBuilder control: () -> Control) {
        self.name = name
        self.value = value
        self.control = control()
    }

    var body: some View {
        HStack(spacing: Design.Space.step) {
            // The control says its own name to VoiceOver.
            Text(name)
                .font(Design.Typeface.label)
                .foregroundStyle(Design.textSecondary)
                .frame(width: 72, alignment: .leading)
                .accessibilityHidden(true)
            control
            if let value {
                Text(value)
                    .font(Design.Typeface.numericSmall)
                    .foregroundStyle(Design.textPrimary)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(width: 46, alignment: .trailing)
                    .accessibilityHidden(true)
            } else {
                Spacer(minLength: 0)
            }
        }
    }
}

/// Snap Mask to Lines, and whose lines it looks at, for each tool that draws
/// masks.
private struct LineSnapSettings: View {
    let state: ViewerCanvasState
    @AppStorage(Preferences.snapLinesFrom) private var source = LineSnapTool.Source.automatic

    /// It can take seconds on a large picture, and a second press meanwhile
    /// does nothing.
    private var isWorking: Bool { state.effects?.lineSnap.isWorking ?? false }

    var body: some View {
        ToolSettingRow("Lines From") {
            Picker("Lines From", selection: $source) {
                ForEach(LineSnapTool.Source.allCases) { Text($0.name).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
        }
        .help("Whose drawn lines Snap Mask to Lines looks for: the clip\u{2019}s own, those of the layers below that show where it is cut away, or whichever the mask fits better")
        HStack(spacing: Design.Space.close) {
            Button(isWorking ? "Finding Lines…" : "Snap Mask to Lines") { state.snapRequest = .shown }
                .help("Clean up the mask picked: move its outline onto the drawn lines near it. What has no line near it stays as you drew it.")
            Button("Snap All Keyframes") { state.snapRequest = .everyKeyframe }
                .help("Do that at each of the mask\u{2019}s keyframes, on the drawing there")
            if isWorking { ProgressView().controlSize(.mini) }
        }
        .disabled(isWorking)
        .font(Design.Typeface.label)
    }
}

/// How far lines are looked for, by Trace from the pointer and by Snap Mask
/// to Lines from the outline: one setting for both.
private struct ReachRow: View {
    /// What VoiceOver calls it.
    let name: String
    @AppStorage(Preferences.traceReach) private var stored = TraceTool.defaultReach

    var body: some View {
        let reach = TraceTool.held(stored)
        ToolSettingRow("Reach", value: "\(Int(reach)) px") {
            Slider(value: Binding(get: { reach }, set: { stored = TraceTool.held($0) }), in: TraceTool.reaches)
                .accessibilityLabel(name)
                .accessibilityValue("\(Int(reach)) pixels")
        }
    }
}

/// Trace's settings: how faint a line counts, how far from the pointer it is
/// looked for, how far a click moves onto one, how wide it may be and which side of it the mask ends on.
private struct TraceSettings: View {
    @Bindable var model: TraceModel

    @AppStorage(Preferences.traceEdge) private var edge = InkTrace.Edge.withLine
    @AppStorage(Preferences.traceReach) private var storedReach = TraceTool.defaultReach
    @AppStorage(Preferences.traceClickSnap) private var snap = TraceTool.defaultSnap
    @AppStorage(Preferences.traceLineWidth) private var lineWidth = InkTrace.defaultLineWidth
    @AppStorage(Preferences.traceSensitivity) private var sensitivity = InkTrace.defaultSensitivity

    private var reach: Double { TraceTool.held(storedReach) }
    private var percent: Int { Int((sensitivity * 100).rounded()) }

    private var isDefault: Bool {
        edge == .withLine && reach == TraceTool.defaultReach && lineWidth == InkTrace.defaultLineWidth
            && sensitivity == InkTrace.defaultSensitivity && snap == TraceTool.defaultSnap
    }

    var body: some View {
        Group {
            ToolSettingRow("Sensitivity", value: "\(percent)%") {
                Slider(value: $sensitivity, in: 0...1) { model.isTuning = $0 }
                    .accessibilityLabel("Trace Sensitivity")
                    .accessibilityValue("\(percent) percent")
            }
            .help("How faint a line may be and still be followed. Higher finds lines between two dark colors; lower keeps to strong ones where the picture is busy.")
            ReachRow(name: "Trace Reach")
            .help("How far from the pointer a line is looked for, in the frame's pixels: smaller strays less, larger forgives a looser hand. [ and ] change it while the viewer is active.")
            ToolSettingRow("Click Snap", value: snap == 0 ? "Off" : "\(Int(snap)) pt") {
                Slider(value: $snap, in: TraceTool.snaps, step: 1)
                    .accessibilityLabel("Click Snap")
                    .accessibilityValue(snap == 0 ? "Off" : "\(Int(snap)) points")
            }
            .help("How far a click moves onto a line, on the screen. Off puts every point exactly where you click. The dot at the pointer shows where it will land.")
            ToolSettingRow("Widest Line") {
                Picker("Widest Line", selection: $lineWidth) {
                    Text("Fine (4 px)").tag(4.0)
                    Text("Normal (8 px)").tag(InkTrace.defaultLineWidth)
                    Text("Bold (16 px)").tag(16.0)
                    Text("Heavy (28 px)").tag(28.0)
                }
                .labelsHidden()
                .fixedSize()
            }
            .help("The thickest a line may be and still be followed as one, not as an area of dark")
            ToolSettingRow("Edge") {
                Picker("Edge", selection: $edge) {
                    ForEach(InkTrace.Edge.allCases) { Text($0.name).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            .help("Which side of the line the mask ends on")
            Toggle("Show Lines Found", isOn: $model.showsLines)
                .toggleStyle(.checkbox)
                .help("Color what counts as a line over the picture. It shows while Sensitivity is dragged, too.")
            HStack(spacing: Design.Space.close) {
                Spacer(minLength: 0)
                Button("Reset") {
                    edge = .withLine
                    storedReach = TraceTool.defaultReach
                    lineWidth = InkTrace.defaultLineWidth
                    snap = TraceTool.defaultSnap
                    sensitivity = InkTrace.defaultSensitivity
                }
                .help("Put Sensitivity, Reach, Click Snap, Widest Line and Edge back")
                .accessibilityLabel("Reset Trace Options")
                .disabled(isDefault)
            }
        }
        .font(Design.Typeface.label)
        .onDisappear { model.isTuning = false }
    }
}
