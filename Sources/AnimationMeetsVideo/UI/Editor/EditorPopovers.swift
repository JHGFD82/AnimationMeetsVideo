import AppKit
import SwiftUI

/// The editor's popovers, drawn in its window beside what they point at
/// (`WindowPopover`): the scene splitter, out of the browser over the
/// viewer, and the Python Console, under the header's console button.
///
/// The splitter can be moved and resized, and stays where it was put. It
/// closes on a press anywhere but on it or the browser, whose picks it
/// shows; while it is open its keys are its own, and the editor's key monitors
/// leave them to it (`KeyClaim`). The console stays
/// open until it is closed, so a script's output is there to read.
struct EditorPopovers: View {
    let anchors: [WindowPopoverSource: Anchor<CGRect>]
    let splitter: SceneSplitter
    /// The window, for the console, which shows in one window at a time.
    @State private var window: NSWindow?

    /// Where the splitter was put, and where it is while dragged there.
    @AppStorage(Preferences.sceneSplitterPlace) private var splitterPlace = WindowPopoverPlace()
    @State private var draggedPlace: CGRect?

    private static let splitterSize = CGSize(width: 680, height: 600)
    /// The least its controls fit in, title included.
    private static let leastSplitterSize = CGSize(width: 520, height: 452)
    private static let consoleSize = CGSize(width: 620, height: 380)

    var body: some View {
        GeometryReader { proxy in
            let stage = proxy.size
            let origin = proxy.frame(in: .global).origin
            ZStack(alignment: .topLeading) {
                if splitter.isOpen, let anchor = anchors[.sceneSplitter] {
                    let source = proxy[anchor]
                    let popover = WindowPopover(
                        title: "Scene Splitter", anchor: source, edge: .trailing,
                        size: Self.splitterSize, stage: stage, onClose: splitter.close,
                        place: draggedPlace ?? splitterPlace.frame, leastSize: Self.leastSplitterSize,
                        onPlace: { frame, isSettled in
                            draggedPlace = isSettled ? nil : frame
                            if isSettled { splitterPlace = WindowPopoverPlace(frame) }
                        }
                    ) {
                        SceneSplitterView(splitter: splitter)
                    }
                    popover
                        .background(KeyClaim(keys: SceneSplitter.keys, isActive: true, onOutsidePress: {}))
                        .onPressOutside(
                            // The sides it is resized by reach past it.
                            [popover.frame.insetBy(dx: -WindowPopoverEdges.outside, dy: -WindowPopoverEdges.outside), source]
                                .map { $0.offsetBy(dx: origin.x, dy: origin.y) },
                            isActive: true, perform: splitter.close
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
        .background(WindowReader { new in
            if let old = window, old !== new { ScriptConsolePopover.shared.unregister(old) }
            window = new
            splitter.window = new
            if let new { ScriptConsolePopover.shared.register(new) }
        })
    }
}
