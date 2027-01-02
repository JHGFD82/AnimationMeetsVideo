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
///
/// Given `onPlace`, it can be moved by its title and resized by its sides
/// and corners; from the keyboard, Option and the arrows move it, with
/// Shift too they resize it, and VoiceOver has actions for both. Where it
/// was put is `place`, and it has no arrow there. A double-click on its
/// title puts it back beside its anchor.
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
    /// Where the person put it; nil beside its anchor.
    var place: CGRect? = nil
    /// No smaller than this by hand.
    var leastSize = CGSize.zero
    /// It is being put somewhere, or back beside its anchor (nil); true
    /// once let go. Nil for one that stays where it is.
    var onPlace: ((CGRect?, _ isSettled: Bool) -> Void)? = nil
    /// It is to have a window of its own, by its button or VoiceOver. Nil
    /// for one that is only ever in this one.
    var onTakeOut: (() -> Void)? = nil
    /// Its title is dragged to a point of the window, from another: true
    /// once it has been taken out there, which ends the drag.
    var onDragOut: ((_ from: CGPoint, _ to: CGPoint) -> Bool)? = nil
    @ViewBuilder let content: Content

    /// Its frame as the drag under way began.
    @State private var dragged: CGRect?

    private static var arrow: CGFloat { 9 }
    private static var margin: CGFloat { Design.Space.step }
    /// How far a key moves or resizes it.
    private static var keyStep: CGFloat { 30 }
    static var titleHeight: CGFloat { 30 }

    /// Where the bubble goes, in the stage's coordinates.
    var frame: CGRect {
        let margin = Self.margin
        if let place { return WindowPopoverPlace.held(place, in: stage, margin: margin) }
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
                if let onTakeOut {
                    Button(action: onTakeOut) { Image(systemName: Design.Symbol.ownWindow) }
                        .buttonStyle(.icon)
                        .help("Open in a window of its own, which can go to another display. Dragging it out of this window does too.")
                        .accessibilityLabel("Open \(title) in Its Own Window")
                }
                Button(action: onClose) {
                    Image(systemName: Design.Symbol.close)
                }
                .buttonStyle(.icon)
                .help("Close (Escape)")
                .accessibilityLabel("Close \(title)")
            }
            .padding(.horizontal, Design.Space.group)
            .frame(height: Self.titleHeight)
            .modifier(TitleDrag(isOn: onPlace != nil, onDrag: dragTitle, onEnded: settle, onPutBack: { onPlace?(nil, true) }))
            Design.hairline.frame(height: 1)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: frame.width, height: frame.height)
        .floatingSurface(radius: Design.Radius.sheet)
        .overlay(alignment: .topLeading) {
            if place == nil { arrowShape(in: frame).decorative() }
        }
        .overlay {
            if onPlace != nil { WindowPopoverEdges(onDrag: resize, onEnded: settle) }
        }
        .background { if onPlace != nil { KeyPressMonitor(handler: takeKey, takesClaimedKeys: true) } }
        .background { WindowPopoverGround() }
        .environment(\.isInWindowPopover, true)
        .onExitCommand(perform: onClose)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .accessibilityActions { if onPlace != nil { placingActions } }
        .position(x: frame.midX, y: frame.midY)
    }

    // MARK: Moving and resizing

    private func dragTitle(_ drag: DragGesture.Value) {
        if onDragOut?(drag.startLocation, drag.location) == true {
            dragged = nil
            return
        }
        move(by: drag.translation)
    }

    private func move(by change: CGSize) {
        let start = dragged ?? frame
        dragged = start
        onPlace?(moved(start, by: change), false)
    }

    private func resize(_ edges: Edge.Set, by change: CGSize) {
        let start = dragged ?? frame
        // A press that goes nowhere leaves it beside its anchor.
        guard dragged != nil || change != .zero else { return }
        dragged = start
        onPlace?(resized(start, edges, by: change), false)
    }

    private func settle() {
        guard dragged != nil else { return }
        dragged = nil
        onPlace?(frame, true)
    }

    private func moved(_ frame: CGRect, by change: CGSize) -> CGRect {
        WindowPopoverPlace.held(frame.offsetBy(dx: change.width, dy: change.height), in: stage, margin: Self.margin)
    }

    private func resized(_ frame: CGRect, _ edges: Edge.Set, by change: CGSize) -> CGRect {
        WindowPopoverPlace.resized(frame, edges: edges, by: change, least: leastSize, in: stage, margin: Self.margin)
    }

    /// Option and an arrow move it, with Shift too its right side or its
    /// bottom.
    private func takeKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard flags == .option || flags == [.option, .shift] else { return false }
        let step = Self.keyStep
        let change: CGSize
        switch KeyClaim.key(of: event) {
        case .leftArrow: change = CGSize(width: -step, height: 0)
        case .rightArrow: change = CGSize(width: step, height: 0)
        case .upArrow: change = CGSize(width: 0, height: -step)
        case .downArrow: change = CGSize(width: 0, height: step)
        default: return false
        }
        onPlace?(flags.contains(.shift) ? resized(frame, [.trailing, .bottom], by: change) : moved(frame, by: change), true)
        return true
    }

    @ViewBuilder private var placingActions: some View {
        let step = Self.keyStep * 2
        Button("Move Left") { onPlace?(moved(frame, by: CGSize(width: -step, height: 0)), true) }
        Button("Move Right") { onPlace?(moved(frame, by: CGSize(width: step, height: 0)), true) }
        Button("Move Up") { onPlace?(moved(frame, by: CGSize(width: 0, height: -step)), true) }
        Button("Move Down") { onPlace?(moved(frame, by: CGSize(width: 0, height: step)), true) }
        Button("Make Larger") { onPlace?(resized(frame, [.trailing, .bottom], by: CGSize(width: step, height: step)), true) }
        Button("Make Smaller") { onPlace?(resized(frame, [.trailing, .bottom], by: CGSize(width: -step, height: -step)), true) }
        Button("Put Back") { onPlace?(nil, true) }
        if let onTakeOut { Button("Open in Its Own Window", action: onTakeOut) }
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

/// Moves a popover by its title: the bar around the title and the close
/// button, which keeps its click.
private struct TitleDrag: ViewModifier {
    let isOn: Bool
    let onDrag: (DragGesture.Value) -> Void
    let onEnded: () -> Void
    let onPutBack: () -> Void

    func body(content: Content) -> some View {
        if isOn {
            content
                .contentShape(Rectangle())
                .onTapGesture(count: 2, perform: onPutBack)
                .gesture(
                    // The window's coordinates: its own move with it.
                    DragGesture(minimumDistance: 2, coordinateSpace: .global)
                        .onChanged(onDrag)
                        .onEnded { _ in onEnded() }
                )
                .help("Drag to move this; double-click to put it back beside the browser")
        } else {
            content
        }
    }
}

/// Where a popover is in its window, so that the event monitors of the views
/// it covers leave the pointer to it (`WindowInputBlock.isCovered`): they
/// hear every event over their own bounds, whatever is drawn on top, and the
/// timeline skimmed under the scene splitter.
private struct WindowPopoverGround: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowPopoverGroundView { WindowPopoverGroundView() }
    func updateNSView(_ view: WindowPopoverGroundView, context: Context) {}
    static func dismantleNSView(_ view: WindowPopoverGroundView, coordinator: ()) { WindowPopoverGroundView.all.remove(view) }
}

final class WindowPopoverGroundView: NSView {
    fileprivate static let all = NSHashTable<WindowPopoverGroundView>.weakObjects()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        Self.all.add(self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Whether a popover of `window` is at `location`, in its coordinates.
    static func covers(_ location: NSPoint, in window: NSWindow) -> Bool {
        all.allObjects.contains { $0.window === window && $0.bounds.contains($0.convert(location, from: nil)) }
    }
}

extension EnvironmentValues {
    /// Whether a view is in a popover drawn in the window (`WindowPopover`).
    @Entry var isInWindowPopover = false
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

private struct PressOutsideMonitor: EventMonitoring {
    let keeping: [CGRect]
    let isActive: Bool
    let action: () -> Void

    func update(_ view: MonitorView) {
        view.keeping = keeping
        view.action = action
        view.isListening = isActive
    }

    final class MonitorView: EventMonitorView {
        var keeping: [CGRect] = []
        var action: () -> Void = {}

        override var pointerEvents: NSEvent.EventTypeMask { .presses }

        override func hear(_ event: NSEvent, in window: NSWindow) -> Bool {
            guard let point = event.globalLocation, !keeping.contains(where: { $0.contains(point) }) else { return false }
            // After the press has gone where it was aimed.
            DispatchQueue.main.async { [action] in action() }
            return false
        }
    }
}
