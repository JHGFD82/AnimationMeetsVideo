import AppKit
import SwiftUI

/// The window the scene splitter can have to itself, which goes to any
/// display, where the popover it otherwise is can't leave the editor's
/// (docs/scene-cuts.md, "In a window of its own"). `EditorPopovers` opens
/// and closes it, and keeps where it is.
@MainActor
final class SceneSplitterWindow {
    private(set) var panel: NSPanel?
    private weak var splitter: SceneSplitter?
    private var observers: [NSObjectProtocol] = []
    /// Follows the drag that took the splitter out, until it is let go.
    private var drag: EventMonitor?
    /// From the pointer to the panel's top left, while dragged.
    private var grip = CGSize.zero
    private var onMove: (CGRect) -> Void = { _ in }

    static let leastContent = CGSize(width: 520, height: 420)

    /// Opens it at `frame` on the screen, or over `editor` when no display
    /// has room there any more. `onMove` is told where it is put,
    /// `onPutBack` that it is to go back into the editor.
    func open(
        _ splitter: SceneSplitter, at frame: CGRect, editor: NSWindow?,
        onMove: @escaping (CGRect) -> Void, onPutBack: @escaping () -> Void
    ) {
        guard panel == nil else { return }
        self.splitter = splitter
        self.onMove = onMove
        let panel = SplitterPanel(
            contentRect: frame, styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false
        )
        panel.title = "Scene Splitter"
        panel.editorUndo = { [weak editor] in editor?.undoManager }
        panel.onCancel = { [weak splitter] in splitter?.close() }
        panel.isReleasedWhenClosed = false
        // On another display it stays in view while another app is used.
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = false
        panel.collectionBehavior = [.fullScreenAuxiliary]
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentMinSize = Self.leastContent
        panel.contentView = NSHostingView(rootView: SceneSplitterView(splitter: splitter))
        let back = NSTitlebarAccessoryViewController()
        back.layoutAttribute = .trailing
        back.view = NSHostingView(rootView: PutBackButton(action: onPutBack))
        back.view.frame.size = back.view.fittingSize
        panel.addTitlebarAccessoryViewController(back)
        panel.setFrame(Self.placed(frame, screens: NSScreen.screens.map(\.visibleFrame), over: editor?.frame), display: false)
        self.panel = panel
        watch(panel)
        splitter.ownWindow = panel
        setLevel()
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        guard let panel else { return }
        self.panel = nil
        drag = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        splitter?.ownWindow = nil
        panel.orderOut(nil)
        panel.contentView = nil
    }

    /// Goes on with the drag that took the splitter out of the editor, its
    /// title under the pointer, which is at `point` of the screen.
    func follow(from point: CGPoint) {
        guard let panel else { return }
        grip = CGSize(width: panel.frame.minX - point.x, height: panel.frame.maxY - point.y)
        drag = EventMonitor([.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self, let panel = self.panel else { return false }
            let at = event.window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
            panel.setFrameTopLeftPoint(CGPoint(x: at.x + grip.width, y: at.y + grip.height))
            if event.type == .leftMouseUp { drag = nil }
            return false
        }
    }

    /// `frame` where enough of its title is on one of `screens` to be
    /// moved by; otherwise, its display gone, in the middle of `editor`.
    static func placed(_ frame: CGRect, screens: [CGRect], over editor: CGRect?) -> CGRect {
        let title = CGRect(x: frame.minX, y: frame.maxY - 28, width: frame.width, height: 28)
        let isReachable = screens.contains { screen in
            let shown = screen.intersection(title)
            return shown.width >= 80 && shown.height >= 14
        }
        guard !isReachable, let around = editor ?? screens.first else { return frame }
        return CGRect(x: around.midX - frame.width / 2, y: around.midY - frame.height / 2, width: frame.width, height: frame.height)
    }

    private func watch(_ panel: NSPanel) {
        func observe(_ name: Notification.Name, of object: Any?, _ action: @escaping @MainActor (SceneSplitterWindow) -> Void) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self.map(action) }
            })
        }
        observe(NSWindow.willCloseNotification, of: panel) { $0.splitter?.close() }
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            observe(name, of: panel) { own in own.panel.map { own.onMove($0.frame) } }
        }
        observe(NSWindow.didChangeScreenNotification, of: panel) { $0.setLevel() }
        // The external display's window coming up, or the app going.
        observe(NSWindow.didBecomeKeyNotification, of: nil) { $0.setLevel() }
        observe(NSApplication.didBecomeActiveNotification, of: nil) { $0.setLevel() }
        observe(NSApplication.didResignActiveNotification, of: nil) { $0.setLevel() }
    }

    /// Over the editor, and over the external display's picture on its
    /// screen, while the app is the active one.
    private func setLevel() {
        guard let panel else { return }
        let external = ExternalDisplayController.level(whileActive: true)
        let isOverPicture = NSApp.windows.contains { $0 !== panel && $0.isVisible && $0.level == external && $0.screen == panel.screen }
        let level: NSWindow.Level = !NSApp.isActive ? .normal
            : isOverPicture ? NSWindow.Level(external.rawValue + 1) : .floating
        if panel.level != level { panel.level = level }
    }
}

/// The splitter's window: ⌘Z in it undoes what the editor's does, and
/// Escape closes it.
private final class SplitterPanel: NSPanel {
    var editorUndo: () -> UndoManager? = { nil }
    var onCancel: () -> Void = {}
    override var undoManager: UndoManager? { editorUndo() ?? super.undoManager }
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel() }
}

private struct PutBackButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: Design.Symbol.putBackInEditor) }
            .buttonStyle(.icon)
            .help("Put it back in the editor")
            .accessibilityLabel("Put Back in Editor")
            .padding(.horizontal, Design.Space.close)
            .preferredColorScheme(.dark)
    }
}
