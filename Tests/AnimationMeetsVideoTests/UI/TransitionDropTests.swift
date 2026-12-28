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

    /// Media from the browser or the clip bin, as their strips write it.
    init(_ media: MediaDragPayload, over window: NSWindow) {
        self.window = window
        super.init()
        let item = NSPasteboardItem()
        item.setString(media.text, forType: .string)
        draggingPasteboard.clearContents()
        draggingPasteboard.writeObjects([item])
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

    /// A row of two clips of a file meeting at 4 s, with a second to spare
    /// on each side of the cut, joined by a transition or not.
    private func rowOfTwo(
        joined: Bool, onDropScenes: @escaping ([MediaDragPayload], CMTime) -> Bool = { _, _ in false },
        onDropObjects: @escaping ([ClipDropPayload], CMTime) -> Void = { _, _ in }
    ) -> (view: some View, cut: CGFloat) {
        let spare: Int64 = 24, pixelsPerSecond: CGFloat = 50
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        func f(_ n: Int64) -> CMTime { CMTime(value: n, timescale: 24) }
        let media = MediaClip(name: "Episode", kind: .video, url: nil, duration: f(960), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
        let placed = project.importClip(media, intoTimeline: timelineID)!
        let source = ClipSource.media(project.clips[0].id)
        project.clips[0].sceneEdits.manualCuts = [f(200)]
        let first = TimelineClip(source: source, startOffset: .zero, trimStart: f(104 - spare), trimEnd: f(200 - spare))
        let second = TimelineClip(source: source, startOffset: first.endOffset, trimStart: f(200 + spare), trimEnd: f(296 + spare))
        project.timelines[0].layers[0].clips = [first, second]
        if joined {
            project.setTransition(.crossDissolve, at: .leading, of: second.id, in: timelineID, layer: placed.layerID, sceneTracks: [:])
        }
        let layer = project.timelines[0].layers[0]
        let view = LayerClipRow(
            layer: layer, name: "Video", frameRate: 24, project: project, structure: project, timelineID: timelineID,
            selection: nil, groupSelected: [], onToggleGroup: { _ in }, onSelectRange: { _ in },
            resolveGroupMove: { delta, _ in GroupMovePreview(delta: delta) }, onGroupMovePreview: { _ in },
            onMoveGroup: { _, _ in true }, onMoveLayers: { _, _ in }, onOpenTimeline: { _, _ in },
            pixelsPerSecond: pixelsPerSecond, width: 600, height: 40, showsChannels: false, visibleX: 0...600,
            onSelectClip: { _ in },
            resolveMove: { _, _, start in ClipMovePreview(start: start, layerID: nil, offsetY: 0) },
            onMoveClip: { _, _, _ in true },
            onMoveClipToNewLayer: { _, _, _ in false }, onDraggingClip: { _ in }, pushed: [:], onMovePreview: { _ in },
            onDropScenes: onDropScenes, onDropObjects: onDropObjects, onEditJoint: { _ in },
            onTrimClipStart: { _, _ in true }, onTrimClipEnd: { _, _ in true },
            onRetimeClip: { _, _, _ in true }, onLoopClip: { _, _, _ in true }, onSetIteration: { _, _ in true }, sceneTracks: { [:] }, onSetTransition: { _, _, _ in }, onRemoveTransition: { _, _ in },
            onSelectTransition: { _, _ in }, onSetTransitionCurve: { _, _, _ in }, onDetachAudio: { _ in }, tool: .arrow, snap: { $0 },
            onBlade: { _, _ in }, onSlip: { _, _ in true }, liveSnap: LiveSnapTargets(), snapTolerance: .zero,
            onSnapIndicator: { _ in }, onTrimPreview: { _, _ in }, onApplyJointEdit: { _, _ in }, onSetTransitionDuration: { _, _, _ in },
            onAddEffect: { _, _ in }, onApplyPreset: { _, _ in }, onPasteEffects: { _ in }, onClipboard: { _, _ in },
            onCopyClip: { _, _, _, _ in }, onDropFiles: { _, _ in }, onDropGenerator: { _, _ in }, onSetPassThrough: { _, _ in },
            showsVolumeLines: false, onEditTime: { _, _ in }, onEditClip: { _, _ in }, onSetReach: { _, _ in },
            onAttachToMusic: { _, _ in }, onMotionDesign: { _ in }, onMaskDesign: { _ in }, onConformTimeline: { _ in }
        )
        return (view, 4 * pixelsPerSecond)
    }

    /// The frontmost view under a point that takes drops, as AppKit picks.
    private static func dropView(at point: NSPoint, in view: NSView) -> NSView? {
        for sub in view.subviews.reversed() { if let found = dropView(at: point, in: sub) { return found } }
        guard !view.registeredDraggedTypes.isEmpty else { return nil }
        return view.bounds.contains(view.convert(point, from: nil)) ? view : nil
    }

    /// Every kind dragged across a cut shows something all the way: where
    /// it would go, or for one the clips don't take, that they don't.
    @Test(arguments: [false, true]) func everyKindShowsWhatItWouldDoAtACut(joined: Bool) throws {
        let session = TransitionDragSession.shared
        let dragURL = session.dragURL
        defer {
            session.end()
            session.dragURL = dragURL
        }
        let (view, cut) = rowOfTwo(joined: joined)
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(x: 0, y: 0, width: 600, height: 40)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        for kind in TransitionKind.allCases {
            let url = TransitionDragPayload(kind: kind).url
            session.dragURL = { url.absoluteString }
            session.begin(kind)
            let drag = FakeDrag(url, over: window)
            var over: NSView?
            for x in stride(from: cut - 60, through: cut + 60, by: 10) {
                drag.draggingLocation = NSPoint(x: x, y: 20)
                let under = Self.dropView(at: drag.draggingLocation, in: host)
                if under !== over {
                    _ = under?.draggingEntered(drag)
                    over?.draggingExited(drag)
                    over = under
                }
                _ = under?.draggingUpdated(drag)
                switch session.target?.landing {
                case .placed: #expect(!kind.isAudio, "\(kind) at \(x)")
                case .wrongKind(_, _, let takes): #expect(kind.isAudio && takes == .picture, "\(kind) at \(x)")
                default: Issue.record("\(kind) shows nothing at \(x)")
                }
            }
            over?.draggingExited(drag)
            #expect(session.target == nil)
            session.end()
        }
    }

    @MainActor private final class Objects {
        var shapes: [ShapeDragPayload] = []
        var seconds: Double?
    }

    /// Drops a shape on `view` at a point, on whatever AppKit would.
    private func dropShape(_ shape: ShapeDragPayload, on view: some View, size: CGSize, at point: NSPoint) throws {
        let session = TransitionDragSession.shared
        let dragURL = session.dragURL
        session.dragURL = { shape.url.absoluteString }
        defer { session.dragURL = dragURL }
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let drag = FakeDrag(shape.url, over: window)
        drag.draggingLocation = point
        let target = try #require(Self.dropView(at: point, in: host))
        _ = target.draggingEntered(drag)
        let operation = target.draggingUpdated(drag)
        #expect(operation == .copy)
        _ = target.prepareForDragOperation(drag)
        let taken = target.performDragOperation(drag)
        #expect(taken)
    }

    /// The row's own target took media alone, and kept shapes from the
    /// area's behind it.
    @Test func aShapeLandsOnALayersEmptyPart() async throws {
        let heard = Objects(), shape = ShapeDragPayload(timelineID: UUID(), clipID: UUID())
        let (view, _) = rowOfTwo(joined: false, onDropObjects: { payloads, time in
            heard.shapes = payloads.compactMap(\.shape)
            heard.seconds = time.seconds
        })
        try dropShape(shape, on: view, size: CGSize(width: 600, height: 40), at: NSPoint(x: 500, y: 20))
        try await waitUntil("the shape to land") { !heard.shapes.isEmpty }
        #expect(heard.shapes == [shape])
        #expect(heard.seconds == 10)
    }

    @Test func aShapeLandsUnderTheLayers() async throws {
        let heard = Objects(), shape = ShapeDragPayload(timelineID: UUID(), clipID: UUID())
        let view = NewLayerDropRow(height: 80, kind: .video, edge: LayerEdgeModel(), onDrop: { _, _ in false }) { payloads, x in
            heard.shapes = payloads.compactMap(\.shape)
            heard.seconds = Double(x)
            return true
        }
        try dropShape(shape, on: view, size: CGSize(width: 600, height: 80), at: NSPoint(x: 120, y: 40))
        try await waitUntil("the shape to land") { !heard.shapes.isEmpty }
        #expect(heard.shapes == [shape])
        #expect(heard.seconds == 120)
    }

    @MainActor private final class Media {
        var pieces: [MediaPiece] = []
        var binClipIDs: [UUID] = []
        var seconds: Double?
    }

    /// Drops media on `view` at a point, on whatever AppKit would.
    private func dropMedia(_ media: MediaDragPayload, on view: some View, size: CGSize, at point: NSPoint) throws {
        let session = MediaDragSession.shared
        let dragText = session.dragText
        session.dragText = { media.text }
        session.begin(media.pieces, isFromBin: !media.binClipIDs.isEmpty)
        defer {
            session.end()
            session.dragText = dragText
        }
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let drag = FakeDrag(media, over: window)
        drag.draggingLocation = point
        let target = try #require(Self.dropView(at: point, in: host))
        _ = target.draggingEntered(drag)
        let operation = target.draggingUpdated(drag)
        #expect(operation == .copy)
        _ = target.prepareForDragOperation(drag)
        let taken = target.performDragOperation(drag)
        #expect(taken)
    }

    private static func media(fromBin: Bool) -> MediaDragPayload {
        let piece = MediaPiece(assetID: UUID(), start: .zero, end: CMTime(value: 2, timescale: 1))
        return MediaDragPayload(pieces: [piece], binClipIDs: fromBin ? [UUID()] : [])
    }

    /// The targets that take shapes, as URLs, still take media, as text.
    @Test(arguments: [false, true]) func mediaLandsOnALayersEmptyPart(fromBin: Bool) async throws {
        let heard = Media(), media = Self.media(fromBin: fromBin)
        let (view, _) = rowOfTwo(joined: false, onDropScenes: { payloads, time in
            heard.pieces = payloads.flatMap(\.pieces)
            heard.binClipIDs = payloads.flatMap(\.binClipIDs)
            heard.seconds = time.seconds
            return true
        })
        try dropMedia(media, on: view, size: CGSize(width: 600, height: 40), at: NSPoint(x: 500, y: 20))
        try await waitUntil("the media to land") { !heard.pieces.isEmpty }
        #expect(heard.pieces == media.pieces)
        #expect(heard.binClipIDs == media.binClipIDs)
        #expect(heard.seconds == 10)
    }

    @Test(arguments: [false, true]) func mediaLandsUnderTheLayers(fromBin: Bool) async throws {
        let heard = Media(), media = Self.media(fromBin: fromBin)
        let view = NewLayerDropRow(height: 80, kind: .video, edge: LayerEdgeModel(), onDrop: { payloads, x in
            heard.pieces = payloads.flatMap(\.pieces)
            heard.binClipIDs = payloads.flatMap(\.binClipIDs)
            heard.seconds = Double(x)
            return true
        }, onDropObjects: { _, _ in false })
        try dropMedia(media, on: view, size: CGSize(width: 600, height: 80), at: NSPoint(x: 120, y: 40))
        try await waitUntil("the media to land") { !heard.pieces.isEmpty }
        #expect(heard.pieces == media.pieces)
        #expect(heard.binClipIDs == media.binClipIDs)
        #expect(heard.seconds == 120)
    }
}
