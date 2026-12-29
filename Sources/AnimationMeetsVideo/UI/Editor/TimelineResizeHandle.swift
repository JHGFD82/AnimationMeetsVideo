import SwiftUI

/// A draggable divider that lets the timeline's height be resized relative
/// to the viewer/inspector area above it — previously fixed, splitting the
/// window roughly in half regardless of how much space the timeline needed.
///
/// A click on it, a press that doesn't move, opens and closes the clip bin,
/// the drawer behind it (docs/clip-bin.md).
struct TimelineResizeHandle: View {
    @Binding var height: CGFloat
    let minHeight: CGFloat
    let maxHeight: CGFloat
    var isBinOpen = false
    /// How many clips are in the bin, which VoiceOver says.
    var binCount = 0
    let onClick: () -> Void

    @State private var dragStartHeight: CGFloat?
    /// Whether the press has gone far enough to be a drag; from then on it
    /// is one, also back where it began.
    @State private var hasMoved = false
    /// How far a press goes before it resizes, as a filmstrip's before it
    /// drags: a click's few stray points don't.
    static let dragThreshold: CGFloat = 3
    /// How far VoiceOver's adjust moves it.
    private static let step: CGFloat = 40
    /// True while the drag lasts, however it ends. A drag cancelled (the
    /// app put away mid-drag) never calls `onEnded`; this is reset then
    /// too, and clears what the drag kept, so the next drag doesn't start
    /// from the old height.
    @GestureState private var isDragging = false
    @State private var isHovering = false

    private var isActive: Bool { isHovering || dragStartHeight != nil }

    var body: some View {
        // A grip rather than a bare line: the seam between the viewer and
        // the timeline is the one divider in the window that moves, so it
        // says so.
        ZStack {
            Design.Surface.raised.color
            Capsule()
                .fill(isActive ? Design.textSecondary : Design.textTertiary.opacity(0.55))
                .frame(width: isActive ? 44 : 28, height: 3)
        }
        .frame(height: 9)
        .overlay(alignment: .top) { Design.hairline.frame(height: 1) }
        .overlay(alignment: .bottom) { Design.hairline.frame(height: 1) }
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .editorAnimation(Design.Motion.select, value: isActive)
        .pointerStyle(.rowResize)
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .updating($isDragging) { _, dragging, _ in dragging = true }
                .onChanged { value in
                    let start = dragStartHeight ?? height
                    if dragStartHeight == nil {
                        dragStartHeight = height
                        hasMoved = false
                    }
                    if hypot(value.translation.width, value.translation.height) >= Self.dragThreshold { hasMoved = true }
                    guard hasMoved else { return }
                    resize(to: start - value.translation.height)
                }
                .onEnded { _ in
                    dragStartHeight = nil
                    if !hasMoved { onClick() }
                }
        )
        // `hasMoved` is left for `onEnded`, whichever comes first.
        .onChange(of: isDragging) { _, dragging in
            if !dragging { dragStartHeight = nil }
        }
        .help(isBinOpen ? "Drag to resize the timeline. Click to close the clip bin." : "Drag to resize the timeline. Click to open the clip bin.")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Timeline height and clip bin")
        .accessibilityValue("\(Int(height)) points, clip bin \(isBinOpen ? "open" : "closed"), \(binCount == 1 ? "1 clip" : "\(binCount) clips") in it")
        .accessibilityHint("Press to open or close the clip bin; adjust to resize the timeline")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, onClick)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: resize(to: height + Self.step)
            case .decrement: resize(to: height - Self.step)
            @unknown default: break
            }
        }
    }

    private func resize(to tall: CGFloat) {
        height = min(maxHeight, max(minHeight, tall))
    }
}
