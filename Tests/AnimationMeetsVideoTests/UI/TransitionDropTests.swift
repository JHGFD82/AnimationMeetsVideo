import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// A drag as AppKit tells a view of it, with its own pasteboard.
@MainActor
private final class FakeDrag: NSObject, @preconcurrency NSDraggingInfo {
    let draggingPasteboard = NSPasteboard.withUniqueName()
    var draggingLocation = NSPoint.zero
    weak var window: NSWindow?

    init(_ url: URL, over window: NSWindow) {
        self.window = window
        super.init()
        draggingPasteboard.clearContents()
        draggingPasteboard.writeObjects([url as NSURL])
    }

    var draggingDestinationWindow: NSWindow? { window }
    var draggingSourceOperationMask: NSDragOperation { .every }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    /// SwiftUI asks AppKit's own drags for this.
    @objc(_lastDragDestinationOperation) var lastDestinationOperation: UInt { NSDragOperation.copy.rawValue }
    func enumerateDraggingItems(
        options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {
        // As AppKit does, an item for each thing on the pasteboard.
        for (index, item) in (draggingPasteboard.pasteboardItems ?? []).enumerated() {
            var stop: ObjCBool = false
            block(NSDraggingItem(pasteboardWriter: item), index, &stop)
            if stop.boolValue { return }
        }
    }
}

@MainActor
@Suite(.serialized) struct TransitionDropTests {
    private final class Heard {
        var hovers: [TransitionEdge?] = []
        var set: TransitionEdge?
        var effect: EffectKind?
        var files: [URL] = []
    }

    /// A four-second clip at 50 points a second in a window, drag and all.
    private func block(_ heard: Heard, canPlace: Bool = true) throws -> (window: NSWindow, target: NSView) {
        let clip = TimelineClip(source: .adjustment, startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 4, timescale: 1))
        var model = ClipBlockModel.sample(clip)
        model.transitionsTaken = .picture
        var handlers = ClipBlockHandlers.inert()
        handlers.onHoverTransition = { _, edge in
            heard.hovers.append(edge)
            return canPlace
        }
        handlers.onSetTransition = { heard.set = $1 }
        handlers.onAddEffect = { heard.effect = $0 }
        handlers.onDropFiles = { files, _ in heard.files = files }
        let box = LiveClipHandlerStore().box(for: clip.id, holding: handlers)
        let host = NSHostingView(rootView: ClipBlockView(model: model, handlers: box).frame(width: 300, height: 40, alignment: .topLeading))
        host.frame = CGRect(x: 0, y: 0, width: 300, height: 40)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        return (window, try #require(Self.dropTarget(in: host)))
    }

    /// The view SwiftUI takes drops with.
    private static func dropTarget(in view: NSView) -> NSView? {
        if !view.registeredDraggedTypes.isEmpty { return view }
        return view.subviews.lazy.compactMap(dropTarget).first
    }

    /// The end nearer the pointer is asked about as the drag moves, and
    /// gets the transition on release.
    @Test func aTransitionShowsWhereItGoesBeforeTheDrop() throws {
        let heard = Heard()
        let (window, target) = try block(heard)
        let payload = TransitionDragPayload(kind: .crossDissolve)
        let session = TransitionDragSession.shared
        let dragURL = session.dragURL
        session.dragURL = { payload.url.absoluteString }
        session.begin(.crossDissolve)
        defer {
            session.end()
            session.dragURL = dragURL
        }
        let drag = FakeDrag(payload.url, over: window)
        drag.draggingLocation = NSPoint(x: 20, y: 20)
        _ = target.draggingEntered(drag)
        _ = target.draggingUpdated(drag)
        #expect(heard.hovers.last == .some(.leading))
        drag.draggingLocation = NSPoint(x: 180, y: 20)
        let operation = target.draggingUpdated(drag)
        #expect(operation == .copy)
        #expect(heard.hovers.last == .some(.trailing))
        #expect(heard.set == nil)
        _ = target.prepareForDragOperation(drag)
        let taken = target.performDragOperation(drag)
        #expect(taken)
        #expect(heard.set == .trailing)
    }

    @Test func aTransitionThatCantGoThereIsRefused() throws {
        let heard = Heard()
        let (window, target) = try block(heard, canPlace: false)
        let payload = TransitionDragPayload(kind: .crossDissolve)
        let session = TransitionDragSession.shared
        let dragURL = session.dragURL
        session.dragURL = { payload.url.absoluteString }
        session.begin(.crossDissolve)
        defer {
            session.end()
            session.dragURL = dragURL
        }
        let drag = FakeDrag(payload.url, over: window)
        drag.draggingLocation = NSPoint(x: 20, y: 20)
        _ = target.draggingEntered(drag)
        let operation = target.draggingUpdated(drag)
        #expect(operation == [])
        target.draggingExited(drag)
        #expect(heard.hovers.last == .some(nil))
        #expect(heard.set == nil)
    }

    /// Effects and files still land on the clip.
    @Test func otherDropsAreTaken() async throws {
        let heard = Heard()
        let (window, target) = try block(heard)
        let effect = EffectKind.transform
        let effectURL = try #require(URL(string: "amv-effect:\(effect.rawValue)"))
        let file = URL(fileURLWithPath: "/tmp/a.mov")
        for url in [effectURL, file] {
            let drag = FakeDrag(url, over: window)
            drag.draggingLocation = NSPoint(x: 20, y: 20)
            _ = target.draggingEntered(drag)
            let operation = target.draggingUpdated(drag)
            #expect(operation == .copy)
            _ = target.prepareForDragOperation(drag)
            let taken = target.performDragOperation(drag)
            #expect(taken)
        }
        try await waitUntil("the drops") { heard.effect != nil && !heard.files.isEmpty }
        #expect(heard.effect == effect)
        #expect(heard.files.map(\.path) == [file.path])
    }

    /// A cancelled transition drag doesn't stand for a later one of
    /// something else.
    @Test func anotherDragIsntTakenForTheLastTransition() {
        let session = TransitionDragSession()
        session.begin(.wipe)
        defer { session.end() }
        session.dragURL = { "file:///tmp/a.mov" }
        #expect(session.dragged == nil)
        session.dragURL = { nil }
        #expect(session.dragged == .wipe)
    }

    /// Going from a clip onto the joint over it, the clip is left last.
    @Test func leavingAClipKeepsWhatTheDragIsOverNow() {
        let session = TransitionDragSession()
        let clip = UUID(), layer = UUID()
        session.hover(.init(clipID: clip, edge: .leading), layer: layer) { .noFootage(cut: .zero) }
        session.hover(.init(clipID: clip, edge: .leading, isJoint: true), layer: layer) { .noFootage(cut: .zero) }
        session.leave(clip)
        #expect(session.target != nil)
        session.leave(clip, isJoint: true)
        #expect(session.target == nil)
    }
}
