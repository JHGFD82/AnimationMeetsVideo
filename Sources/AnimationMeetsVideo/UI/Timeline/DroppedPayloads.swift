import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

/// Reads what was dropped on the tracks.
enum DroppedPayloads {
    @MainActor
    static func load<Payload: Transferable & Sendable>(_ type: Payload.Type, from providers: [NSItemProvider]) async -> [Payload] {
        var payloads: [Payload] = []
        for provider in providers {
            let payload: Payload? = await withCheckedContinuation { continuation in
                _ = provider.loadTransferable(type: type) { result in
                    continuation.resume(returning: try? result.get())
                }
            }
            if let payload { payloads.append(payload) }
        }
        return payloads
    }
}

extension ClipDropPayload {
    /// Whether it makes clips wherever on the tracks it is dropped, as a
    /// shape, a generator and a file do; an effect or a transition needs a
    /// clip to go on.
    var makesClips: Bool { shape != nil || generator != nil || file != nil }

    /// The drag over a drop target, which can read only its URL before the
    /// drop.
    @MainActor static var dragged: ClipDropPayload? {
        TransitionDragSession.shared.dragURL().flatMap(URL.init(string:)).map(ClipDropPayload.init(url:))
    }
}

extension DropInfo {
    /// Whether the drag makes clips wherever on the tracks it is dropped. It
    /// travels as a URL, where media from the browser is text.
    @MainActor var makesClips: Bool {
        hasItemsConforming(to: [.url]) && ClipDropPayload.dragged?.makesClips != false
    }

    /// What was dropped as URLs; empty for media, which is text. Asked for
    /// a type a dropped item doesn't have, `itemProviders(for:)` still gives
    /// a provider for the item, with nothing in it, so its being empty says
    /// nothing of what was dropped.
    var urlProviders: [NSItemProvider] {
        itemProviders(for: [.url]).filter { $0.hasItemConformingToTypeIdentifier(UTType.url.identifier) }
    }
}
