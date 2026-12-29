import AppKit
import CoreMedia
import SwiftUI

/// A shape's tile as the skimmer's item.
struct ShapeTileID: Hashable {
    let clipID: UUID
}

extension NestedTimelinePreviews {
    /// What skimming a shape's tile shows: its clip, alone. Silent, but for
    /// a waveform, which is skimmed with the sound it draws.
    func skimTarget(of shape: PlacedShape) -> BrowserSkim.Target? {
        guard let alone = preview(ofShape: shape.clipID, in: shape.timelineID) else { return nil }
        var target = BrowserSkim.Target(
            item: ShapeTileID(clipID: shape.clipID),
            source: .timeline(alone.preview, name: shape.name, frameRate: alone.frameRate),
            start: alone.range.start, duration: alone.range.duration
        )
        target.isSilent = shape.type != .waveforms
        return target
    }

    /// What skimming a pattern's tile shows: the pattern, finished.
    func skimTarget(ofPattern pattern: Timeline) -> BrowserSkim.Target? {
        preview(of: pattern.id).map { preview in
            BrowserSkim.Target(
                item: TimelineStripID(timelineID: pattern.id),
                source: .timeline(preview, name: pattern.name, frameRate: pattern.frameRate),
                start: .zero, duration: pattern.duration
            )
        }
    }
}

/// Skims a tile of the Assets tab as a filmstrip is skimmed: the pointer's
/// way across its picture is time in it. One for each tile, kept with it.
@MainActor
final class TileSkimmer {
    /// How far across the pointer last was, from 0 to 1: where a click is.
    private var across = 0.0
    /// Opened by a double-click, so not skimmed again until the pointer
    /// leaves, though it is still over the tile.
    private var isOpened = false

    /// The pointer moved, or with nil left. `target` is asked for only when
    /// it is to be shown.
    func moved(to across: Double?, skims: Bool, in skim: BrowserSkim?, target: () -> BrowserSkim.Target?) {
        guard let across else {
            isOpened = false
            return
        }
        self.across = across
        if skims, !isOpened { show(in: skim, target: target) }
    }

    /// Shows the frame under the pointer: a click's, with skimming off.
    func show(in skim: BrowserSkim?, target: () -> BrowserSkim.Target?) {
        guard let skim, let target = target() else { return }
        skim.skim(target, at: Self.seconds(across: across, of: target))
    }

    /// The tile was opened in its designer.
    func opened(in skim: BrowserSkim?) {
        isOpened = true
        skim?.end()
    }

    /// The start of the frame `across` of the way through `target`.
    static func seconds(across: Double, of target: BrowserSkim.Target) -> Double {
        let rate = max(target.frameRate, 1)
        let last = max(0, target.seconds - 1 / rate)
        return min(last, (across.clamped(between: 0, and: 1) * target.seconds * rate).rounded(.down) / rate)
    }
}

extension BrowserSkim {
    /// Moves `target`'s skim position by `seconds`, from its start when it
    /// isn't skimmed yet: VoiceOver's Skim Forward and Skim Back.
    func skim(_ target: Target?, by seconds: Double) {
        guard let target else { return }
        skim(target, at: (self.target?.item == target.item ? self.seconds : 0) + seconds)
    }
}

extension View {
    /// Makes a tile's picture skimmed by the pointer: `onMove` hears how far
    /// across it is, from 0 to 1, and nil when it leaves; the line marks
    /// where `item` is skimmed. It takes no clicks.
    func skimmedAcross(_ item: AnyHashable, in skim: BrowserSkim?, onMove: @escaping (Double?) -> Void) -> some View {
        background { TilePointer(onMove: onMove) }
            .overlay {
                if let skim { TileSkimLine(skim: skim, item: item) }
            }
    }
}

/// The line on a tile at the frame the viewer shows, as `SkimLine` is on a
/// strip. A view of its own, reading the skim position, so only it redraws
/// as the pointer moves.
private struct TileSkimLine: View {
    let skim: BrowserSkim
    let item: AnyHashable

    var body: some View {
        // None on a single frame (a pattern with nothing moving), where it
        // would mark nothing.
        if let target = skim.target, target.item == item, target.seconds * target.frameRate > 1.5 {
            GeometryReader { proxy in
                Rectangle()
                    .fill(Design.skim)
                    .frame(width: 2)
                    .offset(x: skim.seconds / target.seconds * proxy.size.width - 1)
            }
            .allowsHitTesting(false)
        }
    }
}

/// Hears the pointer over the picture it is behind, by `StripPointer` as the
/// filmstrips do, and leaves clicks and drags to the tile.
struct TilePointer: NSViewRepresentable {
    let onMove: (Double?) -> Void

    func makeNSView(context: Context) -> PointerView {
        let view = PointerView()
        view.onMove = onMove
        return view
    }

    func updateNSView(_ view: PointerView, context: Context) { view.onMove = onMove }

    final class PointerView: NSView, StripPointer.Hearing {
        var onMove: ((Double?) -> Void)?

        override init(frame: NSRect) {
            super.init(frame: frame)
            // As a filmstrip's: they have a window that isn't the key one
            // sent moves at all.
            addTrackingArea(NSTrackingArea(
                rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self
            ))
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewWillMove(toWindow new: NSWindow?) {
            super.viewWillMove(toWindow: new)
            if new == nil { StripPointer.shared.remove(self) }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { StripPointer.shared.add(self) }
        }

        override func mouseMoved(with event: NSEvent) { StripPointer.shared.moved(event) }

        override func mouseExited(with event: NSEvent) { StripPointer.shared.left(self) }

        /// What takes clicks there is the tile's, or the list's around it:
        /// nothing drawn over the list.
        func isHit(by hit: NSView) -> Bool {
            guard let list = enclosingScrollView else { return hit.window === window }
            return hit.isDescendant(of: list)
        }

        func pointerMoved(_ event: NSEvent) {
            onMove?(convert(event.locationInWindow, from: nil).x / max(bounds.width, 1))
        }

        func pointerLeft() { onMove?(nil) }
    }
}
