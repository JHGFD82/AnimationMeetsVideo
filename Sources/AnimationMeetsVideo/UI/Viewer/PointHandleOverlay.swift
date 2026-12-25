import AppKit
import SwiftUI

/// The handle of a point a designer works on, over the viewer's picture
/// whatever the tool (`ViewerCanvasState.pointHandle`): the center a
/// transition opens or zooms from (docs/transition-designer.md, "The
/// center"). It is dragged where it should be, stopping at the middle of
/// the frame and at its lines through the middle unless ⌘ is held; with
/// the keyboard, the arrows move it, further with Shift.
struct PointHandleOverlay: View {
    let handle: ViewerCanvasState.PointHandle
    let mapping: ViewerMapping
    let playback: PlaybackModel
    let showsOtherPicture: Bool

    /// Where in the handle it was pressed, from its middle.
    @State private var grip: CGSize?
    @State private var isHovered = false
    /// Which of the middle's lines a drag is stopped at.
    @State private var stopped = (across: false, down: false)
    @FocusState private var isFocused: Bool

    private static let keys: Set<KeyEquivalent> = [.leftArrow, .rightArrow, .upArrow, .downArrow]
    /// How near a line through the middle stops a drag, in points.
    private static let reach: CGFloat = 7
    private static let size: CGFloat = 30

    private var isLive: Bool { !playback.isPlaying && playback.skimTime == nil && !playback.isTapeScrubbing && !showsOtherPicture }

    var body: some View {
        let spot = isLive ? handle.at() : nil
        ZStack(alignment: .topLeading) {
            if let spot {
                Canvas { context, _ in drawStops(in: &context) }
                    .decorative()
                target(at: spot)
            }
        }
        .frame(width: mapping.wellSize.width, height: mapping.wellSize.height, alignment: .topLeading)
    }

    private func target(at spot: CGPoint) -> some View {
        let at = view(spot)
        return Canvas { context, size in Self.draw(isLit: isHovered || grip != nil || isFocused, size, in: &context) }
            .frame(width: Self.size, height: Self.size)
            .contentShape(Circle())
            .onHover { isHovered = $0 }
            .focusable()
            .focusEffectDisabled()
            .focused($isFocused)
            .claimsKeys(Self.keys, while: $isFocused)
            .onKeyPress(keys: Self.keys) { key($0, from: spot) }
            .help("Drag the \(handle.name.lowercased()); it stops at the middle unless \u{2318} is held. The arrows move it, further with Shift.")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(handle.name)
            .accessibilityValue("\(Int((spot.x * 100).rounded()))% across, \(Int((spot.y * 100).rounded()))% down")
            .accessibilityActions {
                Button("Move left") { nudge(-0.05, 0, from: spot) }
                Button("Move right") { nudge(0.05, 0, from: spot) }
                Button("Move up") { nudge(0, -0.05, from: spot) }
                Button("Move down") { nudge(0, 0.05, from: spot) }
                Button("Center in the frame") { handle.set(CGPoint(x: 0.5, y: 0.5)) }
            }
            .position(at)
            // In the well, which doesn't move with the handle.
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
                    .onChanged { value in
                        if grip == nil {
                            grip = CGSize(width: value.startLocation.x - at.x, height: value.startLocation.y - at.y)
                            isFocused = true
                        }
                        guard let grip else { return }
                        handle.drag(place(CGPoint(x: value.location.x - grip.width, y: value.location.y - grip.height)))
                    }
                    .onEnded { _ in
                        grip = nil
                        stopped = (false, false)
                        handle.end()
                    }
            )
            .coordinateSpace(name: Self.space)
            .onDisappear {
                guard grip != nil else { return }
                grip = nil
                handle.end()
            }
    }

    private static let space = "pointHandle"

    private func view(_ spot: CGPoint) -> CGPoint {
        mapping.toView(CGPoint(x: spot.x * mapping.frameSize.width, y: spot.y * mapping.frameSize.height))
    }

    /// The spot in the frame under a point of the well, stopped at the
    /// middle's lines near them.
    private func place(_ point: CGPoint) -> CGPoint {
        let middle = view(CGPoint(x: 0.5, y: 0.5)), free = NSEvent.modifierFlags.contains(.command)
        let across = !free && abs(point.x - middle.x) < Self.reach, down = !free && abs(point.y - middle.y) < Self.reach
        if across != stopped.across || down != stopped.down { stopped = (across, down) }
        let at = mapping.toFrame(point)
        return CGPoint(
            x: across ? 0.5 : (at.x / max(mapping.frameSize.width, 1)).clamped(between: 0, and: 1),
            y: down ? 0.5 : (at.y / max(mapping.frameSize.height, 1)).clamped(between: 0, and: 1)
        )
    }

    private func key(_ press: KeyPress, from spot: CGPoint) -> KeyPress.Result {
        let step = press.modifiers.contains(.shift) ? 0.05 : 0.005
        switch press.key {
        case .leftArrow: nudge(-step, 0, from: spot)
        case .rightArrow: nudge(step, 0, from: spot)
        case .upArrow: nudge(0, -step, from: spot)
        case .downArrow: nudge(0, step, from: spot)
        default: return .ignored
        }
        return .handled
    }

    private func nudge(_ x: CGFloat, _ y: CGFloat, from spot: CGPoint) {
        handle.set(CGPoint(x: (spot.x + x).clamped(between: 0, and: 1), y: (spot.y + y).clamped(between: 0, and: 1)))
    }

    // MARK: Drawing

    /// The lines through the middle a drag is stopped at.
    private func drawStops(in context: inout GraphicsContext) {
        guard grip != nil, stopped.across || stopped.down else { return }
        let middle = view(CGPoint(x: 0.5, y: 0.5)), start = view(.zero), end = view(CGPoint(x: 1, y: 1))
        var lines = Path()
        if stopped.across {
            lines.move(to: CGPoint(x: middle.x, y: start.y))
            lines.addLine(to: CGPoint(x: middle.x, y: end.y))
        }
        if stopped.down {
            lines.move(to: CGPoint(x: start.x, y: middle.y))
            lines.addLine(to: CGPoint(x: end.x, y: middle.y))
        }
        context.stroke(lines, with: .color(Design.accent), lineWidth: 1)
    }

    /// A ring with a cross through it, dark under light, which shows over
    /// any picture.
    private static func draw(isLit: Bool, _ size: CGSize, in context: inout GraphicsContext) {
        let middle = CGPoint(x: size.width / 2, y: size.height / 2)
        var mark = Path(ellipseIn: CGRect(x: middle.x - 7, y: middle.y - 7, width: 14, height: 14))
        for (x, y) in [(1.0, 0.0), (-1.0, 0.0), (0.0, 1.0), (0.0, -1.0)] {
            mark.move(to: CGPoint(x: middle.x + x * 4, y: middle.y + y * 4))
            mark.addLine(to: CGPoint(x: middle.x + x * 12, y: middle.y + y * 12))
        }
        context.stroke(mark, with: .color(.black.opacity(0.7)), lineWidth: 4)
        context.stroke(mark, with: .color(isLit ? Design.accent : .white), lineWidth: 1.5)
    }
}
