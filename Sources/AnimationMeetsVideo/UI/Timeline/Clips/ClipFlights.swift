import CoreGraphics
import Foundation
import os

/// A window-coordinate frame a view keeps up to date, in a box so that
/// recording it doesn't redraw the view.
@MainActor
final class FrameBox {
    var frame: CGRect = .zero
    /// Set once a clip's block has been laid out and taken up any flight
    /// to it.
    let arrived = OnceFlag()
}

/// A flag set once. Read as a view is laid out, which SwiftUI may do off
/// the main thread, so it can be read from any.
final class OnceFlag: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: false)

    var isSet: Bool { state.withLock { $0 } }

    func set() { state.withLock { $0 = true } }
}

/// Where a clip dropped on another layer was let go (where its start was
/// drawn, in window coordinates), for the block that shows it there to
/// arrive from. The block that was dragged belongs to the layer the clip
/// left, and is gone once the edit lands, so the new one takes up the
/// motion from where the old one was.
@MainActor
final class ClipFlights {
    static let shared = ClipFlights()

    /// How long after a drop a clip's new block still arrives from it.
    private static let lifetime: TimeInterval = 1.5

    private var departed: [UUID: (start: CGPoint, at: Date)] = [:]

    func depart(_ clipID: UUID, from start: CGPoint) {
        departed[clipID] = (start, Date())
    }

    /// Where the clip was let go, once; nil if it wasn't, or long ago.
    func arrive(_ clipID: UUID) -> CGPoint? {
        guard let flight = departed.removeValue(forKey: clipID) else { return nil }
        return Date().timeIntervalSince(flight.at) < Self.lifetime ? flight.start : nil
    }
}
