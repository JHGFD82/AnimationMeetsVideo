import CoreMedia
import SwiftUI

/// The letters of a text in a row with what a motion does to each over
/// them (docs/text-designer.md, "The chart"): for a Text Behavior how far
/// it is from First to Last, for a Text Animator how much of it the range
/// selects, with the pattern between them as a curve. Its two flags are
/// the range's ends, dragged from letter to letter (anywhere with Option);
/// dragged elsewhere, it slides the pattern along. It moves as the clip
/// plays.
struct TextMotionChart: View {
    let hud: KeyframeGraphHUDs
    let key: KeyframeDesignerKey
    let textID: UUID
    let motionID: UUID
    let playhead: PlayheadState

    private enum Grip: Hashable { case start, end, pattern }

    @State private var drag = DesignerDrag()
    /// What the drag has hold of, and the motion and time as it found them.
    @State private var held: (grip: Grip, motion: Effect, time: CMTime)?
    @State private var picked = Grip.start
    @FocusState private var isFocused: Bool

    private static let keys: Set<KeyEquivalent> = [.leftArrow, .rightArrow, .tab, .backTab]
    private static let inset = EdgeInsets(top: 22, leading: 44, bottom: 30, trailing: 18)

    var body: some View {
        let time = hud.sourceTime(of: key)
        GeometryReader { geometry in
            if let chart = TextMotionPlot(project: drag.project ?? hud.project, key: key, textID: textID, motionID: motionID, at: time) {
                let plot = CGRect(
                    x: Self.inset.leading, y: Self.inset.top, width: max(geometry.size.width - Self.inset.leading - Self.inset.trailing, 10),
                    height: max(geometry.size.height - Self.inset.top - Self.inset.bottom, 10)
                )
                ZStack(alignment: .topLeading) {
                    Canvas { context, _ in draw(chart, in: plot, &context) }
                        .accessibilityHidden(true)
                    elements(chart, plot, time)
                }
                .contentShape(Rectangle())
                .gesture(dragging(chart, plot, time))
            } else {
                Text("This text has no letters to move. Type some in the inspector.")
                    .font(Design.Typeface.label)
                    .foregroundStyle(Design.textTertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .sunken(.sunken)
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .claimsKeys(Self.keys, while: $isFocused)
        .onKeyPress(keys: Self.keys) { press in handle(press, time) }
        .onDisappear { drag.drop(hud) }
        .help("Drag a flag to change which letters move, or the pattern to slide it along. Option drags a flag partway across a letter.")
    }

    // MARK: Drawing

    private func draw(_ chart: TextMotionPlot, in plot: CGRect, _ context: inout GraphicsContext) {
        let tint = Design.ToolTone.textDesigner.color
        func x(_ fraction: Double) -> CGFloat { plot.minX + plot.width * fraction }
        func y(_ value: Double) -> CGFloat { plot.maxY - plot.height * value }
        let low = min(chart.start, chart.end), high = max(chart.start, chart.end)
        let range = CGRect(x: x(low), y: plot.minY, width: max(x(high) - x(low), 0), height: plot.height)
        context.fill(Path(range), with: .color(tint.opacity(0.14)))
        for value in [0.0, 0.5, 1] {
            var line = Path()
            line.move(to: CGPoint(x: plot.minX, y: y(value)))
            line.addLine(to: CGPoint(x: plot.maxX, y: y(value)))
            context.stroke(line, with: .color(Design.textTertiary.opacity(value == 0.5 ? 0.12 : 0.3)), lineWidth: 1)
        }
        for (value, name) in [(1.0, chart.top), (0.0, chart.bottom)] {
            context.draw(
                Text(name).font(Design.Typeface.micro).foregroundStyle(Design.textSecondary),
                at: CGPoint(x: plot.minX - 8, y: y(value)), anchor: .trailing
            )
        }
        // The pattern between the letters, broken where it starts over.
        for piece in chart.curve {
            var line = Path()
            line.addLines(piece.map { CGPoint(x: x($0.x), y: y($0.y)) })
            context.stroke(line, with: .color(tint.opacity(0.75)), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }
        let width = plot.width / CGFloat(max(chart.units.count, 1)), radius = min(max(width * 0.18, 1.5), 4)
        for (index, unit) in chart.units.enumerated() {
            let middle = plot.minX + width * (CGFloat(index) + 0.5)
            if unit.selected > 0 {
                var stem = Path()
                stem.move(to: CGPoint(x: middle, y: y(0)))
                stem.addLine(to: CGPoint(x: middle, y: y(unit.value)))
                context.stroke(stem, with: .color(tint.opacity(0.35 + 0.65 * unit.selected)), style: StrokeStyle(lineWidth: max(radius * 0.8, 1), lineCap: .round))
                let dot = CGRect(x: middle - radius, y: y(unit.value) - radius, width: radius * 2, height: radius * 2)
                context.fill(Path(ellipseIn: dot), with: .color(Design.textPrimary.opacity(0.4 + 0.6 * unit.selected)))
            }
        }
        // Every letter's name while there is room, else every few.
        let each = max(1, Int((chart.names.contains { $0.count > 1 } ? 34 : 9) / max(width, 0.5)))
        for index in stride(from: 0, to: chart.units.count, by: each) {
            let name = chart.names[index]
            context.draw(
                Text(name.count > 9 ? String(name.prefix(8)) + "\u{2026}" : name)
                    .font(Design.Typeface.label)
                    .foregroundStyle(chart.units[index].selected > 0 ? Design.textPrimary : Design.textTertiary),
                at: CGPoint(x: plot.minX + width * (CGFloat(index) + 0.5), y: plot.maxY + 13)
            )
        }
        flag(at: x(chart.start), plot, isEnd: false, isPicked: isFocused && picked == .start, tint, in: &context)
        flag(at: x(chart.end), plot, isEnd: true, isPicked: isFocused && picked == .end, tint, in: &context)
    }

    /// An end of the range: a line down the chart and a flag that flies
    /// into the range, so which end it is shows.
    private func flag(at x: CGFloat, _ plot: CGRect, isEnd: Bool, isPicked: Bool, _ tint: Color, in context: inout GraphicsContext) {
        var pole = Path()
        pole.move(to: CGPoint(x: x, y: plot.minY - 12))
        pole.addLine(to: CGPoint(x: x, y: plot.maxY))
        context.stroke(pole, with: .color(isPicked ? Design.accent : Design.textPrimary), lineWidth: 1.5)
        let into: CGFloat = isEnd ? -1 : 1
        var cloth = Path()
        cloth.addLines([
            CGPoint(x: x, y: plot.minY - 14), CGPoint(x: x + 10 * into, y: plot.minY - 9), CGPoint(x: x, y: plot.minY - 4),
        ])
        cloth.closeSubpath()
        context.fill(cloth, with: .color(isPicked ? Design.accent : Design.textPrimary))
    }

    // MARK: Dragging

    private func dragging(_ chart: TextMotionPlot, _ plot: CGRect, _ time: CMTime) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .local)
            .onChanged { value in
                if held == nil {
                    guard let motion = chart.motion(in: hud.project, key) else { return }
                    isFocused = true
                    let grip = grip(at: value.startLocation, chart, plot)
                    if grip != .pattern { picked = grip }
                    // Playing, the time goes on; the edit is where it began.
                    held = (grip, motion, time)
                }
                guard let held else { return }
                let key = key, motionID = motionID
                switch held.grip {
                case .pattern:
                    let reach = max(abs(chart.end - chart.start), 0.02), share = Double(value.translation.width / plot.width) / reach
                    drag.step(hud, key) { $0.slideTextMotion(motionID, by: share, from: held.motion, at: held.time, ofClip: key.clipID, in: key.timelineID) }
                case .start, .end:
                    let free = NSEvent.modifierFlags.contains(.option), count = Double(chart.units.count)
                    let fraction = (Double((value.location.x - plot.minX) / plot.width)).clamped(between: 0, and: 1)
                    let place = free ? fraction : (fraction * count).rounded() / max(count, 1)
                    setEnd(held.grip, to: place - chart.offset, at: held.time) { hud, edit in drag.step(hud, key, edit) }
                }
            }
            .onEnded { _ in
                held = nil
                drag.end(hud)
            }
    }

    /// What a press at `point` takes: the flag within reach, the one on
    /// the side pressed where the two are together.
    private func grip(at point: CGPoint, _ chart: TextMotionPlot, _ plot: CGRect) -> Grip {
        let start = abs(point.x - plot.minX - plot.width * chart.start), end = abs(point.x - plot.minX - plot.width * chart.end)
        guard min(start, end) <= 9 else { return .pattern }
        if abs(start - end) < 1 { return point.x < plot.minX + plot.width * chart.start ? .start : .end }
        return start < end ? .start : .end
    }

    /// Puts an end of the range at `fraction` of the letters, by `write`.
    private func setEnd(
        _ grip: Grip, to fraction: Double, at time: CMTime, write: (KeyframeGraphHUDs, @escaping (inout EditingProject) -> Void) -> Void
    ) {
        let kind: ControlKind = grip == .start ? .animatorStart : .animatorEnd
        let percent = kind.clamped((fraction * 100_000).rounded() / 1000)
        let key = key, motionID = motionID
        write(hud) { project in
            project.editEffect(motionID, ofClip: key.clipID, in: key.timelineID) { effect in
                if effect.control(kind) == nil { effect.addControl(kind) }
                effect.changeControl(kind) { control in
                    control.enabled = true
                    control.setComponent(0, to: percent, at: time)
                }
            }
        }
    }

    // MARK: Keys and VoiceOver

    /// Tab picks the other flag and then goes on; the arrows move the one
    /// picked by a letter, ten with Shift.
    private func handle(_ press: KeyPress, _ time: CMTime) -> KeyPress.Result {
        if [.tab, .backTab].contains(press.key) {
            let next: Grip = press.modifiers.contains(.shift) ? .start : .end
            guard picked != next else { return .ignored }
            picked = next
            return .handled
        }
        let steps = (press.modifiers.contains(.shift) ? 10.0 : 1) * (press.key == .leftArrow ? -1 : 1)
        return nudge(picked, by: steps, time) ? .handled : .ignored
    }

    @discardableResult
    private func nudge(_ grip: Grip, by steps: Double, _ time: CMTime) -> Bool {
        guard let chart = TextMotionPlot(project: hud.project, key: key, textID: textID, motionID: motionID, at: time),
              let motion = chart.motion(in: hud.project, key)
        else { return false }
        let count = max(chart.units.count, 1)
        if grip == .pattern {
            let key = key, motionID = motionID
            hud.onEdit { $0.slideTextMotion(motionID, by: steps / Double(count), from: motion, at: time, ofClip: key.clipID, in: key.timelineID) }
            return true
        }
        let now = (grip == .start ? chart.start : chart.end) - chart.offset
        let moved = TextRangeHandles.stepped(now * 100, by: steps, of: count, offset: chart.offset) / 100
        setEnd(grip, to: moved, at: time) { hud, edit in hud.onEdit(edit) }
        return true
    }

    /// The flags and the pattern as adjustable elements, and the chart in
    /// words.
    @ViewBuilder private func elements(_ chart: TextMotionPlot, _ plot: CGRect, _ time: CMTime) -> some View {
        element("Start", chart.describe(chart.start, isEnd: false), at: chart.start, plot) { nudge(.start, by: $0, time) }
        element("End", chart.describe(chart.end, isEnd: true), at: chart.end, plot) { nudge(.end, by: $0, time) }
        if chart.slides {
            element("Pattern", chart.summary, at: (chart.start + chart.end) / 2, plot) { nudge(.pattern, by: $0, time) }
        } else {
            Color.clear.frame(width: 1, height: 1).accessibilityElement().accessibilityLabel("Pattern").accessibilityValue(chart.summary)
        }
    }

    private func element(_ name: String, _ value: String, at fraction: Double, _ plot: CGRect, _ adjust: @escaping (Double) -> Void) -> some View {
        Color.clear
            .frame(width: 18, height: plot.height)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel(name)
            .accessibilityValue(value)
            .accessibilityAdjustableAction { direction in adjust(direction == .increment ? 1 : -1) }
            .offset(x: plot.minX + plot.width * fraction.clamped(between: 0, and: 1) - 9, y: plot.minY)
    }
}

/// What the chart draws of a motion at one moment.
struct TextMotionPlot: Equatable {
    struct Unit: Equatable {
        /// How much of it the range takes in, 0 to 1.
        var selected: Double
        /// How far up the chart it is.
        var value: Double
    }

    var units: [Unit]
    var names: [String]
    /// The range, in fractions of all the units, a Text Animator's Offset
    /// included.
    var start: Double
    var end: Double
    var offset: Double
    /// The pattern as points across (fractions of all the units) and up,
    /// in pieces; none for Random.
    var curve: [[CGPoint]]
    /// What the chart's top and bottom are.
    var top: String
    var bottom: String
    /// Whether there is a pattern to slide.
    var slides: Bool
    var pattern: String
    private var motionID: UUID

    /// Nil when the clip has no such motion, or its text no letters.
    init?(project: EditingProject, key: KeyframeDesignerKey, textID: UUID, motionID: UUID, at time: CMTime) {
        guard let clip = project.clipAndLayer(key.clipID, in: key.timelineID)?.clip,
              let text = clip.effects.first(id: textID), let motion = clip.effects.first(id: motionID),
              let setting = TextOutline.Setting(text, at: time)
        else { return nil }
        var shown = motion
        shown.enabled = true
        guard let animator = TextOutline.Animator(shown, at: time) else { return nil }
        let count = TextLayout.shared.laid(setting).count(of: animator.unit)
        guard count > 0 else { return nil }
        self.motionID = motionID
        names = TextUnits.names(of: setting.string, countedBy: animator.unit, count: count)
        start = animator.start
        end = animator.end
        let steps = max(count * 12, 240)
        if let behavior = animator.behavior {
            offset = 0
            top = "Last"
            bottom = "First"
            pattern = behavior.pattern.name
            slides = behavior.pattern != .random
            units = (0..<count).map { index in
                Unit(
                    selected: animator.shape.amount(unit: index, of: count, start: animator.start, end: animator.end),
                    value: behavior.mix(unit: index, of: count, start: animator.start, end: animator.end)
                )
            }
            // From the middle of the range's first unit to that of its last.
            let half = 0.5 / Double(count), low = min(start, end) + half, high = max(start, end) - half
            let points = behavior.pattern == .random || high <= low ? [] : (0...steps).map { step -> CGPoint in
                let along = Double(step) / Double(steps)
                return CGPoint(x: low + (high - low) * along, y: behavior.mix(along: along))
            }
            curve = Self.broken(points)
        } else {
            offset = motion.control(.animatorOffset).flatMap { $0.enabled ? $0.values(at: time).first : nil }.map { $0 / 100 } ?? 0
            top = "All"
            bottom = "None"
            pattern = animator.shape.name
            slides = true
            units = (0..<count).map { index in
                let amount = animator.shape.amount(unit: index, of: count, start: animator.start, end: animator.end)
                return Unit(selected: amount, value: amount)
            }
            curve = Self.broken((0..<steps).map { step in
                CGPoint(
                    x: (Double(step) + 0.5) / Double(steps),
                    y: animator.shape.amount(unit: step, of: steps, start: animator.start, end: animator.end)
                )
            })
        }
    }

    /// Points in pieces, cut where they jump: a Ramp starting over.
    private static func broken(_ points: [CGPoint]) -> [[CGPoint]] {
        var pieces: [[CGPoint]] = []
        for point in points {
            if let last = pieces.last?.last, abs(last.y - point.y) < 0.5 { pieces[pieces.count - 1].append(point) } else { pieces.append([point]) }
        }
        return pieces.filter { $0.count > 1 }
    }

    /// The motion as `project` has it.
    func motion(in project: EditingProject, _ key: KeyframeDesignerKey) -> Effect? {
        project.clipAndLayer(key.clipID, in: key.timelineID)?.clip.effects.first(id: motionID)
    }

    /// An end of the range in words: "before S, letter 1 of 7".
    func describe(_ fraction: Double, isEnd: Bool) -> String {
        let count = units.count, place = fraction.clamped(between: 0, and: 1) * Double(count)
        let index = (isEnd ? Int((place - 1e-6).rounded(.up)) - 1 : Int((place + 1e-6).rounded(.down))).clamped(between: 0, and: count - 1)
        return "\(isEnd ? "after" : "before") \(names[index]), \(index + 1) of \(count), \(HandleFormat.number(fraction * 100)) percent"
    }

    var summary: String {
        let moving = units.filter { $0.selected > 0 }.count
        return "\(pattern), \(moving) of \(units.count) selected"
    }
}
