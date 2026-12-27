import SwiftUI

/// The lip along the top of the clip bin's drawer: its title, how many
/// clips are in it, and the grip that drags it taller or shorter, which
/// sizes its thumbnails (↑ and ↓ too, with the grip focused, and
/// VoiceOver's adjust).
struct ClipBinGrip: View {
    let count: Int
    @Binding var height: CGFloat
    /// The tallest the window leaves room for now.
    let maxHeight: CGFloat

    /// The height the drag began at.
    @State private var dragStart: CGFloat?
    /// True while the drag lasts, however it ends (see
    /// `TimelineResizeHandle`).
    @GestureState private var isDragging = false
    @State private var isHovering = false
    @FocusState private var isFocused: Bool

    private static let step: CGFloat = 20

    var body: some View {
        HStack(spacing: Design.Space.step) {
            Text("Clip Bin")
                .font(Design.Typeface.groupTitle)
                .foregroundStyle(Design.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            grip
            Text(count == 1 ? "1 clip" : "\(count) clips")
                .font(Design.Typeface.micro)
                .foregroundStyle(Design.textTertiary)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, Design.Space.rail)
        .frame(height: ClipBinMetrics.lipHeight)
        .background(Design.Surface.raised.color)
        .overlay(alignment: .top) { Design.bevelLight.frame(height: 1) }
        .overlay(alignment: .bottom) { Design.hairline.frame(height: 1) }
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .pointerStyle(.rowResize)
        .gesture(
            // In the window's coordinates: the lip moves with the drag.
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .updating($isDragging) { _, dragging, _ in dragging = true }
                .onChanged { value in
                    let start = dragStart ?? height
                    if dragStart == nil { dragStart = height }
                    resize(to: start - value.translation.height)
                }
                .onEnded { _ in dragStart = nil }
        )
        .onChange(of: isDragging) { _, dragging in
            if !dragging { dragStart = nil }
        }
        .help("Drag to resize the clip bin and its thumbnails")
    }

    private var grip: some View {
        Capsule()
            .fill(isHovering || isFocused || dragStart != nil ? Design.textSecondary : Design.textTertiary.opacity(0.55))
            .frame(width: 36, height: 3)
            .padding(.vertical, Design.Space.close)
            .padding(.horizontal, Design.Space.step)
            .contentShape(Rectangle())
            .focusable()
            .focused($isFocused)
            .onKeyPress(.upArrow) { step(1) }
            .onKeyPress(.downArrow) { step(-1) }
            .claimsKeys([.upArrow, .downArrow], while: $isFocused)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Clip bin height")
            .accessibilityValue("\(Int(height)) points")
            .accessibilityHint("Adjust to make the clip bin and its thumbnails larger or smaller")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: _ = step(1)
                case .decrement: _ = step(-1)
                @unknown default: break
                }
            }
    }

    private func resize(to tall: CGFloat) {
        height = tall.clamped(between: ClipBinMetrics.minHeight, and: maxHeight)
    }

    private func step(_ steps: CGFloat) -> KeyPress.Result {
        resize(to: height + steps * Self.step)
        return .handled
    }
}
