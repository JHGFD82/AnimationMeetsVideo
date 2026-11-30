import AppKit
import SwiftUI

/// What an in-window popover points at: a view that marks itself with
/// `windowPopoverSource`, which the editor's popovers are drawn beside.
enum WindowPopoverSource: Hashable {
    /// The browser, whose picks the scene splitter follows.
    case sceneSplitter
    /// The header's console button.
    case pythonConsole
}

/// Where each source is, for the popovers drawn over the editor.
struct WindowPopoverAnchors: PreferenceKey {
    static let defaultValue: [WindowPopoverSource: Anchor<CGRect>] = [:]

    static func reduce(value: inout [WindowPopoverSource: Anchor<CGRect>], nextValue: () -> [WindowPopoverSource: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

extension View {
    /// Marks this view as what a popover from `source` points at.
    func windowPopoverSource(_ source: WindowPopoverSource) -> some View {
        anchorPreference(key: WindowPopoverAnchors.self, value: .bounds) { [source: $0] }
    }
}

/// A popover drawn in the window's own views rather than a window of its
/// own (which `NSPopover` is), so sharing the window's screen shows it: a
/// floating bubble beside `anchor`, its arrow pointing at it, with a title
/// and a close button along its top. Escape closes it too. It keeps
/// within `stage`, the space it is drawn over, and shrinks to fit there.
struct WindowPopover<Content: View>: View {
    let title: String
    /// What it points at, in the stage's coordinates.
    let anchor: CGRect
    /// The anchor's side it opens on: `.trailing` or `.bottom`.
    let edge: Edge
    let size: CGSize
    /// The space it is drawn over.
    let stage: CGSize
    let onClose: () -> Void
    @ViewBuilder let content: Content

    private static var arrow: CGFloat { 9 }
    private static var margin: CGFloat { Design.Space.step }
    static var titleHeight: CGFloat { 30 }

    /// Where the bubble goes, in the stage's coordinates.
    var frame: CGRect {
        let margin = Self.margin
        switch edge {
        case .bottom:
            let y = anchor.maxY + Self.arrow
            let width = min(size.width, stage.width - 2 * margin)
            let height = min(size.height, stage.height - y - margin)
            let x = (anchor.midX - width / 2).clamped(between: margin, and: max(margin, stage.width - width - margin))
            return CGRect(x: x, y: y, width: width, height: max(height, 0))
        default:
            let x = anchor.maxX + Self.arrow
            let width = min(size.width, stage.width - x - margin)
            let height = min(size.height, stage.height - 2 * margin)
            let y = (anchor.midY - height / 2).clamped(between: margin, and: max(margin, stage.height - height - margin))
            return CGRect(x: x, y: y, width: max(width, 0), height: height)
        }
    }

    var body: some View {
        let frame = frame
        VStack(spacing: 0) {
            HStack(spacing: Design.Space.step) {
                Text(title)
                    .font(Design.Typeface.panelTitle)
                    .foregroundStyle(Design.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                Button(action: onClose) {
                    Image(systemName: Design.Symbol.close)
                }
                .buttonStyle(.icon)
                .help("Close (Escape)")
                .accessibilityLabel("Close \(title)")
            }
            .padding(.horizontal, Design.Space.group)
            .frame(height: Self.titleHeight)
            Design.hairline.frame(height: 1)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: frame.width, height: frame.height)
        .floatingSurface(radius: Design.Radius.sheet)
        .overlay(alignment: .topLeading) { arrowShape(in: frame).decorative() }
        .onExitCommand(perform: onClose)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .position(x: frame.midX, y: frame.midY)
    }

    /// The arrow on the bubble's side facing the anchor, at the anchor's
    /// middle where the bubble reaches it.
    private func arrowShape(in frame: CGRect) -> some View {
        let arrow = Self.arrow
        return Path { path in
            switch edge {
            case .bottom:
                let x = (anchor.midX - frame.minX).clamped(between: Design.Radius.sheet + arrow, and: max(Design.Radius.sheet + arrow, frame.width - Design.Radius.sheet - arrow))
                path.move(to: CGPoint(x: x - arrow, y: 0.5))
                path.addLine(to: CGPoint(x: x, y: -arrow))
                path.addLine(to: CGPoint(x: x + arrow, y: 0.5))
            default:
                let y = (anchor.midY - frame.minY).clamped(between: Design.Radius.sheet + arrow, and: max(Design.Radius.sheet + arrow, frame.height - Design.Radius.sheet - arrow))
                path.move(to: CGPoint(x: 0.5, y: y - arrow))
                path.addLine(to: CGPoint(x: -arrow, y: y))
                path.addLine(to: CGPoint(x: 0.5, y: y + arrow))
            }
            path.closeSubpath()
        }
        .fill(Design.Surface.floating.color)
    }
}

extension View {
    /// Calls `action` when a button goes down in this view's window outside
    /// every rectangle of `keeping` (in the window's content, top left at
    /// zero, as SwiftUI's global space), while `isActive`: an in-window
    /// popover closing as a popover does on a click elsewhere. The click
    /// still goes where it was aimed.
    func onPressOutside(_ keeping: [CGRect], isActive: Bool, perform action: @escaping () -> Void) -> some View {
        background(PressOutsideMonitor(keeping: keeping, isActive: isActive, action: action))
    }
}

private struct PressOutsideMonitor: NSViewRepresentable {
    let keeping: [CGRect]
    let isActive: Bool
    let action: () -> Void

    func makeNSView(context: Context) -> MonitorView { MonitorView() }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.keeping = keeping
        view.action = action
        view.isActive = isActive
    }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) {
        view.isActive = false
    }

    final class MonitorView: NSView {
        var keeping: [CGRect] = []
        var action: () -> Void = {}
        var isActive = false {
            didSet { if isActive != oldValue { isActive ? start() : stop() } }
        }
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        private func start() {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
                nonisolated(unsafe) let event = event
                MainActor.assumeIsolated { self?.pressed(event) }
                return event
            }
        }

        private func pressed(_ event: NSEvent) {
            guard let window, event.window === window, let content = window.contentView else { return }
            let point = CGPoint(x: event.locationInWindow.x, y: content.bounds.height - event.locationInWindow.y)
            if keeping.contains(where: { $0.contains(point) }) { return }
            // After the press has gone where it was aimed.
            DispatchQueue.main.async { [action] in action() }
        }

        private func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
