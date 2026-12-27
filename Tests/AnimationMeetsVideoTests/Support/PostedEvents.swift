import AppKit
import ObjectiveC

/// Keeps events off the app's queue while tests send their own, and says in
/// the log what tried to post one. With no `NSApp.run`, nothing takes an
/// event from the queue: its wake-up stops the main run loop Swift Testing
/// runs on, and the process ends with status 0 and no summary (F2 in
/// docs/code-review-notes.md). In the app the queue is read, so what posts
/// one there does nothing wrong.
@MainActor
enum PostedEvents {
    private static var isInstalled = false

    static func keepOut() {
        guard !isInstalled else { return }
        isInstalled = true
        let selector = NSSelectorFromString("postEvent:atStart:")
        let drop: @convention(block) @Sendable (AnyObject, NSEvent?, Bool) -> Void = { _, event, _ in
            print("PostedEvents: kept out \(event.map { "\($0.type)" } ?? "an event"), posted by\n" + Thread.callStackSymbols.dropFirst().prefix(24).joined(separator: "\n"))
        }
        for type in [NSApplication.self, NSWindow.self] as [AnyClass] {
            guard let method = class_getInstanceMethod(type, selector) else { continue }
            method_setImplementation(method, imp_implementationWithBlock(drop))
        }
    }
}
