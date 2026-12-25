import SwiftUI

/// A strip of thumbs under a histogram or a bar from black to white, as
/// under Photoshop's Levels: each a triangle that points up at the tone it
/// stands for. A press on a thumb takes it, one elsewhere takes the
/// nearest there; a double-click on one takes it back to its default.
///
/// With the keyboard, Tab goes from thumb to thumb, the arrows move the one
/// picked by a hundredth (a tenth with Shift), and Delete takes it back.
/// VoiceOver reaches each as an element of its own.
struct LevelsSlider: View {
    struct Thumb: Identifiable, Equatable {
        var part: LevelsSetting.Part
        /// Where it is, black at 0 and white at 1.
        var place: Double
        /// What fills it, 0 for black: a gray says which it is.
        var gray: Double
        /// Its name and value, for VoiceOver.
        var name: String
        var value: String

        var id: LevelsSetting.Part { part }
    }

    /// From left to right, as Tab goes.
    let thumbs: [Thumb]
    /// A thumb's drag has taken it to a place.
    let onDrag: (LevelsSetting.Part, Double) -> Void
    /// The press is over, whether it dragged or not.
    let onDragEnded: () -> Void
    /// A thumb moved by a step, as one edit.
    let onNudge: (LevelsSetting.Part, Double) -> Void
    /// A thumb taken back to its default.
    let onReset: (LevelsSetting.Part) -> Void

    @State private var picked: LevelsSetting.Part?
    @State private var press: Press?
    /// Whether this press and the one before took a thumb elsewhere, whose
    /// second click isn't a double-click on the thumb.
    @State private var jumped = (this: false, before: false)
    @FocusState private var isFocused: Bool

    private struct Press {
        var part: LevelsSetting.Part
        /// The thumb's middle, from the pointer.
        var offset: CGFloat
        var moves: Bool
    }

    static let height: CGFloat = 14
    /// How far black and white are from the strip's ends, so that a thumb
    /// at either is drawn whole; what is above lines up with it.
    static let inset: CGFloat = 7

    private static let nudge = 0.01
    private static let keys: Set<KeyEquivalent> = [.leftArrow, .rightArrow, .tab, .backTab, .delete, .deleteForward]

    var body: some View {
        GeometryReader { geometry in
            let span = max(geometry.size.width - 2 * Self.inset, 1)
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in draw(in: &context, span: span) }
                    .contentShape(Rectangle())
                    .gesture(dragging(span))
                    .simultaneousGesture(TapGesture(count: 2).onEnded {
                        if let picked, !jumped.this, !jumped.before { onReset(picked) }
                    })
                    .accessibilityHidden(true)
                ForEach(thumbs) { thumb in
                    Color.clear
                        .frame(width: 12, height: Self.height)
                        .position(x: Self.inset + CGFloat(thumb.place) * span, y: Self.height / 2)
                        .allowsHitTesting(false)
                        .accessibilityElement()
                        .accessibilityLabel(thumb.name)
                        .accessibilityValue(thumb.value)
                        .accessibilityAdjustableAction { direction in
                            onNudge(thumb.part, direction == .increment ? Self.nudge : -Self.nudge)
                        }
                        .accessibilityAction(named: "Reset") { onReset(thumb.part) }
                }
            }
        }
        .frame(height: Self.height)
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .claimsKeys(Self.keys, while: $isFocused)
        .onKeyPress(keys: [.leftArrow, .rightArrow, .tab, .backTab]) { handle($0) }
        .onDeleteKey(while: isFocused) {
            guard let picked else { return false }
            onReset(picked)
            return true
        }
        .onChange(of: isFocused) { _, focused in
            // Reached by the keyboard: the first, until Tab goes on.
            if focused, picked == nil { picked = thumbs.first?.part }
        }
        .help("Drag a slider; double-click it to reset it")
    }

    // MARK: Moving

    private func dragging(_ span: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                if press == nil {
                    guard let thumb = nearest(to: value.startLocation.x, span) else { return }
                    let offset = Self.inset + CGFloat(thumb.place) * span - value.startLocation.x, jumps = abs(offset) > 9
                    press = Press(part: thumb.part, offset: jumps ? 0 : offset, moves: jumps)
                    jumped = (jumps, jumped.this)
                    picked = thumb.part
                    isFocused = true
                }
                guard var held = press else { return }
                // A click on a thumb only picks it.
                if !held.moves, abs(value.translation.width) < 1 { return }
                held.moves = true
                press = held
                onDrag(held.part, Double((value.location.x + held.offset - Self.inset) / span))
            }
            .onEnded { _ in
                press = nil
                onDragEnded()
            }
    }

    /// The thumb a press at `x` takes: the nearest, and of several at one
    /// place, the one that can go that way.
    private func nearest(to x: CGFloat, _ span: CGFloat) -> Thumb? {
        let place = Double((x - Self.inset) / span)
        guard let near = thumbs.map({ abs($0.place - place) }).min() else { return nil }
        let there = thumbs.filter { abs($0.place - place) <= near + 0.001 }
        guard there.count > 1, let first = there.first, let last = there.last else { return there.first }
        // Together at white, only the lower can move, and at black the higher.
        if first.place >= 0.999 { return first }
        if last.place <= 0.001 { return last }
        return place < first.place ? first : last
    }

    private func handle(_ key: KeyPress) -> KeyPress.Result {
        let at = thumbs.firstIndex { $0.part == picked }
        if [.tab, .backTab].contains(key.key) {
            let back = key.key == .backTab || key.modifiers.contains(.shift)
            guard let next = TabStep.next(after: at, of: thumbs.count, back: back) else {
                picked = nil
                return .ignored
            }
            picked = thumbs[next].part
            return .handled
        }
        guard let picked else { return .ignored }
        let step = Self.nudge * (key.modifiers.contains(.shift) ? 10 : 1)
        onNudge(picked, key.key == .leftArrow ? -step : step)
        return .handled
    }

    // MARK: Drawing

    private func draw(in context: inout GraphicsContext, span: CGFloat) {
        for thumb in thumbs {
            let x = Self.inset + CGFloat(thumb.place) * span, isPicked = thumb.part == picked && (isFocused || press != nil)
            let triangle = Path { path in
                path.move(to: CGPoint(x: x, y: 1))
                path.addLine(to: CGPoint(x: x + 5.5, y: Self.height - 2))
                path.addLine(to: CGPoint(x: x - 5.5, y: Self.height - 2))
                path.closeSubpath()
            }
            context.fill(triangle, with: .color(Color(white: thumb.gray)))
            context.stroke(triangle, with: .color(isPicked ? Design.accent : Design.textSecondary), style: StrokeStyle(lineWidth: isPicked ? 2 : 1, lineJoin: .round))
        }
    }
}
