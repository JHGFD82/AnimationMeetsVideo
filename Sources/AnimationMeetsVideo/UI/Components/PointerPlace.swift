import AppKit
import SwiftUI

/// Where a view is, to ask whether the pointer is over it now, as a key is
/// pressed. Hovering tells only of moves: the pointer resting over a view
/// that has just appeared, or that a click elsewhere took the keys from,
/// may never have been told of. `PointerPlaceView` behind the view fills it
/// in.
@MainActor
final class PointerPlace {
    fileprivate(set) weak var view: EventMonitorView?

    /// Where the pointer is now, from the view's top left, over it or not;
    /// nil with the view in no window.
    var pointer: CGPoint? {
        guard let view, let window = view.window else { return nil }
        return view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
    }

    /// Not while a card, a sheet or a popover has the pointer there.
    var isPointerOver: Bool {
        guard let view, let window = view.window, !view.isHiddenOrHasHiddenAncestor else { return false }
        let pointer = window.mouseLocationOutsideOfEventStream
        return view.bounds.contains(view.convert(pointer, from: nil)) && !WindowInputBlock.blocks(.mouseMoved, at: pointer, for: view)
    }
}

/// Keeps `place` where it is drawn.
struct PointerPlaceView: EventMonitoring {
    let place: PointerPlace

    func update(_ view: PlaceView) { place.view = view }

    final class PlaceView: EventMonitorView {}
}
