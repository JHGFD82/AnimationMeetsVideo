import AppKit
import SwiftUI

extension NumericExpression {
    /// A number as it is written back into a field: no grouping, "." for
    /// the decimal point (what `evaluate` reads), and no trailing zeros. A
    /// value just under zero that rounds to it is "0", never "-0".
    static func format(_ value: Double, maxFractionDigits: Int = 3) -> String {
        let text = value.formatted(
            .number
                .locale(Locale(identifier: "en_US_POSIX"))
                .grouping(.never)
                .precision(.fractionLength(0...maxFractionDigits))
        )
        return text == "-0" ? "0" : text
    }
}

/// How a `NumericField`'s value is written and read when it isn't a plain
/// number.
struct NumericFieldNotation {
    let text: (Double) -> String
    let value: (String) -> Double?
    /// The field's help while it can be clicked.
    let help: String
    /// What was typed isn't, finishing "“abc” isn't …".
    let expected: String

    /// A number of frames as a timecode (`FrameTimecode`).
    static func timecode(frameRate: Double) -> NumericFieldNotation {
        NumericFieldNotation(
            text: { FrameTimecode.text(Int($0), frameRate: frameRate) },
            value: { FrameTimecode.frames($0, frameRate: frameRate).map(Double.init) },
            help: "Click to type a timecode, such as 1:12, or a number of frames.",
            expected: "a timecode or a number of frames"
        )
    }
}

/// The width of the number as it is shown, for `NumericField` to keep the
/// widest.
private struct NumberWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// A number shown as text that turns into a field when clicked, After
/// Effects-style. Return or clicking away enters what was typed, which may
/// be arithmetic ("100+25") and may end in the unit; Escape cancels. Text that isn't a number beeps
/// and leaves the value alone.
///
/// With a `dragStep` the number can also be dragged: press on it and drag
/// left or right to lower or raise it by that much per point (ten times
/// with Shift, a tenth with Option). `onCommit` then gets every value along
/// the way, held to one side of the project (`ProjectState.hold`) so the
/// viewer follows the drag without the rest of the editor redrawing, and
/// once more with the last value when the drag ends, which is one undo
/// step. Escape puts the value back.
struct NumericField: View {
    let value: Double
    var unit = ""
    var fractionDigits = 1
    var typeface = Design.Typeface.numericSmall
    /// How the value is written, shown and typed alike, when it isn't as a
    /// number and unit.
    var notation: NumericFieldNotation?
    /// How the value reads while not being edited, in place of the number
    /// and unit.
    var label: ((Double) -> String)?
    /// One point of drag moves the value this far; nil for a field that
    /// can't be dragged.
    var dragStep: Double?
    /// What dragging keeps the value within.
    var dragRange: ClosedRange<Double>?
    /// What the value is, for VoiceOver: "Position X", "Volume". Without
    /// one, VoiceOver reads only the value.
    var accessibilityName: String?
    /// Set to open the field for typing, as a key elsewhere does; it is
    /// set back once the field opens.
    var editRequest: Binding<Bool>?
    let onCommit: (Double) -> Void

    @Environment(\.projectHistory) private var history
    @Environment(ProjectState.self) private var projectState: ProjectState?
    @State private var isEditing = false
    @State private var draft = ""
    @State private var drag: ValueDragSession?
    @State private var dragStart = 0.0
    /// The value a drag has reached, shown in place of `value`, which
    /// stays as it was while the drag is held.
    @State private var dragged: Double?
    /// Whether Escape cancelled this press's drag (see `ValueDragPress`).
    @State private var press = ValueDragPress()
    /// Set from a drag's start until just after its button is released, so
    /// the click that ends a drag (the cursor is back where it started)
    /// doesn't also open the field for typing.
    @State private var endsDrag = false
    /// The widest the number has been shown, which it keeps being given:
    /// a drag adding a decimal point to a whole number would otherwise
    /// resize the row around it, and again taking it away.
    @State private var widest: CGFloat = 0
    @FocusState private var isFocused: Bool
    @Environment(\.numericFieldTabOrder) private var tabOrder
    @Environment(\.isEnabled) private var isEnabled
    /// This field's place in `tabOrder`.
    @State private var tabID = UUID()

    var body: some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                if isEnabled { tabOrder?.place(tabID, at: frame) } else { tabOrder?.remove(tabID) }
            }
            .onChange(of: isEnabled) { _, enabled in
                if !enabled { tabOrder?.remove(tabID) }
            }
            .onDisappear { tabOrder?.remove(tabID) }
            .onChange(of: tabOrder?.opening == tabID) { _, asked in
                guard asked else { return }
                tabOrder?.opening = nil
                beginEditing()
            }
    }

    @ViewBuilder private var content: some View {
        if isEditing {
            TextField("", text: $draft)
                .textFieldStyle(.plain)
                .font(typeface)
                .padding(.horizontal, 2)
                .background(Design.Surface.well.color, in: RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous)
                        .strokeBorder(Design.accent, lineWidth: 1)
                }
                .frame(minWidth: 44, maxWidth: 70)
                .focused($isFocused)
                .accessibilityLabel(accessibilityName ?? "Value")
                .background { OpenedFieldFocus(text: draft) }
                .onAppear { isFocused = true }
                .onSubmit { commit() }
                .onExitCommand { isEditing = false }
                // Another value opened, or a press elsewhere, while this
                // one had no focus to lose (see `OpenValueField`).
                .onChange(of: OpenValueField.shared.id == tabID) { _, isOpen in
                    if !isOpen { commit() }
                }
                // Tab, or Shift-Tab (which may come as a back tab), goes on
                // to the next value rather than the next control.
                .onKeyPress(keys: [.tab, KeyEquivalent("\u{19}")]) { press in
                    let backward = press.key != .tab || press.modifiers.contains(.shift)
                    guard let tabOrder, tabOrder.move(from: tabID, backward: backward) else { return .ignored }
                    commit()
                    return .handled
                }
                .onChange(of: isFocused) { _, focused in
                    if !focused { commit() }
                }
        } else {
            let value = dragged ?? value
            let shown = label?(value) ?? notation?.text(value) ?? NumericExpression.format(value, maxFractionDigits: fractionDigits) + unit
            Text(shown)
                .font(typeface)
                .foregroundStyle(Design.accent)
                .lineLimit(1)
                .fixedSize()
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: NumberWidthKey.self, value: proxy.size.width)
                })
                .onPreferenceChange(NumberWidthKey.self) { width in
                    if width > widest { widest = width }
                }
                .frame(minWidth: widest, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(perform: beginEditing)
                .simultaneousGesture(dragStep.map { step in
                    DragGesture(minimumDistance: 3, coordinateSpace: .global)
                        .onChanged { _ in
                            if press.mayBegin { beginDrag(step: step) }
                        }
                        .onEnded { _ in
                            press.release()
                            drag?.finish(cancelled: false)
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(250))
                                endsDrag = false
                            }
                        }
                })
                .help(notation?.help ?? (dragStep == nil
                    ? "Click to type a value. Arithmetic such as 100+25 works."
                    : "Click to type a value (arithmetic such as 100+25 works), or drag to change it. Shift for ten times as fast, Option for a tenth."))
                // A tap gesture alone isn't something VoiceOver can press.
                .accessibilityLabel(accessibilityName ?? shown)
                .accessibilityValue(accessibilityName == nil ? "" : shown)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Type a value")
                .accessibilityAction { beginEditing() }
                // Deleted or undone mid-drag, by a key with the button
                // still down: the drag ends here, as the release would
                // have ended it (see `ValueDragSession`).
                .onDisappear { drag?.finish(cancelled: false) }
                .onChange(of: editRequest?.wrappedValue ?? false, initial: true) { _, requested in
                    guard requested else { return }
                    editRequest?.wrappedValue = false
                    beginEditing()
                }
        }
    }

    private func beginEditing() {
        guard !endsDrag else { return }
        draft = notation?.text(value) ?? NumericExpression.format(value, maxFractionDigits: 3)
        OpenValueField.shared.id = tabID
        isEditing = true
    }

    private func beginDrag(step: Double) {
        guard drag == nil else { return }
        endsDrag = true
        let start = value
        dragStart = start
        history?.beginGesture()
        projectState?.beginHold()
        var track = ValueDragTrack(start: start)
        drag = ValueDragSession(
            onMove: { distance, flags in
                let moved = track.value(at: distance, step: step, flags: flags, range: dragRange)
                dragged = moved
                if let projectState {
                    projectState.hold { onCommit(moved) }
                } else {
                    onCommit(moved)
                }
            },
            onFinish: { cancelled in
                let last = dragged
                projectState?.endHold()
                dragged = nil
                // A drag let go (see `ProjectState.letGo`) has written to
                // the project already, so a cancelled one is put back.
                if cancelled {
                    press.cancel()
                    onCommit(start)
                } else if let last {
                    onCommit(last)
                }
                drag = nil
                // After the last edit has reached the project.
                Task { @MainActor in history?.endGesture() }
            }
        )
    }

    private func commit() {
        guard isEditing else { return }
        isEditing = false
        // The unit may be typed after the number, as it is shown.
        var typed = draft.trimmingCharacters(in: .whitespaces)
        if !unit.isEmpty, typed.hasSuffix(unit) { typed.removeLast(unit.count) }
        let read = notation?.value ?? { NumericExpression.evaluate($0) }
        guard let result = read(typed) else {
            if !typed.isEmpty {
                let expected = notation?.expected ?? "a number or a sum the field can work out"
                RefusalNotice.shared.tell("\u{201C}\(typed)\u{201D} isn't \(expected), so the value stays as it was.")
            }
            return
        }
        onCommit(result)
    }
}

/// Lets a text field that holds a number take arithmetic: on Return or when
/// focus leaves, "100+25" is replaced by "125". Text that isn't arithmetic
/// is left as typed, for the form's own validation to flag.
private struct ArithmeticFieldModifier: ViewModifier {
    @Binding var text: String
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .focused($isFocused)
            .onSubmit(evaluate)
            .onChange(of: isFocused) { _, focused in
                if !focused { evaluate() }
            }
    }

    private func evaluate() {
        if let value = NumericExpression.evaluate(text) {
            text = NumericExpression.format(value)
        }
    }
}

extension View {
    /// See `ArithmeticFieldModifier`. Read the value with
    /// `NumericExpression.evaluate` too, so a field that still holds
    /// unevaluated text (the form was submitted without leaving it) counts.
    func evaluatesArithmetic(_ text: Binding<String>) -> some View {
        modifier(ArithmeticFieldModifier(text: text))
    }
}
