import AppKit
import CoreMedia
import SwiftUI

/// Lift, Gamma or Gain as a wheel: the lean between the channels dragged
/// on it, and what they all have on the slider under it. The arrows move
/// the lean by a fiftieth, a tenth with Shift; Delete and a double-click
/// take it out.
struct ColorWheel: View {
    let hud: KeyframeGraphHUDs
    let key: KeyframeDesignerKey
    let colorID: UUID
    let wheel: WheelBalance.Wheel

    @State private var drag = DesignerDrag()
    /// The balance and time the drag found.
    @State private var held: (balance: WheelBalance, time: CMTime)?
    @FocusState private var isFocused: Bool

    private static let keys: Set<KeyEquivalent> = [.leftArrow, .rightArrow, .upArrow, .downArrow, .delete, .deleteForward]

    var body: some View {
        let time = hud.sourceTime(of: key, followingPlay: false)
        let balance = read(drag.project ?? hud.project, at: time)
        VStack(spacing: Design.Space.close) {
            HStack(spacing: Design.Space.hairline) {
                Text(wheel.kind.name)
                    .font(Design.Typeface.label)
                    .foregroundStyle(Design.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .layoutPriority(1)
                Spacer(minLength: 0)
                NumericField(
                    value: balance.values[0], fractionDigits: 2, dragStep: 0.01, dragRange: wheel.kind.range, accessibilityName: "\(wheel.kind.name), All"
                ) { set(all: $0, at: time) }
                Button { reset(at: time) } label: { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(.icon)
                    .disabled(balance.isNeutral)
                    .help("Take \(wheel.kind.name) back to none")
                    .accessibilityLabel("Reset \(wheel.kind.name)")
            }
            GeometryReader { geometry in
                let side = max(min(geometry.size.width, geometry.size.height), 10)
                Canvas { context, size in draw(balance, in: size, &context) }
                    .frame(width: side, height: side)
                    .contentShape(Circle())
                    .gesture(dragging(radius: side / 2, time))
                    .simultaneousGesture(TapGesture(count: 2).onEnded { lean(to: .zero, at: time) })
                    .focusable()
                    .focusEffectDisabled()
                    .focused($isFocused)
                    .claimsKeys(Self.keys, while: $isFocused)
                    .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { handle($0, time) }
                    .onDeleteKey(while: isFocused) {
                        lean(to: .zero, at: time)
                        return true
                    }
                    .accessibilityElement()
                    .accessibilityLabel("\(wheel.kind.name) Balance")
                    .accessibilityValue(balance.text)
                    .accessibilityHint("The arrows lean it, up to red and right to blue")
                    .accessibilityActions {
                        ForEach(Self.leans, id: \.name) { lean in
                            Button("More \(lean.name)") { nudge(lean.way * 0.05, time) }
                        }
                        Button("No Lean") { self.lean(to: .zero, at: time) }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HeldSlider(
                value: wheel.slider(balance.values[0]).clamped(between: wheel.sliderRange.lowerBound, and: wheel.sliderRange.upperBound), range: wheel.sliderRange
            ) { set(all: wheel.value(slider: $0), at: time) }
            .controlSize(.mini)
            .accessibilityLabel("\(wheel.kind.name), All")
            .accessibilityValue(NumericExpression.format(balance.values[0], maxFractionDigits: 2))
        }
        // As wide as the others, however long its name.
        .frame(minWidth: 0, maxWidth: .infinity)
        .help(wheel.help)
        .onDisappear { drag.drop(hud) }
    }

    private struct Lean {
        var name: String
        var way: SIMD2<Double>
    }

    private static let leans: [Lean] = [("Red", 104.0), ("Green", 224), ("Blue", 344)].map { name, degrees in
        Lean(name: name, way: SIMD2(cos(degrees * .pi / 180), sin(degrees * .pi / 180)))
    }

    private func read(_ project: EditingProject, at time: CMTime) -> WheelBalance {
        let control = project.clipAndLayer(key.clipID, in: key.timelineID)?.clip.effect(id: colorID)?.control(wheel.kind)
        return WheelBalance(wheel, control.flatMap { $0.enabled ? $0.values(at: time) : nil } ?? wheel.kind.defaultValues)
    }

    // MARK: Drawing

    /// Every hue around, as the vectorscope has them, red at 104°.
    private static let hues = Gradient(colors: (0...24).map { Color(hue: 1 - Double($0) / 24, saturation: 0.72, brightness: 0.72) })

    private func draw(_ balance: WheelBalance, in size: CGSize, _ context: inout GraphicsContext) {
        let box = CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 2), middle = CGPoint(x: box.midX, y: box.midY), radius = box.width / 2
        let disc = Path(ellipseIn: box)
        context.fill(disc, with: .conicGradient(Self.hues, center: middle, angle: .degrees(-104)))
        // Dark in the middle, where there is no lean to show.
        context.fill(disc, with: .radialGradient(
            Gradient(stops: [
                .init(color: Design.Surface.well.color, location: 0), .init(color: Design.Surface.well.color.opacity(0.88), location: 0.7),
                .init(color: Design.Surface.well.color.opacity(0.1), location: 1),
            ]), center: middle, startRadius: 0, endRadius: radius
        ))
        context.stroke(disc, with: .color(isFocused ? Design.accent : .white.opacity(0.16)), lineWidth: isFocused ? 2 : 1)
        for (from, to) in [
            (CGPoint(x: box.minX + 6, y: middle.y), CGPoint(x: box.maxX - 6, y: middle.y)), (CGPoint(x: middle.x, y: box.minY + 6), CGPoint(x: middle.x, y: box.maxY - 6)),
        ] {
            context.stroke(Path { $0.move(to: from); $0.addLine(to: to) }, with: .color(.white.opacity(0.1)), lineWidth: 1)
        }
        var place = balance.place
        let far = (place * place).sum().squareRoot()
        if far > 1 { place /= far }
        let puck = CGPoint(x: middle.x + place.x * radius, y: middle.y - place.y * radius)
        if far > 0.005 { context.stroke(Path { $0.move(to: middle); $0.addLine(to: puck) }, with: .color(.white.opacity(0.5)), lineWidth: 1) }
        let dot = Path(ellipseIn: CGRect(x: puck.x - 5, y: puck.y - 5, width: 10, height: 10))
        context.fill(dot, with: .color(Design.Surface.floating.color))
        context.stroke(dot, with: .color(.black.opacity(0.6)), lineWidth: 3.5)
        context.stroke(dot, with: .color(Design.textPrimary), lineWidth: 1.75)
    }

    // MARK: Editing

    /// The puck goes as the pointer does, from where it was, so that a
    /// press doesn't move it.
    private func dragging(radius: CGFloat, _ time: CMTime) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .local)
            .onChanged { value in
                if held == nil {
                    isFocused = true
                    guard !refuses() else { return }
                    hud.history?.nameNextStep("\(wheel.kind.name) Balance")
                    held = (read(hud.project, at: time), time)
                }
                guard let held else { return }
                var from = held.balance.place
                let far = (from * from).sum().squareRoot()
                if far > 1 { from /= far }
                let moved = SIMD2(Double(value.translation.width / radius), Double(-value.translation.height / radius))
                drag.step(hud, key, change(held.balance.leaning(to: from + moved).values, at: held.time))
            }
            .onEnded { _ in
                held = nil
                drag.end(hud)
            }
    }

    /// Tells why when a Keyframing effect writes the control.
    private func refuses() -> Bool {
        guard hud.isDriven(wheel.kind, of: colorID, key) else { return false }
        RefusalNotice.shared.tell(RefusalReason.drivenControl)
        return true
    }

    private func change(_ values: [Double], at time: CMTime) -> (inout EditingProject) -> Void {
        let key = key, colorID = colorID, kind = wheel.kind
        return { $0.setNumbers(values, of: kind, ofEffect: colorID, clip: key.clipID, in: key.timelineID, at: time) }
    }

    private func lean(to place: SIMD2<Double>, at time: CMTime) {
        guard !refuses() else { return }
        hud.history?.nameNextStep("\(wheel.kind.name) Balance")
        hud.onEdit(change(read(hud.project, at: time).leaning(to: place).values, at: time))
    }

    private func nudge(_ by: SIMD2<Double>, _ time: CMTime) {
        lean(to: read(hud.project, at: time).place + by, at: time)
    }

    private func set(all value: Double, at time: CMTime) {
        guard !refuses() else { return }
        var balance = read(hud.project, at: time)
        balance.values[0] = wheel.kind.clamped(value)
        hud.history?.nameNextStep(wheel.kind.name)
        hud.onEdit(change(balance.values, at: time))
    }

    private func reset(at time: CMTime) {
        guard !refuses() else { return }
        hud.history?.nameNextStep("Reset \(wheel.kind.name)")
        hud.onEdit(change(wheel.kind.defaultValues, at: time))
    }

    private func handle(_ press: KeyPress, _ time: CMTime) -> KeyPress.Result {
        let step = press.modifiers.contains(.shift) ? 0.1 : 0.02
        switch press.key {
        case .leftArrow: nudge(SIMD2(-step, 0), time)
        case .rightArrow: nudge(SIMD2(step, 0), time)
        case .upArrow: nudge(SIMD2(0, step), time)
        case .downArrow: nudge(SIMD2(0, -step), time)
        default: return .ignored
        }
        return .handled
    }
}
