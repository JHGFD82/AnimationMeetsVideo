import AppKit
import SwiftUI

/// The eyedropper over the viewer's picture, while a color is being picked
/// from it (`ViewerCanvasState.colorPick`; docs/color-designer.md,
/// "The eyedropper"): a click takes the spot under the pointer, with the
/// color there beside it. The arrows move the spot too, further with Shift,
/// Return takes it, and Escape gives up.
struct ColorPickOverlay: View {
    let state: ViewerCanvasState
    let pick: ViewerCanvasState.ColorPick
    let mapping: ViewerMapping
    let playback: PlaybackModel
    let showsOtherPicture: Bool

    /// The spot, in fractions of the frame.
    @State private var spot = CGPoint(x: 0.5, y: 0.5)
    /// Whether the pointer or a key has put it somewhere.
    @State private var isPlaced = false
    @FocusState private var isFocused: Bool

    private static let keys: Set<KeyEquivalent> = [.return, .escape, .leftArrow, .rightArrow, .upArrow, .downArrow]

    private var isLive: Bool { !playback.isPlaying && playback.skimTime == nil && !playback.isTapeScrubbing && !showsOtherPicture }

    var body: some View {
        let live = isLive
        ZStack(alignment: .topLeading) {
            if live {
                Canvas { context, _ in draw(in: &context) }.decorative()
                Text(pick.prompt)
                    .font(Design.Typeface.label)
                    .foregroundStyle(Design.textPrimary)
                    .padding(.horizontal, Design.Space.step)
                    .padding(.vertical, Design.Space.tight)
                    .beveledChip(fill: Design.Surface.overlay.color, radius: Design.Radius.control, strong: true)
                    .frame(maxWidth: .infinity)
                    .padding(.top, Design.Space.step)
                    .decorative()
            }
        }
        .frame(width: mapping.wellSize.width, height: mapping.wellSize.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .allowsHitTesting(live)
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { move(to: $0.location) }
                .onEnded { value in
                    move(to: value.location)
                    take()
                }
        )
        .onContinuousHover { phase in
            if case .active(let point) = phase {
                NSCursor.crosshair.set()
                move(to: point)
            } else {
                NSCursor.arrow.set()
            }
        }
        .focusable(live)
        .focusEffectDisabled()
        .focused($isFocused)
        .claimsKeys(Self.keys, while: $isFocused)
        .onKeyPress(keys: Self.keys) { key($0) }
        .onAppear { isFocused = true }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Eyedropper")
        .accessibilityValue("\(Int(spot.x * 100))% across, \(Int(spot.y * 100))% down")
        .accessibilityHint("\(pick.prompt). The arrows move it, Return takes the color.")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { take() }
        .accessibilityHidden(!live)
    }

    private func move(to point: CGPoint) {
        let at = mapping.toFrame(point)
        spot = CGPoint(x: at.x / max(mapping.frameSize.width, 1), y: at.y / max(mapping.frameSize.height, 1))
        isPlaced = true
    }

    private func take() {
        guard isLive, (0..<1).contains(spot.x), (0..<1).contains(spot.y) else {
            NSSound.beep()
            return
        }
        state.colorPick = nil
        NSCursor.arrow.set()
        pick.take(spot)
    }

    private func key(_ press: KeyPress) -> KeyPress.Result {
        let step = press.modifiers.contains(.shift) ? 0.05 : 0.005
        switch press.key {
        case .return: take()
        case .escape: state.colorPick = nil
        case .leftArrow: nudge(-step, 0)
        case .rightArrow: nudge(step, 0)
        case .upArrow: nudge(0, -step)
        case .downArrow: nudge(0, step)
        default: return .ignored
        }
        return .handled
    }

    private func nudge(_ x: CGFloat, _ y: CGFloat) {
        spot = CGPoint(x: (spot.x + x).clamped(between: 0, and: 0.999), y: (spot.y + y).clamped(between: 0, and: 0.999))
        isPlaced = true
    }

    /// A ring in the color under it, between dark and light lines that show
    /// over any picture, and a larger patch of it beside.
    private func draw(in context: inout GraphicsContext) {
        guard isPlaced, let buffer = playback.display.buffer, let color = ColorSample.color(at: spot, of: buffer) else { return }
        let at = mapping.toView(CGPoint(x: spot.x * mapping.frameSize.width, y: spot.y * mapping.frameSize.height))
        let shown = Color(.sRGB, red: Double(color.x), green: Double(color.y), blue: Double(color.z))
        let ring = Path(ellipseIn: CGRect(x: at.x - 8, y: at.y - 8, width: 16, height: 16))
        context.stroke(ring, with: .color(.black.opacity(0.7)), lineWidth: 4)
        context.stroke(ring, with: .color(.white), lineWidth: 1.5)
        // On the side with room for it.
        let right = at.x < mapping.wellSize.width - 60, below = at.y < mapping.wellSize.height - 60
        let patch = Path(roundedRect: CGRect(x: at.x + (right ? 16 : -48), y: at.y + (below ? 16 : -48), width: 32, height: 32), cornerRadius: Design.Radius.control)
        context.fill(patch, with: .color(shown))
        context.stroke(patch, with: .color(.black.opacity(0.7)), lineWidth: 3)
        context.stroke(patch, with: .color(.white), lineWidth: 1)
    }
}
