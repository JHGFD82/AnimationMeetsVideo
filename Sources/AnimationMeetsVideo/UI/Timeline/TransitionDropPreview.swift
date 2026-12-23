import AppKit
import CoreMedia
import SwiftUI

/// The drag of a transition from the panel in progress. A drop target
/// can't read a drag's payload until the drop, so the kind is noted here
/// as the drag begins; the clip end it is over notes here where it would
/// land, which the layer draws (`TransitionDropPreview`).
@MainActor @Observable
final class TransitionDragSession {
    static let shared = TransitionDragSession()

    struct Target: Equatable {
        var layerID: UUID
        var landing: TransitionLanding
    }

    /// What the drag is over: an end of a clip.
    struct Place: Hashable {
        var clipID: UUID
        var edge: TransitionEdge
        /// Over the box of a transition already joining two clips, which
        /// lies on top of both.
        var isJoint = false
    }

    private(set) var target: Target?
    @ObservationIgnored private var kind: TransitionKind?
    @ObservationIgnored private var place: Place?
    @ObservationIgnored private var monitor: Any?
    /// The URL on the system's drag pasteboard. Replaced in tests.
    @ObservationIgnored var dragURL: () -> String? = { NSPasteboard(name: .drag).string(forType: .URL) }

    /// The transition being dragged. A drag cancelled tells no one, so one
    /// noted earlier counts only while the pasteboard doesn't hold
    /// something else (an effect, a file from the Finder).
    var dragged: TransitionKind? {
        guard let kind else { return nil }
        guard let text = dragURL(), let url = URL(string: text) else { return kind }
        return TransitionDragPayload(url: url)?.kind
    }

    func begin(_ kind: TransitionKind) {
        end()
        self.kind = kind
        // Every later drag from the app starts with a press.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            // Local monitors run on the main thread.
            MainActor.assumeIsolated { self?.end() }
            return event
        }
    }

    /// The drag is over `place`. Where it would land is worked out only as
    /// it gets there: finding a clip's scenes reads all of its file's scores.
    func hover(_ place: Place, layer layerID: UUID, landing: () -> TransitionLanding?) {
        guard place != self.place else { return }
        self.place = place
        let target = landing().map { Target(layerID: layerID, landing: $0) }
        if self.target != target { self.target = target }
    }

    /// The drag left a clip, or the box of the transition at its start. It
    /// may already have been taken over by what it is over now.
    func leave(_ clipID: UUID, isJoint: Bool = false) {
        guard place?.clipID == clipID, place?.isJoint == isJoint else { return }
        place = nil
        if target != nil { target = nil }
    }

    func end() {
        kind = nil
        place = nil
        if target != nil { target = nil }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

/// Where a transition dragged over a layer would play, shaded to its exact
/// frames, or a red line where it can't go: on the cut when there is no
/// footage for one, or at the clip's end when the clip takes only the other
/// kind, of sound or of pictures. A view of its own, so following the drag
/// doesn't redraw the layer's clips.
struct TransitionDropPreview: View {
    let layerID: UUID
    let frameDuration: CMTime
    let pixelsPerSecond: CGFloat
    let height: CGFloat

    var body: some View {
        if let target = TransitionDragSession.shared.target, target.layerID == layerID {
            TransitionLandingMark(landing: target.landing, frameDuration: frameDuration, pixelsPerSecond: pixelsPerSecond, height: height)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

struct TransitionLandingMark: View {
    let landing: TransitionLanding
    let frameDuration: CMTime
    let pixelsPerSecond: CGFloat
    let height: CGFloat

    var body: some View {
        switch landing {
        case .placed(let placed):
            let frames = Int((placed.range.duration.seconds / frameDuration.seconds).rounded())
            let width = max(2, placed.range.duration.seconds * pixelsPerSecond)
            Rectangle()
                .fill(Design.accent.opacity(0.4))
                .overlay { Rectangle().strokeBorder(Design.accent, lineWidth: width > 6 ? 1.5 : 1) }
                .frame(width: width, height: height)
                .overlay { label("\(frames) \(frames == 1 ? "frame" : "frames")") }
                .offset(x: placed.range.start.seconds * pixelsPerSecond)
        case .noFootage(let cut):
            limit { label("No spare frames") }
                .offset(x: cut.seconds * pixelsPerSecond - 1.5, y: -2)
        case .wrongKind(let edge, let time, let takes):
            // Over the clip, so the timeline's start doesn't cut it off.
            limit(alignment: edge == .leading ? .leading : .trailing) {
                label(takes == .sound ? "Takes audio transitions only" : "Takes video transitions only")
            }
            .offset(x: time.seconds * pixelsPerSecond - 1.5, y: -2)
        }
    }

    /// A red line, as a trim's edge out of footage is marked.
    private func limit(alignment: Alignment = .center, @ViewBuilder label: () -> some View) -> some View {
        RoundedRectangle(cornerRadius: 1, style: .continuous)
            .fill(Design.footageLimit)
            .frame(width: 3, height: height + 4)
            .overlay(alignment: alignment, content: label)
    }

    /// Readable however narrow what it is on.
    private func label(_ text: String) -> some View {
        Text(text)
            .font(Design.Typeface.micro)
            .foregroundStyle(Design.textOnColor)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(Color.black.opacity(0.7), in: RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous))
            .fixedSize()
    }
}

/// Takes what is dropped on a clip. A drop delegate rather than a
/// `dropDestination`, which doesn't say where a drag is until the drop: a
/// transition shows where it would go as it moves.
struct ClipDropDelegate: DropDelegate {
    /// Hears a drag over the clip, where it is in the clip's block, and
    /// nil once it leaves; false when the clip can't take it.
    let onHover: (CGPoint?) -> Bool
    let onDropTransition: (TransitionKind, CGPoint) -> Bool
    let onDrop: ([ClipDropPayload], CGPoint) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.url])
    }

    func dropEntered(info: DropInfo) {
        _ = onHover(info.location)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: onHover(info.location) ? .copy : .forbidden)
    }

    func dropExited(info: DropInfo) {
        _ = onHover(nil)
    }

    func performDrop(info: DropInfo) -> Bool {
        let location = info.location
        let session = TransitionDragSession.shared
        let transition = session.dragged
        _ = onHover(nil)
        session.end()
        if let transition { return onDropTransition(transition, location) }
        let providers = info.itemProviders(for: [.url])
        guard !providers.isEmpty else { return false }
        let onDrop = onDrop
        Task { @MainActor in
            var payloads: [ClipDropPayload] = []
            for provider in providers {
                if let payload = await Self.load(provider) { payloads.append(payload) }
            }
            if !payloads.isEmpty { onDrop(payloads, location) }
        }
        return true
    }

    private static func load(_ provider: NSItemProvider) async -> ClipDropPayload? {
        await withCheckedContinuation { continuation in
            _ = provider.loadTransferable(type: ClipDropPayload.self) { result in
                continuation.resume(returning: try? result.get())
            }
        }
    }
}
