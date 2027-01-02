import AppKit
import SwiftUI

/// The editor's popovers, drawn in its window beside what they point at
/// (`WindowPopover`): the scene splitter, out of the browser over the
/// viewer, and the Python Console, under the header's console button.
///
/// The splitter can be moved and resized, and stays where it was put. It
/// closes on a press anywhere but on it or the browser, whose picks it
/// shows; while it is open its keys are its own, and the editor's key monitors
/// leave them to it (`KeyClaim`). Taken out, by its button or dragged past
/// the window's edge, it is in a window of its own (`SceneSplitterWindow`)
/// until it is put back. The console stays
/// open until it is closed, so a script's output is there to read.
struct EditorPopovers: View {
    let anchors: [WindowPopoverSource: Anchor<CGRect>]
    let splitter: SceneSplitter
    /// The window, for the console, which shows in one window at a time.
    @State private var window: NSWindow?

    /// Where the splitter was put, and where it is while dragged there.
    @AppStorage(Preferences.sceneSplitterPlace) private var splitterPlace = WindowPopoverPlace()
    @State private var draggedPlace: CGRect?
    /// Where its own window is, while it is to have one, on the displays.
    @AppStorage(Preferences.sceneSplitterWindow) private var ownPlace = WindowPopoverPlace()
    @State private var ownWindow = SceneSplitterWindow()
    /// How far past the window's edge its title is dragged out.
    private static let wayOut: CGFloat = 12

    private static let splitterSize = CGSize(width: 680, height: 600)
    /// The least its controls fit in, title included.
    private static let leastSplitterSize = CGSize(width: 520, height: 452)
    private static let consoleSize = CGSize(width: 620, height: 380)

    var body: some View {
        GeometryReader { proxy in
            let stage = proxy.size
            let origin = proxy.frame(in: .global).origin
            ZStack(alignment: .topLeading) {
                if splitter.isOpen, ownPlace.frame == nil, let anchor = anchors[.sceneSplitter] {
                    let source = proxy[anchor]
                    let popover = WindowPopover(
                        title: "Scene Splitter", anchor: source, edge: .trailing,
                        size: Self.splitterSize, stage: stage, onClose: splitter.close,
                        place: draggedPlace ?? splitterPlace.frame, leastSize: Self.leastSplitterSize,
                        onPlace: { frame, isSettled in
                            draggedPlace = isSettled ? nil : frame
                            if isSettled { splitterPlace = WindowPopoverPlace(frame) }
                        },
                        onTakeOut: { takeOut() },
                        onDragOut: { dragOut(from: $0, to: $1, grip: $0.x - (splitterPlace.frame?.minX ?? source.maxX) - origin.x) }
                    ) {
                        SceneSplitterView(splitter: splitter)
                    }
                    popover
                        .background(KeyClaim(keys: SceneSplitter.keys, isActive: true, onOutsidePress: {}))
                        .onPressOutside(
                            // The sides it is resized by reach past it.
                            [popover.frame.insetBy(dx: -WindowPopoverEdges.outside, dy: -WindowPopoverEdges.outside), source]
                                .map { $0.offsetBy(dx: origin.x, dy: origin.y) },
                            isActive: true, perform: splitter.putAway
                        )
                        .transition(.opacity)
                }
                if let window, ScriptConsolePopover.shared.window == ObjectIdentifier(window), let anchor = anchors[.pythonConsole] {
                    WindowPopover(
                        title: ScriptConsolePopover.title(for: ProjectWindows.shared.frontProject), anchor: proxy[anchor],
                        edge: .bottom, size: Self.consoleSize, stage: stage, onClose: ScriptConsolePopover.shared.close
                    ) {
                        ScriptConsole(transcript: .shared, runner: .shared)
                    }
                    .transition(.opacity)
                }
            }
            .frame(width: stage.width, height: stage.height, alignment: .topLeading)
        }
        .animation(Design.Motion.respecting(Design.Motion.fade), value: splitter.isOpen)
        .onChange(of: splitter.isOpen && ownPlace.frame != nil, initial: true) { _, isOut in
            guard isOut, let frame = ownPlace.frame else { return ownWindow.close() }
            ownWindow.open(
                splitter, at: frame, editor: window,
                onMove: { ownPlace = WindowPopoverPlace($0) }, onPutBack: { ownPlace = WindowPopoverPlace() }
            )
        }
        .onDisappear { ownWindow.close() }
        .background(WindowReader { new in
            if let old = window, old !== new { ScriptConsolePopover.shared.unregister(old) }
            window = new
            splitter.window = new
            if let new { ScriptConsolePopover.shared.register(new) }
        })
    }

    /// Gives the splitter a window of its own where it stands, a little off
    /// so that it is seen to have come out.
    private func takeOut() {
        let size = splitterPlace.frame?.size ?? Self.splitterSize
        let around = window?.frame ?? NSScreen.main?.visibleFrame ?? .zero
        ownPlace = WindowPopoverPlace(CGRect(
            x: around.midX - size.width / 2, y: around.midY - size.height / 2, width: size.width, height: size.height
        ))
    }

    /// Takes the splitter out once its title, held `grip` from its left, is
    /// dragged from `start` past the window's edge to `end`, both in the
    /// window's content. The drag goes on with its window.
    private func dragOut(from start: CGPoint, to end: CGPoint, grip: CGFloat) -> Bool {
        guard ownPlace.frame == nil, let window, let content = window.contentView?.bounds,
              !content.insetBy(dx: -Self.wayOut, dy: -Self.wayOut).contains(end)
        else { return false }
        let size = splitterPlace.frame?.size ?? Self.splitterSize
        let at = window.convertPoint(toScreen: CGPoint(x: end.x, y: content.height - end.y))
        let frame = CGRect(
            x: at.x - grip.clamped(between: 40, and: size.width - 40), y: at.y + 14 - size.height, width: size.width, height: size.height
        )
        draggedPlace = nil
        ownPlace = WindowPopoverPlace(frame)
        ownWindow.open(
            splitter, at: frame, editor: window,
            onMove: { ownPlace = WindowPopoverPlace($0) }, onPutBack: { ownPlace = WindowPopoverPlace() }
        )
        ownWindow.follow(from: at)
        return true
    }
}
