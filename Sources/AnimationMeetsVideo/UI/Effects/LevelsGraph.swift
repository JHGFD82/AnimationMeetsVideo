import CoreMedia
import SwiftUI

/// Levels as Photoshop has it (docs/effects-correction.md, "Levels"): the
/// histogram of the picture that reaches the effect, across the whole
/// panel, with a slider under it for the tones that go in, black, the
/// middle and white, and one under a bar from black to white for those they
/// come out between; each number in a field below its thumb. RGB, Red,
/// Green and Blue keep settings of their own, the ones of the channel
/// picked showing.
///
/// A drag is held to one side of the project and is one undo step, and
/// Escape puts it back, as on a tone graph (`ToneGraph`).
struct LevelsGraph: View {
    let effect: Effect
    let levels: [EffectPackage.Graph.Levels]
    /// The clip's source time at the playhead, where edits land.
    let time: CMTime
    var isDimmed = false
    /// Of the picture that reaches the effect; nil until it has been read.
    let histogram: ToneHistogram?
    @Binding var channel: Int
    /// Changes one control of the effect.
    let onEdit: (ControlKind, @escaping (inout EffectControl) -> Void) -> Void

    @Environment(\.projectHistory) private var history
    @Environment(ProjectState.self) private var projectState: ProjectState?
    @State private var drag: Drag?
    /// Escape during a drag, which cancels it.
    @State private var escape: DragEscape?
    /// Whether Escape cancelled this press's drag (see `ValueDragPress`).
    @State private var press = ValueDragPress()

    private struct Drag {
        var part: LevelsSetting.Part
        /// The channel's settings and the thumb's control as the drag found
        /// them.
        var start: LevelsSetting
        var control: EffectControl?
        /// The number it has reached, which the project lags behind.
        var value: Double
    }

    private typealias Part = LevelsSetting.Part

    private var shown: EffectPackage.Graph.Levels { levels[levels.indices.contains(channel) ? channel : 0] }

    /// The picked channel's settings, with the drag's.
    private var setting: LevelsSetting {
        var setting = shown.setting(of: effect, at: time)
        if let drag { setting[drag.part] = drag.value }
        return setting
    }

    /// The histogram of what reaches the picked channel's sliders: for one
    /// of the three, after the levels of them all.
    private var reaching: ToneHistogram? {
        guard shown.tint != .white, let all = levels.first(where: { $0.tint == .white })?.setting(of: effect, at: time), all != .neutral else { return histogram }
        return histogram?.mapped(by: all.apply)
    }

    var body: some View {
        let setting = setting, reaching = reaching
        VStack(alignment: .leading, spacing: 0) {
            header(setting, reaching)
                .padding(.bottom, Design.Space.close)
            FullWidthLayout(ratio: 0.34, heights: 90...180) {
                Canvas { context, size in draw(setting, reaching, in: size, &context) }
            }
            .background(Design.Surface.well.color)
            .accessibilityHidden(true)
            slider(Part.input, setting)
            fields(Part.input, setting)
            Canvas { context, size in drawOutput(in: size, &context) }
                .frame(height: 12)
                .padding(.top, Design.Space.step)
                .accessibilityHidden(true)
            slider(Part.output, setting)
            fields(Part.output, setting)
        }
        .opacity(isDimmed ? 0.55 : 1)
        // Gone mid-drag (its effect deleted or the clip let go of by a key):
        // the drag ends here, or the project stays held.
        .onDisappear(perform: endDrag)
    }

    // MARK: Parts

    private func header(_ setting: LevelsSetting, _ reaching: ToneHistogram?) -> some View {
        HStack(spacing: Design.Space.close) {
            PanelSegmentedPicker(
                name: "Channel",
                segments: levels.indices.map { index in
                    // A dot on one with settings, which would else be out of
                    // sight behind the others.
                    let isSet = levels[index].setting(of: effect, at: time) != .neutral
                    return PanelSegment(value: index, glyph: .text(levels[index].name + (isSet ? " \u{2022}" : "")), name: levels[index].name + (isSet ? ", changed" : ""))
                },
                selection: levels.indices.contains(channel) ? channel : 0, fills: true
            ) { channel = $0 }
            let ends = reaching?.ends(of: shown.tint)
            Button("Auto") { if let ends { stretch(to: ends) } }
                .controlSize(.small)
                .disabled(ends == nil)
                .help("Take the darkest and brightest tones of the picture as black and white")
            Button { reset() } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(.icon)
                .disabled(setting == .neutral)
                .help("Take \(shown.name) back to its defaults")
                .accessibilityLabel("Reset \(shown.name)")
        }
    }

    private func slider(_ parts: [LevelsSetting.Part], _ setting: LevelsSetting) -> some View {
        LevelsSlider(
            thumbs: parts.map { part in
                LevelsSlider.Thumb(
                    part: part, place: setting.place(of: part), gray: Self.gray(of: part),
                    name: "\(shown.name) \(part.name)", value: NumericExpression.format(setting[part], maxFractionDigits: 2) + shown.control(part).unit
                )
            },
            onDrag: dragStep, onDragEnded: {
                press.release()
                endDrag()
            },
            onNudge: { part, by in
                let setting = self.setting
                set(part, to: setting.value(of: part, at: setting.place(of: part) + by))
            },
            onReset: { set($0, to: LevelsSetting.neutral[$0]) }
        )
        // Another channel's thumbs aren't the ones picked.
        .id(channel)
    }

    private static func gray(of part: LevelsSetting.Part) -> Double {
        switch part {
        case .inputBlack, .outputBlack: 0.05
        case .gamma: 0.5
        case .inputWhite, .outputWhite: 1
        }
    }

    /// The numbers under their thumbs' ends of the slider, as Photoshop
    /// has them: black at the left, white at the right.
    private func fields(_ parts: [LevelsSetting.Part], _ setting: LevelsSetting) -> some View {
        HStack(spacing: Design.Space.tight) {
            ForEach(parts) { part in
                if part != parts.first { Spacer(minLength: 0) }
                let kind = shown.control(part)
                HStack(spacing: Design.Space.tight) {
                    Text(part.name)
                        .font(Design.Typeface.micro)
                        .foregroundStyle(Design.textTertiary)
                        .lineLimit(1)
                        .decorative()
                    NumericField(
                        value: setting[part], unit: kind.unit, fractionDigits: part == .gamma ? 2 : 1, dragStep: part == .gamma ? 0.01 : 0.5,
                        dragRange: kind.range, accessibilityName: "\(shown.name) \(part.name)"
                    ) { set(part, to: $0) }
                }
            }
        }
        .padding(.top, Design.Space.hairline)
    }

    // MARK: Editing

    private func set(_ part: LevelsSetting.Part, to value: Double) {
        let time = time
        onEdit(shown.control(part)) { control in
            control.enabled = true
            control.setComponent(0, to: value, at: time)
        }
    }

    /// Several numbers as one undo step.
    private func set(_ values: [(LevelsSetting.Part, Double)]) {
        history?.beginGesture()
        for (part, value) in values { set(part, to: value) }
        // After the last edit has reached the project.
        Task { @MainActor in history?.endGesture() }
    }

    private func stretch(to ends: ClosedRange<Double>) {
        set([(.inputBlack, ends.lowerBound * 100), (.inputWhite, ends.upperBound * 100)])
    }

    private func reset() {
        let setting = setting
        set(LevelsSetting.Part.allCases.filter { setting[$0] != LevelsSetting.neutral[$0] }.map { ($0, LevelsSetting.neutral[$0]) })
    }

    private func dragStep(_ part: LevelsSetting.Part, to place: Double) {
        if drag == nil {
            guard press.mayBegin else { return }
            history?.beginGesture()
            escape = DragEscape { cancelDrag() }
            let start = shown.setting(of: effect, at: time)
            drag = Drag(part: part, start: start, control: effect.control(shown.control(part)), value: start[part])
            projectState?.beginHold()
        }
        guard var held = drag else { return }
        held.value = held.start.value(of: held.part, at: place)
        drag = held
        if let projectState {
            projectState.hold { set(held.part, to: held.value) }
        } else {
            set(held.part, to: held.value)
        }
    }

    /// The drag let go: its last step goes to the project, as one undo.
    private func endDrag() {
        guard let held = drag else { return }
        finish()
        set(held.part, to: held.value)
        Task { @MainActor in history?.endGesture() }
    }

    /// Escape during the drag: the control goes back as it was, keyframes
    /// and all, and the rest of the press drags nothing.
    private func cancelDrag() {
        guard let held = drag else { return }
        press.cancel()
        finish()
        let kind = shown.control(held.part)
        onEdit(kind) { $0 = held.control ?? EffectControl(kind: kind) }
        Task { @MainActor in history?.endGesture() }
    }

    private func finish() {
        escape?.end()
        escape = nil
        projectState?.endHold()
        drag = nil
    }

    // MARK: Drawing

    private func draw(_ setting: LevelsSetting, _ histogram: ToneHistogram?, in size: CGSize, _ context: inout GraphicsContext) {
        let plot = CGRect(origin: .zero, size: size).insetBy(dx: LevelsSlider.inset, dy: 0)
        func x(_ part: LevelsSetting.Part) -> CGFloat { plot.minX + CGFloat(setting.place(of: part)) * plot.width }
        let black = x(.inputBlack), white = x(.inputWhite)
        if let histogram {
            // What goes to black or white is drawn faint.
            let shape = histogram.shape(of: shown.tint, in: plot.inset(top: Design.Space.tight)), ink = shown.tint.color
            context.fill(shape, with: .color(ink.opacity(0.22)))
            var kept = context
            kept.clip(to: Path(CGRect(x: black, y: 0, width: max(white - black, 0), height: size.height)))
            kept.fill(shape, with: .color(ink.opacity(0.62)))
        }
        for (part, opacity) in [(Part.inputBlack, 0.35), (.gamma, 0.2), (.inputWhite, 0.35)] {
            context.fill(Path(CGRect(x: x(part) - 0.5, y: 0, width: 1, height: size.height)), with: .color(Color.white.opacity(opacity)))
        }
    }

    private func drawOutput(in size: CGSize, _ context: inout GraphicsContext) {
        let bar = CGRect(origin: .zero, size: size).insetBy(dx: LevelsSlider.inset, dy: 0)
        let white = shown.tint == .white ? Color.white : shown.tint.color
        context.fill(Path(bar), with: .linearGradient(Gradient(colors: [.black, white]), startPoint: bar.origin, endPoint: CGPoint(x: bar.maxX, y: bar.minY)))
        context.stroke(Path(bar.insetBy(dx: 0.5, dy: 0.5)), with: .color(Color.white.opacity(0.16)), lineWidth: 1)
    }
}

private extension CGRect {
    func inset(top: CGFloat) -> CGRect { CGRect(x: minX, y: minY + top, width: width, height: max(height - top, 0)) }
}
