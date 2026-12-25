import CoreMedia
import SwiftUI

/// The sound a Waveform listens to, as heard now, with the settings that
/// depend on it dragged on it: its spectrum with the Frequencies as two
/// posts and the Floor as a line, or in Level, how loud it was over the
/// last seconds with the Floor.
struct WaveformSoundChart: View {
    let hud: KeyframeGraphHUDs
    let key: KeyframeDesignerKey
    let waveID: UUID
    /// Nil until the sound has been heard.
    let heard: WaveformListening?

    enum Grip: Hashable { case low, high, range, floor }

    @State private var drag = DesignerDrag()
    @State private var held: (grip: Grip, wave: Effect, time: CMTime)?
    @State private var picked: Grip?
    @FocusState private var isFocused: Bool

    private static let keys: Set<KeyEquivalent> = [.leftArrow, .rightArrow, .upArrow, .downArrow, .tab, .backTab]
    private static let inset = EdgeInsets(top: 22, leading: 34, bottom: 18, trailing: 12)
    /// The bottom of the chart, in decibels. A Floor below it sits there.
    nonisolated static let bottom = -100.0

    var body: some View {
        let time = hud.sourceTime(of: key, followingPlay: false)
        let project = drag.project ?? hud.project
        GeometryReader { geometry in
            if let wave = project.clipAndLayer(key.clipID, in: key.timelineID)?.clip.effect(id: waveID) {
                let plot = CGRect(
                    x: Self.inset.leading, y: Self.inset.top, width: max(geometry.size.width - Self.inset.leading - Self.inset.trailing, 10),
                    height: max(geometry.size.height - Self.inset.top - Self.inset.bottom, 10)
                )
                let marks = Marks(wave, at: time)
                ZStack(alignment: .topLeading) {
                    Canvas { context, _ in draw(marks, in: plot, &context) }
                        .accessibilityHidden(true)
                    elements(marks, plot, time)
                }
                .contentShape(Rectangle())
                .gesture(dragging(marks, plot, time))
            }
        }
        .sunken(.sunken)
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .claimsKeys(Self.keys, while: $isFocused)
        .onKeyPress(keys: Self.keys) { press in handle(press, time) }
        .onDisappear { drag.drop(hud) }
        .help("Drag a post to choose the lowest or highest frequency drawn, between them to move both, and the line to choose the quietest level that shows")
    }

    /// What of the settings is on the chart.
    struct Marks: Equatable {
        var mode: WaveformMode
        /// Nil in Level, which hears everything.
        var range: (low: Double, high: Double)?
        /// Nil in Wave, which has none.
        var floor: Double?

        init(_ wave: Effect, at time: CMTime) {
            mode = wave.choice(.waveMode, as: WaveformMode.self) ?? .wave
            func values(_ kind: ControlKind) -> [Double] {
                guard let control = wave.control(kind), control.enabled else { return kind.defaultValues }
                return control.values(at: time)
            }
            if wave.waveformShows(.waveFrequencies) {
                let numbers = values(.waveFrequencies)
                if numbers.count == 2 { range = (min(numbers[0], numbers[1]), max(numbers[0], numbers[1])) }
            }
            if wave.waveformShows(.waveFloor) { floor = values(.waveFloor).first }
        }

        static func == (a: Marks, b: Marks) -> Bool {
            a.mode == b.mode && a.range?.low == b.range?.low && a.range?.high == b.range?.high && a.floor == b.floor
        }

        var grips: [Grip] { (range == nil ? [] : [.low, .high]) + (floor == nil ? [] : [.floor]) }
    }

    // MARK: Layout

    /// How far across the chart `hertz` is, by octave from 20 to 20,000.
    nonisolated static func across(_ hertz: Double) -> Double { (log2(max(hertz, 1) / 20) / log2(1000)).clamped(between: 0, and: 1) }

    /// How far up the chart `decibels` is.
    nonisolated static func up(_ decibels: Double) -> Double { (1 - decibels / bottom).clamped(between: 0, and: 1) }

    // MARK: Drawing

    private func draw(_ marks: Marks, in plot: CGRect, _ context: inout GraphicsContext) {
        let tint = Design.ToolTone.waveformDesigner.color
        func x(_ fraction: Double) -> CGFloat { plot.minX + plot.width * fraction }
        func y(_ decibels: Double) -> CGFloat { plot.maxY - plot.height * Self.up(decibels) }
        func label(_ text: String, at point: CGPoint, _ anchor: UnitPoint) {
            context.draw(Text(text).font(Design.Typeface.micro).foregroundStyle(Design.textTertiary), at: point, anchor: anchor)
        }
        func line(_ from: CGPoint, _ to: CGPoint, _ color: Color, _ width: CGFloat = 1) {
            context.stroke(Path { $0.move(to: from); $0.addLine(to: to) }, with: .color(color), lineWidth: width)
        }
        for level in stride(from: 0.0, through: Self.bottom, by: -20) {
            line(CGPoint(x: plot.minX, y: y(level)), CGPoint(x: plot.maxX, y: y(level)), .white.opacity(0.07))
            if Int(level) % 40 == 0 { label("\(Int(level))", at: CGPoint(x: plot.minX - 6, y: y(level)), .trailing) }
        }
        var points: [CGPoint] = []
        if marks.mode == .level {
            label("\(Int(Double(WaveformListening.levelCount) * WaveformListening.levelStep)) s ago", at: CGPoint(x: plot.minX, y: plot.maxY + 10), .leading)
            label("Now", at: CGPoint(x: plot.maxX, y: plot.maxY + 10), .trailing)
            let levels = heard?.levels ?? []
            points = levels.indices.map { CGPoint(x: x(Double($0) / Double(max(levels.count - 1, 1))), y: y(levels[$0])) }
        } else {
            for hertz in [50.0, 100, 200, 500, 1000, 2000, 5000, 10_000] {
                line(CGPoint(x: x(Self.across(hertz)), y: plot.minY), CGPoint(x: x(Self.across(hertz)), y: plot.maxY), .white.opacity(0.07))
                if [100.0, 1000, 10_000].contains(hertz) {
                    label(EqualizerGraphLayout.frequencyLabel(hertz), at: CGPoint(x: x(Self.across(hertz)), y: plot.maxY + 10), .center)
                }
            }
            let bands = heard?.bands ?? []
            points = bands.indices.map { CGPoint(x: x(Self.across(WaveformListening.frequencies[$0])), y: y(bands[$0])) }
        }
        let range = marks.range.map { CGRect(x: x(Self.across($0.low)), y: plot.minY, width: x(Self.across($0.high)) - x(Self.across($0.low)), height: plot.height) } ?? plot
        if let first = points.first, let last = points.last {
            var area = Path()
            area.move(to: CGPoint(x: first.x, y: plot.maxY))
            for point in points { area.addLine(to: point) }
            area.addLine(to: CGPoint(x: last.x, y: plot.maxY))
            area.closeSubpath()
            context.fill(area, with: .color(Design.textTertiary.opacity(0.22)))
            // What the Waveform draws: within the range and over the Floor.
            var drawn = range
            if let floor = marks.floor { drawn.size.height = max(y(floor) - plot.minY, 0) }
            context.drawLayer { layer in
                layer.clip(to: Path(drawn))
                layer.fill(area, with: .color(tint.opacity(0.75)))
            }
        } else {
            context.draw(
                Text("Reading the sound\u{2026}").font(Design.Typeface.label).foregroundStyle(Design.textTertiary), at: CGPoint(x: plot.midX, y: plot.midY)
            )
        }
        if let floor = marks.floor {
            let isPicked = isFocused && picked == .floor, color = isPicked ? Design.accent : Design.textPrimary
            line(CGPoint(x: plot.minX, y: y(floor)), CGPoint(x: plot.maxX, y: y(floor)), color, 1.5)
            context.fill(Path(roundedRect: CGRect(x: plot.maxX - 14, y: y(floor) - 4, width: 14, height: 8), cornerRadius: 2), with: .color(color))
            context.draw(
                Text("Floor \(NumericExpression.format(floor, maxFractionDigits: 1)) dB").font(Design.Typeface.micro).foregroundStyle(color),
                at: CGPoint(x: plot.maxX - 18, y: y(floor) - (Self.up(floor) > 0.9 ? -8 : 8)), anchor: .trailing
            )
        }
        if let numbers = marks.range {
            for (grip, hertz, place) in [(Grip.low, numbers.low, range.minX), (.high, numbers.high, range.maxX)] {
                let isPicked = isFocused && picked == grip, color = isPicked ? Design.accent : Design.textPrimary
                line(CGPoint(x: place, y: plot.minY - 6), CGPoint(x: place, y: plot.maxY), color, 1.5)
                context.fill(Path(roundedRect: CGRect(x: place - 4, y: plot.minY - 10, width: 8, height: 10), cornerRadius: 2), with: .color(color))
                context.draw(
                    Text(EqualizerGraphLayout.frequencyLabel(hertz) + " Hz").font(Design.Typeface.micro).foregroundStyle(color),
                    at: CGPoint(x: place + (grip == .low ? 7 : -7), y: plot.minY - 8), anchor: grip == .low ? .leading : .trailing
                )
            }
        }
    }

    // MARK: Dragging

    /// What a press at `point` takes: a post, the line, or between the
    /// posts both of them.
    nonisolated static func grip(at point: CGPoint, _ marks: Marks, _ plot: CGRect) -> Grip? {
        let reach: CGFloat = 8
        if let range = marks.range {
            let low = plot.minX + plot.width * across(range.low), high = plot.minX + plot.width * across(range.high)
            let toLow = abs(point.x - low), toHigh = abs(point.x - high)
            if min(toLow, toHigh) <= reach {
                // Together, the one that can go the way the press is off.
                if abs(low - high) < 1 { return point.x < low ? .low : .high }
                return toLow < toHigh ? .low : .high
            }
        }
        if let floor = marks.floor, abs(point.y - (plot.maxY - plot.height * up(floor))) <= reach { return .floor }
        if let range = marks.range, point.x > plot.minX + plot.width * across(range.low), point.x < plot.minX + plot.width * across(range.high) { return .range }
        return nil
    }

    private func dragging(_ marks: Marks, _ plot: CGRect, _ time: CMTime) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .local)
            .onChanged { value in
                if held == nil {
                    guard let grip = Self.grip(at: value.startLocation, marks, plot),
                          let wave = hud.project.clipAndLayer(key.clipID, in: key.timelineID)?.clip.effect(id: waveID)
                    else { return }
                    isFocused = true
                    if grip != .range { picked = grip }
                    guard !refuses(grip) else { return }
                    held = (grip, wave, time)
                }
                guard let held else { return }
                let across = Double(value.translation.width / plot.width), up = Double(-value.translation.height / plot.height)
                let start = Marks(held.wave, at: held.time)
                drag.step(hud, key, change(start.moved(held.grip, across: across, up: up), held.grip, at: held.time))
            }
            .onEnded { _ in
                held = nil
                drag.end(hud)
            }
    }

    /// Tells why when a Keyframing effect writes what `grip` sets.
    private func refuses(_ grip: Grip) -> Bool {
        guard hud.isDriven(grip == .floor ? .waveFloor : .waveFrequencies, of: waveID, key) else { return false }
        RefusalNotice.shared.tell(RefusalReason.drivenControl)
        return true
    }

    /// Writes what `marks` has of what `grip` sets.
    private func change(_ marks: Marks, _ grip: Grip, at time: CMTime) -> (inout EditingProject) -> Void {
        let key = key, waveID = waveID
        let kind: ControlKind = grip == .floor ? .waveFloor : .waveFrequencies
        let values = grip == .floor ? marks.floor.map { [$0] } : marks.range.map { [$0.low, $0.high] }
        return { project in
            guard let values else { return }
            project.setNumbers(values, of: kind, ofEffect: waveID, clip: key.clipID, in: key.timelineID, at: time)
        }
    }

    // MARK: Keys and VoiceOver

    /// Tab goes through the marks and then on. The arrows move the one
    /// picked: a post by a semitone, an octave with Shift; the Floor by a
    /// decibel, six with Shift.
    private func handle(_ press: KeyPress, _ time: CMTime) -> KeyPress.Result {
        guard let wave = hud.project.clipAndLayer(key.clipID, in: key.timelineID)?.clip.effect(id: waveID) else { return .ignored }
        let grips = Marks(wave, at: time).grips
        guard let first = grips.first else { return .ignored }
        let now = picked.flatMap { grips.contains($0) ? $0 : nil } ?? first
        let far = press.modifiers.contains(.shift)
        if [.tab, .backTab].contains(press.key) {
            let current = picked.flatMap { grips.firstIndex(of: $0) }
            guard let next = TabStep.next(after: current, of: grips.count, back: far) else { return .ignored }
            picked = grips[next]
            return .handled
        }
        let isUp = press.key == .rightArrow || press.key == .upArrow
        // Up and Down are the line's, Left and Right the posts'.
        guard (now == .floor) == [.upArrow, .downArrow].contains(press.key) else { return .ignored }
        picked = now
        nudge(now, by: (isUp ? 1 : -1) * (now == .floor ? (far ? 6 : 1) : (far ? 12 : 1)), time)
        return .handled
    }

    /// `steps` semitones, or decibels of the Floor.
    private func nudge(_ grip: Grip, by steps: Double, _ time: CMTime) {
        guard let wave = hud.project.clipAndLayer(key.clipID, in: key.timelineID)?.clip.effect(id: waveID), !refuses(grip) else { return }
        let marks = Marks(wave, at: time)
        let moved = grip == .floor
            ? marks.moved(grip, across: 0, up: steps / -Self.bottom)
            : marks.moved(grip, across: steps / 12 / log2(1000), up: 0)
        hud.onEdit(change(moved, grip, at: time))
    }

    @ViewBuilder private func elements(_ marks: Marks, _ plot: CGRect, _ time: CMTime) -> some View {
        if let range = marks.range {
            post("Lowest Frequency", range.low, plot) { nudge(.low, by: $0, time) }
            post("Highest Frequency", range.high, plot) { nudge(.high, by: $0, time) }
        }
        if let floor = marks.floor {
            Color.clear
                .frame(width: plot.width, height: 16)
                .allowsHitTesting(false)
                .accessibilityElement()
                .accessibilityLabel("Floor")
                .accessibilityValue("\(NumericExpression.format(floor, maxFractionDigits: 1)) decibels")
                .accessibilityAdjustableAction { nudge(.floor, by: $0 == .increment ? 1 : -1, time) }
                .offset(x: plot.minX, y: plot.maxY - plot.height * Self.up(floor) - 8)
        }
    }

    private func post(_ name: String, _ hertz: Double, _ plot: CGRect, _ adjust: @escaping (Double) -> Void) -> some View {
        Color.clear
            .frame(width: 16, height: plot.height)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel(name)
            .accessibilityValue("\(NumericExpression.format(hertz, maxFractionDigits: 0)) hertz")
            .accessibilityAdjustableAction { adjust($0 == .increment ? 1 : -1) }
            .offset(x: plot.minX + plot.width * Self.across(hertz) - 8, y: plot.minY)
    }
}

extension WaveformSoundChart.Marks {
    /// These with `grip` moved by fractions of the chart: whole hertz (tens
    /// of them over 1,000), half decibels, the posts at least a third of an
    /// octave apart, and both moved together only as far as either can go.
    func moved(_ grip: WaveformSoundChart.Grip, across: Double, up: Double) -> Self {
        typealias Chart = WaveformSoundChart
        var moved = self
        func whole(_ hertz: Double) -> Double { hertz >= 1000 ? (hertz / 10).rounded() * 10 : hertz.rounded() }
        func shifted(_ hertz: Double, by share: Double) -> Double { whole((hertz * pow(1000, share)).clamped(between: 20, and: 20_000)) }
        let third = pow(2, 1.0 / 3)
        switch grip {
        case .floor:
            guard let floor else { break }
            // From where it is drawn, for one below the chart.
            let from = max(floor, Chart.bottom)
            let kind = ControlKind.waveFloor
            moved.floor = up == 0 ? floor : kind.clamped(((from + up * -Chart.bottom).clamped(between: Chart.bottom, and: -12) * 2).rounded() / 2)
        case .low:
            guard let range else { break }
            moved.range = (min(shifted(range.low, by: across), whole(max(range.high / third, 20))), range.high)
        case .high:
            guard let range else { break }
            moved.range = (range.low, max(shifted(range.high, by: across), whole(min(range.low * third, 20_000))))
        case .range:
            guard let range else { break }
            let share = across.clamped(between: -Chart.across(range.low), and: 1 - Chart.across(range.high))
            moved.range = (shifted(range.low, by: share), shifted(range.high, by: share))
        }
        return moved
    }
}
