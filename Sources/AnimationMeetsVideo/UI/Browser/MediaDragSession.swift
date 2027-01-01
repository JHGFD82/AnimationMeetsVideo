import AppKit
import CoreMedia
import Foundation
import Observation

/// The drag of media from the browser in progress, shared by the browser
/// that started it and the timeline it is over. A drop target can't read
/// a drag's payload until the drop, so what is dragged is noted here as
/// the drag begins; the layer it is over notes itself here while the
/// media would fit there, so the layer draws where it would land and the
/// browser stops drawing its thumbnail under the pointer.
@MainActor @Observable
final class MediaDragSession {
    static let shared = MediaDragSession()

    /// What is being dragged; empty when no drag from the browser is on.
    private(set) var pieces: [MediaPiece] = []
    /// The layer the drag is over, while the media would go on it.
    private(set) var targetLayerID: UUID?
    /// Where the pointer is on that layer: where the media would start. Kept
    /// apart from the layer so views of other layers, which read only the
    /// layer, don't redraw each time the pointer moves.
    private(set) var targetTime = CMTime.zero
    /// How the drag leans (`DragLean`), for the layer that draws it.
    private(set) var lean = 0.0
    /// Whether the drag is of clips from the clip bin.
    private(set) var isFromBin = false
    /// Whether the pointer has gone `clearance` from where the drag began,
    /// with the button still down: a drag meant to go somewhere, which
    /// slides the closed clip bin open. False again once the button is up,
    /// also for a drag SwiftUI started, whose end nobody is told of.
    private(set) var hasLeftStart = false
    /// The text on the system's drag pasteboard: the payload of the drag
    /// now on, or what an earlier one left. Replaced in tests.
    @ObservationIgnored var dragText: () -> String? = { NSPasteboard(name: .drag).string(forType: .string) }
    /// The pointer on the screen, and whether the button is down. Replaced
    /// in tests.
    @ObservationIgnored var pointer: () -> CGPoint = { NSEvent.mouseLocation }
    @ObservationIgnored var isButtonDown: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }
    /// Follows the pointer from where the drag began. By looking now and
    /// then rather than from the drag's own events, which only its source
    /// gets, and SwiftUI's drags have no source to ask.
    @ObservationIgnored private var following: Task<Void, Never>?

    /// How far the pointer goes before a drag has left where it began.
    static let clearance: CGFloat = 24
    private static let followedEvery: Duration = .milliseconds(50)

    /// Whether a drag of media from the browser is on. A drag SwiftUI
    /// started (a timeline's name) tells no one when it ends, so one
    /// cancelled leaves `pieces` behind; text another drag carries that
    /// isn't media from the browser (text from another app, an effect)
    /// says that drag is a different one. Text that can't be read yet
    /// doesn't say, so it is taken as this drag's.
    var isDragging: Bool {
        guard !pieces.isEmpty else { return false }
        return dragText().map(MediaDragPayload.isPayloadText) ?? true
    }

    func begin(_ pieces: [MediaPiece], isFromBin: Bool = false) {
        self.pieces = pieces
        self.isFromBin = isFromBin
        targetLayerID = nil
        hasLeftStart = false
        follow()
    }

    private func follow() {
        following?.cancel()
        let start = pointer()
        following = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.followedEvery)
                guard !Task.isCancelled, let self else { return }
                guard self.isButtonDown() else {
                    if self.hasLeftStart { self.hasLeftStart = false }
                    return
                }
                let now = self.pointer()
                if !self.hasLeftStart, hypot(now.x - start.x, now.y - start.y) >= Self.clearance { self.hasLeftStart = true }
            }
        }
    }

    func target(_ layerID: UUID?, at time: CMTime = .zero) {
        if targetLayerID != layerID { targetLayerID = layerID }
        if layerID != nil, targetTime != time { targetTime = time }
    }

    func lean(_ degrees: Double) {
        if lean != degrees { lean = degrees }
    }

    func end() {
        lean(0)
        following?.cancel()
        following = nil
        pieces = []
        isFromBin = false
        targetLayerID = nil
        hasLeftStart = false
    }
}
