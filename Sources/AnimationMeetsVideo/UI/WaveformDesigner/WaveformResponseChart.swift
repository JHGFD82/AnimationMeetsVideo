import CoreMedia
import SwiftUI

/// How a Spectrum's or Level's points follow the sound, as a curve: a
/// burst of sound, faint, and what the Waveform makes of it with its
/// Attack, Release and Peak Hold (`WaveformDrawing.envelope`), each
/// dragged by its handle on the curve.
struct WaveformResponseChart: View {
    let hud: KeyframeGraphHUDs
    let key: KeyframeDesignerKey
    let waveID: UUID

    enum Grip: String, CaseIterable {
        case attack = "Attack", release = "Release", hold = "Peak Hold"

        var kind: ControlKind {
            switch self {
            case .attack: .waveAttack
            case .release: .waveRelease
            case .hold: .wavePeakHold
            }
        }
    }

    @State private var drag = DesignerDrag()
    /// The chart as the drag found it, whose time across it keeps.
    @State private var held: (grip: Grip, response: WaveformResponse, time: CMTime)?
    @State private var picked = Grip.attack
    @FocusState private var isFocused: Bool

    private static let keys: Set<KeyEquivalent> = [.leftArrow, .rightArrow, .tab, .backTab]
    private static let inset = EdgeInsets(top: 16, leading: 34, bottom: 18, trailing: 12)

    var body: some View {
        let time = hud.sourceTime(of: key, followingPlay: false)
        GeometryReader { geometry in
            if let response = response(in: drag.project ?? hud.project, at: time) {
                let plot = CGRect(
                    x: Self.inset.leading, y: Self.inset.top, width: max(geometry.size.width - Self.inset.leading - Self.inset.trailing, 10),
                    height: max(geometry.size.height - Self.inset.top - Self.inset.bottom, 10)
                )
                ZStack(alignment: .topLeading) {
                    Canvas { context, _ in draw(response, in: plot, &context) }
                        .accessibilityHidden(true)
                    ForEach(Grip.allCases, id: \.self) { grip in element(grip, response, plot, time) }
                }
                .contentShape(Rectangle())
                .gesture(dragging(response, plot, time))
            }
        }
        .sunken(.sunken)
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .claimsKeys(Self.keys, while: $isFocused)
        .onKeyPress(keys: Self.keys) { press in handle(press, time) }
        .onDisappear { drag.drop(hud) }
        .help("How the waveform follows a burst of sound. Drag the handles right for a slower rise, a slower fall and a longer held peak.")
    }

    private func response(in project: EditingProject, at time: CMTime) -> WaveformResponse? {
        guard let wave = project.clipAndLayer(key.clipID, in: key.timelineID)?.clip.effect(id: waveID) else { return nil }
        func seconds(_ kind: ControlKind) -> Double {
            guard let control = wave.control(kind), control.enabled else { return (kind.defaultValues.first ?? 0) / 1000 }
            return max(control.values(at: time).first ?? 0, 0) / 1000
        }
        return WaveformResponse(attack: seconds(.waveAttack), release: seconds(.waveRelease), hold: seconds(.wavePeakHold), length: held?.response.length)
    }

    // MARK: Drawing

    private func draw(_ response: WaveformResponse, in plot: CGRect, _ context: inout GraphicsContext) {
        let tint = Design.ToolTone.waveformDesigner.color
        func place(_ time: Double, _ level: Double) -> CGPoint { Self.place(time, level, response, plot) }
        for step in stride(from: 0.0, through: response.length, by: response.gridStep) {
            let x = place(step, 0).x
            context.stroke(Path { $0.move(to: CGPoint(x: x, y: plot.minY)); $0.addLine(to: CGPoint(x: x, y: plot.maxY)) }, with: .color(.white.opacity(0.07)), lineWidth: 1)
            context.draw(
                Text(step == 0 ? "0" : "\(NumericExpression.format(step, maxFractionDigits: 2)) s").font(Design.Typeface.micro).foregroundStyle(Design.textTertiary),
                at: CGPoint(x: x, y: plot.maxY + 10)
            )
        }
        let burst = CGRect(origin: place(0, 1), size: CGSize(width: place(response.burst, 0).x - place(0, 0).x, height: plot.height))
        context.fill(Path(burst), with: .color(Design.textTertiary.opacity(0.18)))
        context.draw(Text("Sound").font(Design.Typeface.micro).foregroundStyle(Design.textTertiary), at: CGPoint(x: burst.midX, y: burst.maxY - 8))
        let curve = response.curve
        if response.hold > 0 {
            var line = Path()
            line.addLines(curve.map { place($0.time, $0.peak) })
            context.stroke(line, with: .color(Design.textSecondary), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
        var line = Path()
        line.addLines(curve.map { place($0.time, $0.value) })
        context.stroke(line, with: .color(tint), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        for grip in Grip.allCases {
            let at = place(response.time(of: grip), response.level(of: grip)), isPicked = isFocused && picked == grip
            let dot = CGRect(x: at.x - 4.5, y: at.y - 4.5, width: 9, height: 9)
            context.fill(Path(ellipseIn: dot), with: .color(isPicked ? Design.accent : Design.textPrimary))
            context.stroke(Path(ellipseIn: dot), with: .color(.black.opacity(0.5)), lineWidth: 1)
            // Each on its own side of the curve, so they don't meet with
            // all three at nothing.
            let label = Text(grip.rawValue).font(Design.Typeface.micro).foregroundStyle(isPicked ? Design.accent : Design.textSecondary)
            context.draw(label, at: CGPoint(x: at.x + 8, y: at.y), anchor: .leading)
        }
    }

    private static func place(_ time: Double, _ level: Double, _ response: WaveformResponse, _ plot: CGRect) -> CGPoint {
        CGPoint(x: plot.minX + plot.width * time / response.length, y: plot.maxY - plot.height * level)
    }

    // MARK: Editing

    private func dragging(_ response: WaveformResponse, _ plot: CGRect, _ time: CMTime) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .local)
            .onChanged { value in
                if held == nil {
                    let near = Grip.allCases.map { grip -> (Grip, Double) in
                        let at = Self.place(response.time(of: grip), response.level(of: grip), response, plot)
                        return (grip, hypot(at.x - value.startLocation.x, at.y - value.startLocation.y))
                    }
                    guard let grip = near.min(by: { $0.1 < $1.1 }), grip.1 <= 14 else { return }
                    isFocused = true
                    picked = grip.0
                    guard !refuses(grip.0) else { return }
                    held = (grip.0, response, time)
                }
                guard let held else { return }
                let moved = Double(value.translation.width / plot.width) * held.response.length
                drag.step(hud, key, change(held.grip, to: held.response.seconds(of: held.grip) + moved, at: held.time))
            }
            .onEnded { _ in
                held = nil
                drag.end(hud)
            }
    }

    private func refuses(_ grip: Grip) -> Bool {
        guard hud.isDriven(grip.kind, of: waveID, key) else { return false }
        RefusalNotice.shared.tell(RefusalReason.drivenControl)
        return true
    }

    /// In whole hundredths of a second.
    private func change(_ grip: Grip, to seconds: Double, at time: CMTime) -> (inout EditingProject) -> Void {
        let key = key, waveID = waveID, milliseconds = grip.kind.clamped((max(seconds, 0) * 100).rounded() * 10)
        return { $0.setNumbers([milliseconds], of: grip.kind, ofEffect: waveID, clip: key.clipID, in: key.timelineID, at: time) }
    }

    /// Tab goes through the handles and then on; the arrows move the one
    /// picked by a hundredth of a second, a tenth with Shift.
    private func handle(_ press: KeyPress, _ time: CMTime) -> KeyPress.Result {
        let far = press.modifiers.contains(.shift), all = Grip.allCases
        if [.tab, .backTab].contains(press.key) {
            guard let next = TabStep.next(after: all.firstIndex(of: picked), of: all.count, back: far) else { return .ignored }
            picked = all[next]
            return .handled
        }
        nudge(picked, by: (press.key == .leftArrow ? -1 : 1) * (far ? 0.1 : 0.01), time)
        return .handled
    }

    private func nudge(_ grip: Grip, by seconds: Double, _ time: CMTime) {
        guard let response = response(in: hud.project, at: time), !refuses(grip) else { return }
        hud.onEdit(change(grip, to: response.seconds(of: grip) + seconds, at: time))
    }

    private func element(_ grip: Grip, _ response: WaveformResponse, _ plot: CGRect, _ time: CMTime) -> some View {
        let at = Self.place(response.time(of: grip), response.level(of: grip), response, plot)
        return Color.clear
            .frame(width: 18, height: 18)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel(grip.rawValue)
            .accessibilityValue("\(NumericExpression.format(response.seconds(of: grip) * 1000, maxFractionDigits: 0)) milliseconds")
            .accessibilityAdjustableAction { nudge(grip, by: $0 == .increment ? 0.05 : -0.05, time) }
            .offset(x: at.x - 9, y: at.y - 9)
    }
}

/// What a Waveform's Attack, Release and Peak Hold make of a burst of
/// sound, in seconds.
struct WaveformResponse: Equatable {
    struct Point: Equatable {
        var time: Double
        var value: Double
        var peak: Double
    }

    var attack: Double
    var release: Double
    var hold: Double
    /// How long the burst is: a slow attack has time to rise in it.
    var burst: Double
    /// The time across the chart.
    var length: Double

    /// `length` keeps a drag's own, so the chart doesn't change scale under
    /// it.
    init(attack: Double, release: Double, hold: Double, length kept: Double? = nil) {
        self.attack = attack
        self.release = release
        self.hold = hold
        let burst = 0.4
        self.burst = burst
        let needed = max(attack * 1.3, burst + max(release * 1.8, hold * 1.2), 1)
        length = kept ?? ([1.5, 3, 6, 12].first { $0 >= needed } ?? 15)
    }

    var gridStep: Double { length / (length == 1.5 ? 3 : 6) }

    /// The curve as the Waveform's own envelope has it, a point a frame of
    /// its grid at least.
    var curve: [Point] {
        var setup = WaveformSetup.plain
        setup.attack = attack
        setup.release = release
        setup.peakHold = hold
        func sound(_ time: Double) -> [Double] { [time >= 0 && time < burst ? 1 : 0] }
        return (0...150).map { step in
            let time = Double(step) / 150 * length
            let made = WaveformDrawing.envelope(setup, now: sound(time), at: time) { sound(Double($0) * WaveformAudio.gridStep) }
            let value = made.values.first ?? 0
            return Point(time: time, value: value, peak: made.peaks?.first ?? value)
        }
    }

    func seconds(of grip: WaveformResponseChart.Grip) -> Double {
        switch grip {
        case .attack: attack
        case .release: release
        case .hold: hold
        }
    }

    /// Where its handle is: the attack's and the release's when they are
    /// most of the way there (one time constant), the hold's at its end.
    func time(of grip: WaveformResponseChart.Grip) -> Double {
        min(grip == .attack ? attack : burst + seconds(of: grip), length)
    }

    func level(of grip: WaveformResponseChart.Grip) -> Double {
        let share = 1 - exp(-1.0)
        // As high as the burst lets it rise.
        let top = attack > 0 ? 1 - exp(-burst / attack) : 1
        switch grip {
        case .attack: return share
        case .release: return top * (1 - share)
        case .hold: return top
        }
    }
}
