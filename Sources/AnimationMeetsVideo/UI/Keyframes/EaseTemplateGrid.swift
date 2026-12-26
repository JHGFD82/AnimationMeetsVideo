import AppKit
import QuartzCore
import SwiftUI

/// The ease templates as tiles that move (docs/ease-templates.md): the
/// usual curves across from gentle to steep and down by which end is slow,
/// and under them those with a name of their own. All of them play once,
/// together, as they appear, to be told apart by eye, and the one under
/// the pointer goes on playing. With Reduce Motion they are still, and
/// each tile's ticks say how it moves.
///
/// An AppKit view of Core Animation layers, since it is shown in a menu,
/// where SwiftUI's views aren't, and so that a frame of it is no work of
/// the app's.
final class EaseTemplateGrid: NSView {
    private enum Metrics {
        static let gap = Design.Space.tight
        static let labelWidth: CGFloat = 64
        static let headingHeight: CGFloat = 16
        static let footerHeight: CGFloat = 18
    }

    private let margin: CGFloat
    private(set) var tiles: [EaseTemplateTile] = []
    private let title = EaseTemplateGrid.label("", Design.textPrimary)
    private var size = CGSize.zero
    private let hint: String?

    /// - Parameters:
    ///   - hint: What to say at the foot while no tile is under the pointer.
    ///   - onPick: The template, and whether Option was held.
    init(templates: [EaseTemplate], hint: String? = nil, margin: CGFloat = 0, onPick: @escaping (EaseTemplate, Bool) -> Void) {
        self.hint = hint
        self.margin = margin
        super.init(frame: .zero)
        wantsLayer = true
        lay(templates, onPick: onPick)
        setAccessibilityElement(false)
        describe(nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { size }

    static func width(for templates: [EaseTemplate]) -> CGFloat {
        Metrics.labelWidth + CGFloat(columns(of: templates).count) * (EaseTemplateTile.size.width + Metrics.gap) - Metrics.gap
    }

    private static func columns(of templates: [EaseTemplate]) -> [EaseTemplate.Family] {
        EaseTemplate.Family.allCases.filter { family in family != .character && templates.contains { $0.family == family } }
    }

    // MARK: Laying out

    private func lay(_ templates: [EaseTemplate], onPick: @escaping (EaseTemplate, Bool) -> Void) {
        let families = Self.columns(of: templates)
        let step = CGSize(width: EaseTemplateTile.size.width + Metrics.gap, height: EaseTemplateTile.size.height + Metrics.gap)
        let left = margin + Metrics.labelWidth
        var y = margin

        func add(_ template: EaseTemplate, column: Int, row: Int) {
            let tile = EaseTemplateTile(template: template, column: column, row: row)
            tile.frame = CGRect(origin: CGPoint(x: left + CGFloat(column) * step.width, y: y), size: EaseTemplateTile.size)
            tile.onPick = { onPick(template, $0) }
            tile.onHover = { [weak self] in self?.describe($0 ? template : nil) }
            tile.onMove = { [weak self] in self?.focusTile(from: template, columns: $0, rows: $1) }
            tiles.append(tile)
            addSubview(tile)
        }
        func write(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat, centered: Bool) {
            let label = Self.label(text, Design.textSecondary)
            label.alignment = centered ? .center : .left
            label.frame = CGRect(x: x, y: y, width: width, height: 14)
            // Each tile's own name says it.
            label.setAccessibilityElement(false)
            addSubview(label)
        }

        for (column, family) in families.enumerated() {
            write(family.name, x: left + CGFloat(column) * step.width, y: y, width: EaseTemplateTile.size.width, centered: true)
        }
        y += Metrics.headingHeight
        var row = 0
        for shape in EaseTemplate.Shape.allCases where templates.contains(where: { $0.shape == shape }) {
            write(shape.rawValue, x: margin, y: y + (EaseTemplateTile.size.height - 14) / 2, width: Metrics.labelWidth, centered: false)
            for (column, family) in families.enumerated() {
                if let template = templates.first(where: { $0.family == family && $0.shape == shape }) { add(template, column: column, row: row) }
            }
            y += step.height
            row += 1
        }
        let characters = templates.filter { $0.family == .character }
        if !characters.isEmpty {
            y += Metrics.gap
            for (column, template) in characters.enumerated() {
                write(template.name, x: left + CGFloat(column) * step.width, y: y, width: EaseTemplateTile.size.width, centered: true)
            }
            y += Metrics.headingHeight
            write("Character", x: margin, y: y + (EaseTemplateTile.size.height - 14) / 2, width: Metrics.labelWidth, centered: false)
            for (column, template) in characters.enumerated() { add(template, column: column, row: row) }
            y += step.height
        }
        size = CGSize(width: Self.width(for: templates) + 2 * margin, height: y + Metrics.footerHeight + margin)
        title.frame = CGRect(x: margin, y: y + 2, width: size.width - 2 * margin, height: 14)
        title.lineBreakMode = .byTruncatingTail
        title.setAccessibilityElement(false)
        addSubview(title)
    }

    private static func label(_ text: String, _ color: Color) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 10)
        label.textColor = NSColor(color)
        return label
    }

    /// Names the template under the pointer at the foot.
    private func describe(_ template: EaseTemplate?) {
        title.stringValue = template.map { "\($0.name): \($0.detail)" } ?? hint ?? "Point at one to watch it"
        title.textColor = NSColor(template == nil ? Design.textTertiary : Design.textPrimary)
    }

    /// The arrow keys, from the tile with the keyboard to the one beside it.
    private func focusTile(from template: EaseTemplate, columns: Int, rows: Int) {
        guard let from = tiles.first(where: { $0.template == template }) else { return }
        let row = tiles.filter { $0.row == from.row + rows }
        let next = row.first { $0.column == from.column + columns } ?? (rows == 0 ? nil : row.last)
        if let next { window?.makeFirstResponder(next) }
    }

    // MARK: Playing

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        // A moment after the menu or popover is there to be looked at.
        for tile in tiles { tile.play(after: 0.2) }
    }
}

/// One template: its curve with a dot running along it, and under it a
/// mark that travels as a value on screen would, over ticks at even times,
/// close together where it is slow, as an animator's spacing chart has them.
final class EaseTemplateTile: NSView {
    static let size = CGSize(width: 58, height: 54)
    /// How long the move takes, and how long it rests before it plays again.
    static let duration = 1.1, rest = 0.5

    /// The curve's square, with room over and under it for one that goes
    /// past its ends, and the track's length, with room either side.
    private static let plot = CGRect(x: 11, y: 11, width: 36, height: 22)
    private static let track = (x: 14.0, y: 46.0, length: 30.0)

    let template: EaseTemplate
    let column: Int
    let row: Int
    var onPick: (Bool) -> Void = { _ in }
    var onHover: (Bool) -> Void = { _ in }
    var onMove: (Int, Int) -> Void = { _, _ in }

    private let curve = CAShapeLayer()
    private let ticks = CAShapeLayer()
    private let dot = CALayer()
    private let mark = CALayer()
    /// The pointer is over it, or it has the keyboard.
    private var isLit = false

    init(template: EaseTemplate, column: Int, row: Int) {
        self.template = template
        self.column = column
        self.row = row
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        wantsLayer = true
        layer?.cornerRadius = Design.Radius.control
        layer?.backgroundColor = NSColor(Design.Surface.well.color).cgColor
        draw()
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        focusRingType = .exterior
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(template.name)
        setAccessibilityHelp(template.detail)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    /// How far it has got at each of `count` even steps, from none to all.
    static func samples(of template: EaseTemplate, count: Int) -> [Double] {
        (0...count).map { template.progress(Double($0) / Double(count)) }
    }

    private static func point(time: Double, progress: Double) -> CGPoint {
        CGPoint(x: plot.minX + plot.width * time, y: plot.maxY - plot.height * progress)
    }

    private static func place(progress: Double) -> CGPoint {
        CGPoint(x: track.x + track.length * progress, y: track.y)
    }

    private func draw() {
        let samples = Self.samples(of: template, count: 40)
        let path = CGMutablePath()
        path.addLines(between: samples.enumerated().map { Self.point(time: Double($0.offset) / 40, progress: $0.element) })
        curve.path = path
        curve.fillColor = nil
        curve.strokeColor = NSColor(Design.textSecondary).cgColor
        curve.lineWidth = 1.5
        curve.lineCap = .round
        curve.lineJoin = .round

        let marks = CGMutablePath()
        for progress in Self.samples(of: template, count: 10) {
            let place = Self.place(progress: progress)
            marks.move(to: CGPoint(x: place.x, y: place.y - 3))
            marks.addLine(to: CGPoint(x: place.x, y: place.y + 3))
        }
        ticks.path = marks
        ticks.strokeColor = NSColor(Design.textTertiary).withAlphaComponent(0.6).cgColor
        ticks.lineWidth = 0.75

        for (layer, side) in [(dot, 5.0), (mark, 7.0)] {
            layer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            layer.cornerRadius = side / 2
            layer.backgroundColor = NSColor(Design.keyframe).cgColor
        }
        // Where they rest: arrived.
        dot.position = Self.point(time: 1, progress: 1)
        mark.position = Self.place(progress: 1)
        for part in [ticks, curve, dot, mark] { layer?.addSublayer(part) }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        for part in [curve, ticks] { part.contentsScale = scale }
    }

    // MARK: Playing

    /// Plays the move, once or over and over, from the same math a
    /// keyframe's value is worked out by.
    func play(after delay: Double = 0, loops: Bool = false) {
        guard !Design.Motion.isReduced, !isLit || loops else { return }
        let steps = 60
        let samples = Self.samples(of: template, count: steps)
        let total = Self.duration + Self.rest
        let times = (0...steps).map { NSNumber(value: Double($0) / Double(steps) * Self.duration / total) } + [1]
        for (part, places) in [
            (dot, samples.enumerated().map { Self.point(time: Double($0.offset) / Double(steps), progress: $0.element) }),
            (mark, samples.map(Self.place(progress:))),
        ] {
            let move = CAKeyframeAnimation(keyPath: "position")
            move.values = (places + [places[steps]]).map { NSValue(point: $0) }
            move.keyTimes = times
            move.duration = total
            move.repeatCount = loops ? .infinity : 1
            move.beginTime = part.convertTime(CACurrentMediaTime(), from: nil) + delay
            // Waits at the start.
            move.fillMode = .backwards
            part.add(move, forKey: Self.moveKey)
        }
    }

    static let moveKey = "move"

    /// The animation now on it, for tests.
    var move: CAKeyframeAnimation? { mark.animation(forKey: Self.moveKey) as? CAKeyframeAnimation }

    private func light(_ lit: Bool) {
        guard lit != isLit else { return }
        isLit = lit
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = NSColor(lit ? Design.accentMuted : Design.Surface.well.color).cgColor
        curve.strokeColor = NSColor(lit ? Design.textPrimary : Design.textSecondary).cgColor
        CATransaction.commit()
        for part in [dot, mark] { part.removeAnimation(forKey: Self.moveKey) }
        if lit { play(loops: true) }
        onHover(lit)
    }

    // MARK: Pointer and keys

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { light(true) }
    override func mouseExited(with event: NSEvent) { light(false) }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { release(event) }
    // A menu opened by holding the right button is picked from by letting go.
    override func rightMouseDown(with event: NSEvent) {}
    override func rightMouseUp(with event: NSEvent) { release(event) }

    private func release(_ event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onPick(event.modifierFlags.contains(.option))
    }

    override var acceptsFirstResponder: Bool { true }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: Design.Radius.control, yRadius: Design.Radius.control).fill()
    }

    override func becomeFirstResponder() -> Bool {
        light(true)
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        light(false)
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        switch event.specialKey {
        case .leftArrow: onMove(-1, 0)
        case .rightArrow: onMove(1, 0)
        case .upArrow: onMove(0, -1)
        case .downArrow: onMove(0, 1)
        case .carriageReturn, .enter: onPick(event.modifierFlags.contains(.option))
        default:
            if event.charactersIgnoringModifiers == " " {
                onPick(event.modifierFlags.contains(.option))
            } else {
                super.keyDown(with: event)
            }
        }
    }

    override func accessibilityPerformPress() -> Bool {
        onPick(false)
        return true
    }
}

/// The tiles in SwiftUI, for a popover.
struct EaseTemplateGridView: NSViewRepresentable {
    let templates: [EaseTemplate]
    /// The template, and whether Option was held.
    let onPick: (EaseTemplate, Bool) -> Void

    @MainActor
    final class Coordinator {
        var onPick: (EaseTemplate, Bool) -> Void = { _, _ in }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> EaseTemplateGrid {
        let coordinator = context.coordinator
        return EaseTemplateGrid(templates: templates) { coordinator.onPick($0, $1) }
    }

    func updateNSView(_ view: EaseTemplateGrid, context: Context) {
        context.coordinator.onPick = onPick
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: EaseTemplateGrid, context: Context) -> CGSize? {
        nsView.intrinsicContentSize
    }
}
