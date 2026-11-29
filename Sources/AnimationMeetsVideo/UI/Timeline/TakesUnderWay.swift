import AppKit
import Foundation

/// Takes recording now, in any timeline of any project, so that closing a
/// window or a project, or quitting, can ask first and keep them. A take
/// records into the temporary folder until Stop moves it into the project,
/// and nothing on those paths knew of it: a take under way was left there,
/// unplaced and unmentioned (code-review-notes.md, F133).
@MainActor
enum TakesUnderWay {
    /// One take: where it is recorded, and how to stop it and keep it.
    final class Take {
        let id = UUID()
        /// The window of the timeline it was started from.
        weak var window: NSWindow?
        /// The package of its project; nil for a project not saved yet.
        let packageURL: URL?
        /// Stops the take and returns once it is on its timeline, or kept
        /// beside it when that fails.
        let stopAndKeep: @MainActor () async -> Void

        init(window: NSWindow?, packageURL: URL?, stopAndKeep: @escaping @MainActor () async -> Void) {
            self.window = window
            self.packageURL = packageURL
            self.stopAndKeep = stopAndKeep
        }
    }

    private static var takes: [Take] = []

    /// Notes a take that has started; `ended` takes it off.
    @discardableResult
    static func began(window: NSWindow?, packageURL: URL?, stopAndKeep: @escaping @MainActor () async -> Void) -> Take {
        let take = Take(window: window, packageURL: packageURL, stopAndKeep: stopAndKeep)
        takes.append(take)
        return take
    }

    static func ended(_ take: Take) {
        takes.removeAll { $0 === take }
    }

    /// Every take under way.
    static var anywhere: [Take] { takes }

    /// The takes recording in `window`, or in the project at `packageURL`.
    static func recording(in window: NSWindow? = nil, packageURL: URL? = nil) -> [Take] {
        takes.filter { take in
            (window != nil && take.window === window)
                || (packageURL != nil && take.packageURL.map { samePackage($0, packageURL!) } == true)
        }
    }

    private static func samePackage(_ a: URL, _ b: URL) -> Bool {
        a.standardizedFileURL.resolvingSymlinksInPath().path == b.standardizedFileURL.resolvingSymlinksInPath().path
    }

    /// Asks whether `reason` ("Closing the project") may stop `takes` and
    /// keep them; true when there are none or the person agrees. Stops
    /// nothing: the caller does (`stopAndKeep`) once nothing else can keep
    /// the window or the app open.
    static func confirmStopping(
        _ takes: [Take], because reason: String,
        ask: ([Take], String) -> Bool = { askToStop($0, because: $1) }
    ) -> Bool {
        takes.isEmpty || ask(takes, reason)
    }

    /// Stops `takes` and returns once each is kept.
    static func stopAndKeep(_ takes: [Take]) async {
        for take in takes { await take.stopAndKeep() }
    }

    /// The question `askToStop` asks.
    static func stopText(count: Int, because reason: String) -> (message: String, information: String) {
        let message = count == 1 ? "A take is recording" : "\(count) takes are recording"
        let what = count == 1 ? "the take, and it is put on its timeline" : "the takes, and each is put on its timeline"
        return (message, "\(reason) stops \(what) as Stop would.")
    }

    /// Asks whether to stop `takes`; true on Stop and Keep. Return keeps
    /// recording.
    static func askToStop(_ takes: [Take], because reason: String) -> Bool {
        let text = stopText(count: takes.count, because: reason)
        let alert = NSAlert()
        alert.messageText = text.message
        alert.informativeText = text.information
        alert.addButton(withTitle: "Keep Recording")
        alert.addButton(withTitle: takes.count == 1 ? "Stop and Keep Take" : "Stop and Keep Takes")
        return alert.runModal() == .alertSecondButtonReturn
    }
}

/// A window held weakly, for a view to know the window it is in without
/// keeping it.
@MainActor
final class WeakWindow {
    weak var window: NSWindow?
}
