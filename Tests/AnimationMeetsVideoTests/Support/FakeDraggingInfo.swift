import AppKit

/// A drag as a drop target sees it, carrying `pasteboard`, for handing to
/// a view's `NSDraggingDestination` methods: a real drag can't be made from
/// a test, since its session takes over the mouse.
nonisolated final class FakeDraggingInfo: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    nonisolated(unsafe) let draggingDestinationWindow: NSWindow?
    let draggingLocation: NSPoint

    /// A drag carrying `string` as `type`, at `location` in `window`.
    init(_ string: String, type: NSPasteboard.PasteboardType, in window: NSWindow?, at location: NSPoint = .zero) {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("amv-fake-drag-\(UUID().uuidString)"))
        pasteboard.clearContents()
        pasteboard.setString(string, forType: type)
        draggingPasteboard = pasteboard
        draggingDestinationWindow = window
        draggingLocation = location
    }

    deinit { draggingPasteboard.releaseGlobally() }

    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    func enumerateDraggingItems(
        options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes classArray: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
        using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}
