import SwiftUI

/// The settings a transition's kind offers besides its length and curve,
/// in the inspector's transition row.
struct TransitionSettingsControls: View {
    let transition: ClipTransition
    /// The project's videos, which a matte wipe can take its map from.
    let videos: [MediaClip]
    let onChange: (TransitionOptions) -> Void

    var body: some View {
        let settings = transition.kind.settings
        // A circle looks the same however it is turned.
        let isRound = transition.kind == .iris && transition.options.shape == .circle
        let fill = transition.kind.settings.contains(.fill) ? transition.options.fill : nil
        let numbers = transition.kind.numbers.filter { number in
            switch number {
            case .turns: !isRound
            case .gradientAngle: fill == .gradient && transition.options.gradientRun == .across
            case .footageStart: transition.fillFootage != nil
            default: true
            }
        }
        if !settings.isEmpty || !numbers.isEmpty {
            VStack(alignment: .leading, spacing: Design.Space.close) {
                ForEach(settings, id: \.self) { setting in
                    control(for: setting)
                }
                ForEach(numbers) { row(for: $0) }
                Button("Reset Options") { onChange(transition.kind.defaultOptions) }
                    .help("Put every option of \(transition.kind.name) back as it starts")
                    .disabled(transition.options == transition.kind.defaultOptions)
            }
        }
    }

    @ViewBuilder
    private func row(for number: TransitionNumber) -> some View {
        let kind = transition.kind
        let value = Binding(
            get: { transition.options.value(number, on: kind) },
            set: { value in
                var options = transition.options
                options.set(number, to: value, on: kind)
                onChange(options)
            }
        )
        if number.unit == .toggle {
            Toggle(number.name, isOn: Binding(get: { value.wrappedValue > 0.5 }, set: { value.wrappedValue = $0 ? 1 : 0 }))
                .toggleStyle(.checkbox)
                .font(Design.Typeface.label)
                .help(number.help)
        } else if number == .seed {
            seedRow(value)
        } else if number == .footageStart {
            startRow(value)
        } else {
            NumberSlider(name: number.name, value: value, range: number.range, text: number.text, rounded: { round($0, for: number) })
                .help(number.help)
        }
    }

    /// Whole degrees, quarter turns and whole percents under the slider.
    private func round(_ value: Double, for number: TransitionNumber) -> Double {
        switch number.unit {
        case .percent: (value * 100).rounded() / 100
        case .turns: (value * 4).rounded() / 4
        case .degrees, .whole, .toggle: value.rounded()
        case .seconds: (value * 100).rounded() / 100
        }
    }

    /// Where in the video its footage starts, within how long it is.
    private func startRow(_ value: Binding<Double>) -> some View {
        let number = TransitionNumber.footageStart
        let video = videos.first { $0.id == transition.matteAsset }
        return HStack(spacing: Design.Space.step) {
            Text(number.name)
                .font(Design.Typeface.label)
                .foregroundStyle(Design.textTertiary)
                .frame(width: NumberSlider.nameWidth, alignment: .leading)
            NumericField(
                value: value.wrappedValue, unit: "s", fractionDigits: 2, dragStep: 0.1,
                dragRange: 0...max(video?.duration.seconds ?? number.range.upperBound, 0.1), accessibilityName: number.name
            ) { value.wrappedValue = $0 }
            Spacer(minLength: 0)
        }
        .help(number.help)
    }

    /// What fills the lines, and what that takes; the first color is the
    /// `color` setting's own row.
    @ViewBuilder
    private var fillControls: some View {
        Picker("Fill", selection: binding(\.fill)) {
            ForEach(TransitionFill.allCases) { Text($0.name).tag($0) }
        }
        .help("What the lines show: a color, a gradient, the clip on the other side of the cut, or a video of the project")
        switch transition.options.fill {
        case .color, .otherPicture:
            EmptyView()
        case .gradient:
            Picker("Runs", selection: binding(\.gradientRun)) {
                ForEach(GradientRun.allCases) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented)
            .help("Which way the gradient goes: out from the center, or across the frame at an angle")
        case .footage:
            Picker("Video", selection: binding(\.matte)) {
                Text("None").tag(MatteSource.noise)
                ForEach(videos) { video in
                    Text(video.name).tag(MatteSource.clip(video.id))
                }
            }
            .help("The video that plays in the lines, without its sound")
        }
    }

    /// The color, where it shows: not under lines filled with a picture.
    @ViewBuilder
    private var colorRows: some View {
        let kind = transition.kind, fills = kind.settings.contains(.fill)
        let fill = fills ? transition.options.fill : .color
        if fill == .color || fill == .gradient {
            HeldColorWell(name: fill == .gradient ? "From" : "Color", selection: colorBinding(\.color), supportsOpacity: false)
                .font(Design.Typeface.label)
                .help(fill == .gradient ? "The color the gradient starts with: at the center, or at the left" : kind.colorHelp)
        }
        if fill == .gradient {
            HeldColorWell(name: "To", selection: colorBinding(\.secondColor), supportsOpacity: false)
                .font(Design.Typeface.label)
                .help("The color the gradient ends with")
        }
    }

    private func seedRow(_ value: Binding<Double>) -> some View {
        let number = TransitionNumber.seed
        return HStack(spacing: Design.Space.step) {
            Text(number.name)
                .font(Design.Typeface.label)
                .foregroundStyle(Design.textTertiary)
                .frame(width: NumberSlider.nameWidth, alignment: .leading)
            NumericField(
                value: value.wrappedValue, unit: "", fractionDigits: 0, dragStep: 1, dragRange: number.range, accessibilityName: number.name
            ) { value.wrappedValue = $0 }
            Button {
                // Never the one it has.
                let picked = Double(Int.random(in: 0...9998))
                value.wrappedValue = picked < value.wrappedValue ? picked : picked + 1
            } label: {
                Image(systemName: "dice")
            }
            .accessibilityLabel("Another Pattern")
            .help("Try another pattern")
            Spacer(minLength: 0)
        }
        .help(number.help)
    }

    @ViewBuilder
    private func control(for setting: TransitionSetting) -> some View {
        let kind = transition.kind
        switch setting {
        case .direction:
            Picker("Direction", selection: binding(\.direction)) {
                ForEach(TransitionDirection.allCases) { direction in
                    Image(systemName: direction.systemImage)
                        .accessibilityLabel(direction.name)
                        .tag(direction)
                }
            }
            .pickerStyle(.segmented)
            .help("Which way it moves")
        case .color:
            colorRows
        case .fill:
            fillControls
        case .center:
            fractionSlider("Center across", value: centerBinding(\.x))
            fractionSlider("Center down", value: centerBinding(\.y))
        case .shape:
            Picker("Shape", selection: binding(\.shape)) {
                ForEach(IrisShape.allCases) { Text($0.name).tag($0) }
            }
            .help("The shape the next clip opens in")
        case .count:
            Stepper(value: binding(\.count), in: TransitionOptions.countRange) {
                Text("\(kind.countName): \(transition.options.count)")
                    .font(Design.Typeface.numericSmall)
                    .foregroundStyle(Design.textSecondary)
            }
            .help("How many there are across the frame: more makes each smaller")
        case .order:
            Picker("Order", selection: binding(\.order)) {
                ForEach(GridOrder.allCases) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented)
            .help("Which pieces change first")
        case .amount:
            fractionSlider(kind.amountName, value: binding(\.amount))
        case .zoomMotion:
            Picker("Motion", selection: binding(\.zoomMotion)) {
                ForEach(ZoomMotion.allCases) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented)
            .help("In & Out rushes in and settles back; Forward and Back keep going the same way through the cut")
        case .fringing:
            fractionSlider("Color fringing", value: binding(\.fringing))
                .help("How far the colors part around the center, most in the middle")
        case .bulge:
            fractionSlider("Bulge", value: binding(\.bulge))
                .help("How much the picture swells as through a lens, most in the middle")
        case .matte:
            Picker("Map", selection: binding(\.matte)) {
                Text("Noise").tag(MatteSource.noise)
                ForEach(videos) { video in
                    Text(video.name).tag(MatteSource.clip(video.id))
                }
            }
            .help("Its brightest parts are revealed first: noise, or the first frame of a video")
        }
    }

    private func fractionSlider(_ name: String, value: Binding<Double>) -> some View {
        NumberSlider(name: name, value: value, range: 0...1, text: TransitionNumber.fade.text)
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<TransitionOptions, Value>) -> Binding<Value> {
        Binding(
            get: { transition.options[keyPath: keyPath] },
            set: { value in
                var options = transition.options
                options[keyPath: keyPath] = value
                onChange(options)
            }
        )
    }

    private func centerBinding(_ keyPath: WritableKeyPath<CGPoint, CGFloat>) -> Binding<Double> {
        Binding(
            get: { Double(transition.options.center[keyPath: keyPath]) },
            set: { value in
                var options = transition.options
                options.center[keyPath: keyPath] = CGFloat(value)
                onChange(options)
            }
        )
    }

    private func colorBinding(_ keyPath: WritableKeyPath<TransitionOptions, TransitionColor>) -> Binding<CGColor> {
        Binding(
            get: {
                let color = transition.options[keyPath: keyPath]
                return CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1)
            },
            set: { cgColor in
                guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                      let srgb = cgColor.converted(to: space, intent: .defaultIntent, options: nil),
                      let parts = srgb.components, parts.count >= 3
                else { return }
                var options = transition.options
                options[keyPath: keyPath] = TransitionColor(red: Double(parts[0]), green: Double(parts[1]), blue: Double(parts[2]))
                onChange(options)
            }
        )
    }
}

private extension TransitionKind {
    var colorHelp: String {
        switch self {
        case .wipe: "The color of the line along its edge, once Edge line is over 0%"
        case .flip, .cube: "The color behind the pictures as they turn"
        case .speedLines: "The color of the lines"
        case .lightLeak: "The color of the light"
        default: "The color it passes through"
        }
    }
}

/// A slider labeled with its name and its value as `text` writes it. A
/// drag is held to one side of the project (`HeldSlider`), and the text
/// follows it.
private struct NumberSlider: View {
    let name: String
    let value: Binding<Double>
    let range: ClosedRange<Double>
    let text: (Double) -> String
    var rounded: (Double) -> Double = { $0 }

    static let nameWidth = 92.0

    @State private var dragged: Double?

    var body: some View {
        let shown = text(dragged ?? value.wrappedValue)
        HStack(spacing: Design.Space.step) {
            Text(name)
                .font(Design.Typeface.label)
                .foregroundStyle(Design.textTertiary)
                .frame(width: Self.nameWidth, alignment: .leading)
            HeldSlider(value: value.wrappedValue, range: range, rounded: rounded, onDrag: { dragged = $0 }) { value.wrappedValue = $0 }
                .accessibilityLabel(name)
                .accessibilityValue(shown)
            Text(shown)
                .font(Design.Typeface.numericSmall)
                .foregroundStyle(Design.textSecondary)
                .frame(width: 36, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }
}
