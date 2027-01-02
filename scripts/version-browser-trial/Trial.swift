// A throwaway app that asks macOS what docs/time-machine.md, step 0, has
// to know: whether the system's version browser works for a document made
// by hand in a SwiftUI app, and whether it shows copies from Time Machine.
// None of the app's code is in it. Build and run it with
// scripts/version-browser-trial/run.sh, which says how to use it.
//
// It works only on a small made-up project in "~/Version Browser Trial",
// laid out as the app's own are: a package holding a project.json, which
// alone is the document. Everything AppKit asks of the document is
// written to report.txt there, under the question it answers.
import AppKit
import SwiftUI

// MARK: - The made-up project

/// What a project.json of the trial holds.
struct Edit: Codable, Equatable {
    enum Kept: String, Codable {
        /// Never given to the version store: seen in the browser, it came
        /// from Time Machine.
        case backupOnly
        case version
    }

    var label: String
    var kept: Kept
    var timelines: [String: [String]]

    static let first = Edit(
        label: "Backup only", kept: .backupOnly,
        timelines: ["Main": ["Old opening", "Old chase"], "Intro": ["Old title"]]
    )

    static func read(_ url: URL) throws -> Edit { try JSONDecoder().decode(Edit.self, from: Data(contentsOf: url)) }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}

/// A package with a project.json, as the app lays one out.
enum Package {
    static let fileType = "public.json"

    static func file(in package: URL) -> URL { package.appending(path: "project.json") }

    static func make(_ package: URL, holding edit: Edit) throws {
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        var package = package
        var values = URLResourceValues()
        values.isPackage = true
        try package.setResourceValues(values)
        try save(edit, in: package)
    }

    /// As the app saves: a new file put in the old one's place.
    static func save(_ edit: Edit, in package: URL) throws {
        try edit.encoded().write(to: file(in: package), options: .atomic)
    }

    /// As FileManager replaces one, which carries its metadata over.
    static func saveReplacing(_ edit: Edit, in package: URL) throws {
        let new = package.appending(path: ".project.new")
        try edit.encoded().write(to: new)
        _ = try FileManager.default.replaceItemAt(file(in: package), withItemAt: new)
    }
}

enum VersionStore {
    /// Adds `contents`, or the file as it is, to the versions of `file`.
    @discardableResult
    static func keep(_ file: URL, contents: URL? = nil) throws -> NSFileVersion {
        var outcome: Result<NSFileVersion, any Error>?
        var refusal: NSError?
        NSFileCoordinator().coordinate(writingItemAt: file, options: [], error: &refusal) { url in
            outcome = Result { try NSFileVersion.addOfItem(at: url, withContentsOf: contents ?? url, options: []) }
        }
        if let refusal { throw refusal }
        guard let outcome else { throw CocoaError(.fileWriteUnknown) }
        return try outcome.get()
    }

    static func count(_ file: URL) -> Int { NSFileVersion.otherVersionsOfItem(at: file)?.count ?? 0 }
}

// MARK: - The report

/// What was seen, by question, and a log of all that was called. Written
/// out at every line, so a hang or a crash loses nothing.
final class Report: ObservableObject, @unchecked Sendable {
    static let shared = Report()

    static let questions = [
        "Does the browser show copies from Time Machine?",
        "Does it open for a document made by hand in a SwiftUI app?",
        "Do versions survive the app's saves, and a rename?",
        "What does Restore call, and who writes the file?",
        "Which documents and windows are made, and how big?",
        "Do Copy, Paste and Undo reach the windows?",
    ]

    /// For the window; the text so far.
    @Published private(set) var text = ""
    private let lock = NSLock()
    private var facts = [[String]](repeating: [], count: questions.count)
    private var log: [String] = []
    private var destination: URL?
    private let started = Date()

    func write(to url: URL) { lock.withLock { destination = url } }

    /// An answer, or part of one, to question `number`, from 1. Said once.
    func fact(_ number: Int, _ text: String) {
        let isNew = lock.withLock {
            guard !facts[number - 1].contains(text) else { return false }
            facts[number - 1].append(text)
            return true
        }
        if isNew { line("[\(number)] \(text)") }
    }

    func line(_ text: String) {
        // Paths without the person's name, as the report is to be sent on.
        let text = text.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        let at = String(format: "%8.2f", Date().timeIntervalSince(started))
        print(at, text)
        let (whole, url): (String, URL?) = lock.withLock {
            log.append("\(at)  \(text)")
            return (composed, destination)
        }
        if let url { try? whole.write(to: url, atomically: true, encoding: .utf8) }
        DispatchQueue.main.async { self.text = whole }
    }

    private var composed: String {
        var lines = ["Version browser trial, macOS \(ProcessInfo.processInfo.operatingSystemVersionString)", ""]
        for (index, question) in Self.questions.enumerated() {
            lines.append("\(index + 1). \(question)")
            let found = facts[index].map { "   - " + $0.replacingOccurrences(of: NSHomeDirectory(), with: "~") }
            lines += found.isEmpty ? ["   - (not tried yet)"] : found
        }
        return (lines + ["", "Log", ""] + log).joined(separator: "\n") + "\n"
    }
}

func note(_ text: String) { Report.shared.line(text) }
func fact(_ number: Int, _ text: String) { Report.shared.fact(number, text) }

// MARK: - The session, which owns the project and every write

@MainActor
final class Session: ObservableObject {
    static let shared = Session()

    @Published private(set) var edit = Edit.first
    @Published private(set) var isReady = false
    private(set) var package = URL(fileURLWithPath: "/")
    let undoManager = UndoManager()
    weak var editorWindow: NSWindow?
    /// Clips copied, which both sides of the browser share.
    var clipboard: [String] = []

    private var document: TrialDocument?
    private var borrowedWindow: TrialWindowController?
    var file: URL { Package.file(in: package) }
    var isBrowsing: Bool { document != nil }

    func open(in folder: URL, fresh: Bool = false) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        Report.shared.write(to: folder.appending(path: "report.txt"))
        package = folder.appending(path: "Trial.amv", directoryHint: .isDirectory)
        if fresh || !FileManager.default.fileExists(atPath: file.path) {
            try Package.make(package, holding: .first)
            note("Made \(package.path), holding \u{201C}\(Edit.first.label)\u{201D}, which isn\u{2019}t kept as a version.")
        }
        edit = try Edit.read(file)
        isReady = true
        note("Opened, holding \u{201C}\(edit.label)\u{201D}, with \(VersionStore.count(file)) versions kept.")
    }

    /// Writes an edit, as one step that undoes.
    func change(to new: Edit, named name: String) {
        let old = edit
        undoManager.registerUndo(withTarget: self) { session in
            MainActor.assumeIsolated {
                note("Undo or redo of \u{201C}\(name)\u{201D} ran.")
                session.change(to: old, named: name)
            }
        }
        undoManager.setActionName(name)
        edit = new
        do { try Package.save(new, in: package) } catch { note("Saving failed: \(error)") }
    }

    /// Three edits, each saved and kept as a version, over the first, which
    /// is then only where Time Machine put it.
    func keepVersions() {
        for number in 1...3 {
            let new = Edit(
                label: "Kept version \(number)", kept: .version,
                timelines: ["Main": (1...(number + 1)).map { "Shot \(number).\($0)" }, "Intro": ["Title \(number)"]]
            )
            change(to: new, named: "Edit \(number)")
            do {
                let version = try VersionStore.keep(file)
                note("Kept \u{201C}\(new.label)\u{201D}; discardable by the system: \(version.isDiscardable).")
            } catch {
                fact(3, "A version couldn\u{2019}t be kept: \(error.localizedDescription)")
            }
        }
        var now = edit
        now.label = "Now"
        now.timelines["Main"]?.append("Newest shot")
        change(to: now, named: "Newest edit")
        note("\(VersionStore.count(file)) versions kept.")
    }

    // MARK: Browsing

    /// Opens the browser on a document that exists only meanwhile: in a
    /// window of its own over the editor's, or in the editor's own.
    func browse(inOwnWindow: Bool) {
        guard document == nil else { return note("Still browsing.") }
        note("Browsing, in \(inOwnWindow ? "the editor\u{2019}s own window" : "a window over it").")
        let document = TrialDocument()
        document.isCurrent = true
        document.fileURL = file
        document.fileType = Package.fileType
        document.fileModificationDate = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        document.hasUndoManager = true
        document.undoManager = undoManager
        self.document = document
        NSDocumentController.shared.addDocument(document)
        if inOwnWindow, let editorWindow {
            let controller = TrialWindowController(window: editorWindow)
            borrowedWindow = controller
            document.addWindowController(controller)
        } else {
            document.makeWindowControllers()
            document.showWindows()
        }
        let item = NSMenuItem(title: "", action: #selector(NSDocument.browseVersions(_:)), keyEquivalent: "")
        note("AppKit would enable Browse All Versions: \(document.validateUserInterfaceItem(item)).")
        document.browseVersions(nil)
        note("browseVersions returned; browsing: \(document.isBrowsingVersions).")
        Task {
            try? await Task.sleep(for: .seconds(15))
            guard self.document === document, !document.isBrowsingVersions, !document.hasEntered else { return }
            fact(2, "NO: 15 seconds after browseVersions, in \(inOwnWindow ? "the editor\u{2019}s own window" : "a window over it"), nothing had opened.")
            self.finishBrowsing()
        }
    }

    func entered() {
        guard let document else { return }
        document.hasEntered = true
        fact(2, "YES: it opened in \(borrowedWindow == nil ? "a window over the editor\u{2019}s" : "the editor\u{2019}s own window, made by SwiftUI").")
    }

    /// The browser closed: the document and its window go.
    func finishBrowsing() {
        guard let document else { return }
        self.document = nil
        if let borrowedWindow {
            document.removeWindowController(borrowedWindow)
            borrowedWindow.window = nil
            self.borrowedWindow = nil
        }
        document.close()
        if !TrialDocument.sawBackup {
            fact(1, "Not among the past versions looked at so far: \(TrialDocument.labelsRead.sorted().joined(separator: ", ")).")
        }
        fact(5, "At most \(TrialDocument.mostAtOnce) documents at once.")
        note("Closed. On disk: \u{201C}\(onDisk)\u{201D}; here: \u{201C}\(edit.label)\u{201D}; editor window still there: \(editorWindow?.isVisible ?? false).")
    }

    func stopBrowsing() async { await document?.stopBrowsingVersions() }

    /// What Restore does in the plan: the session takes the version, as one
    /// undo step, and writes the file itself.
    func restore(_ version: Edit) {
        change(to: version, named: "Restore Version")
    }

    var onDisk: String { (try? Edit.read(file).label) ?? "unreadable" }

    // MARK: What needs no browser

    /// Question 3, on a package of its own.
    func check() {
        let folder = package.deletingLastPathComponent()
        let package = folder.appending(path: "Checks \(UUID().uuidString.prefix(4)).amv", directoryHint: .isDirectory)
        let renamed = folder.appending(path: "Renamed \(UUID().uuidString.prefix(4)).amv", directoryHint: .isDirectory)
        defer {
            for url in [package, renamed] where FileManager.default.fileExists(atPath: url.path) {
                try? NSFileVersion.removeOtherVersionsOfItem(at: Package.file(in: url))
                try? FileManager.default.removeItem(at: url)
            }
        }
        do {
            let file = Package.file(in: package)
            try Package.make(package, holding: .first)
            try VersionStore.keep(file)
            let kept = VersionStore.count(file)
            fact(3, "\(kept == 1 ? "YES" : "NO"): a version of a project.json inside a package can be kept (\(kept) of 1).")

            var edit = Edit.first
            edit.label = "Saved over"
            try Package.save(edit, in: package)
            fact(3, "\(VersionStore.count(file) == 1 ? "YES" : "NO"): it survives the app\u{2019}s atomic save.")
            edit.label = "Replaced"
            try Package.saveReplacing(edit, in: package)
            fact(3, "\(VersionStore.count(file) == 1 ? "YES" : "NO"): it survives FileManager.replaceItemAt.")

            // A copy from a backup, for the plan's way round a no to
            // question 1, has to keep its own date.
            let old = folder.appending(path: "old-\(UUID().uuidString.prefix(4)).json")
            defer { try? FileManager.default.removeItem(at: old) }
            let date = Date(timeIntervalSinceNow: -30 * 24 * 3600)
            try Edit.first.encoded().write(to: old)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: old.path)
            let version = try VersionStore.keep(file, contents: old)
            let keepsDate = version.modificationDate.map { abs($0.timeIntervalSince(date)) < 2 } ?? false
            fact(3, "\(keepsDate ? "YES" : "NO"): a month-old file added as a version keeps its date.")

            let before = VersionStore.count(file)
            try FileManager.default.moveItem(at: package, to: renamed)
            let after = VersionStore.count(Package.file(in: renamed))
            fact(3, "\(before == after ? "YES" : "NO"): versions follow the package when it is renamed (\(after) of \(before)).")
        } catch {
            fact(3, "The checks stopped: \(error)")
        }
    }

    /// Looks for the trial's file in the backups themselves, without the
    /// browser, and adds what it finds as versions: the plan's way round a
    /// no to question 1.
    func lookInBackups() async {
        let listing = await Tool.run("/usr/bin/tmutil", ["listbackups", "-m"])
        note("tmutil listbackups -m (status \(listing.status)):\n\(listing.output.prefix(600))")
        let paths = listing.output.split(separator: "\n").map(String.init).filter { $0.hasPrefix("/") }
        var found = 0
        for backup in paths.suffix(5) {
            do {
                for volume in try FileManager.default.contentsOfDirectory(atPath: backup) {
                    let copy = URL(fileURLWithPath: backup).appending(path: volume).appending(path: file.path)
                    guard FileManager.default.fileExists(atPath: copy.path) else { continue }
                    let label = try Edit.read(copy).label
                    let version = try VersionStore.keep(file, contents: copy)
                    found += 1
                    fact(1, "Without the browser: \u{201C}\(label)\u{201D} was read from a backup and kept as a version dated \(version.modificationDate.map { $0.formatted() } ?? "nothing").")
                }
            } catch {
                fact(1, "Without the browser: a backup couldn\u{2019}t be read: \(error.localizedDescription)")
            }
        }
        if found == 0 { fact(1, "Without the browser: no copy of the trial was found in \(paths.count) mounted backups.") }
    }

    func makeLocalSnapshot() async {
        let made = await Tool.run("/usr/bin/tmutil", ["localsnapshot"])
        note("tmutil localsnapshot (status \(made.status)): \(made.output)")
    }
}

enum Tool {
    static func run(_ path: String, _ arguments: [String]) async -> (status: Int32, output: String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let process = Process(), pipe = Pipe()
                process.executableURL = URL(fileURLWithPath: path)
                process.arguments = arguments
                process.standardOutput = pipe
                process.standardError = pipe
                do { try process.run() } catch {
                    return continuation.resume(returning: (-1, "\(error)"))
                }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                continuation.resume(returning: (process.terminationStatus, String(decoding: data, as: UTF8.self)))
            }
        }
    }
}

// MARK: - The document

/// The app's Info.plist names no document class, as the app's own doesn't,
/// so this says which it is, and whether AppKit asks.
final class TrialDocumentController: NSDocumentController {
    override func documentClass(forType typeName: String) -> AnyClass? {
        fact(5, "AppKit asks the document controller which class a past version is (\(typeName)).")
        return TrialDocument.self
    }
}

final class TrialDocument: NSDocument {
    private static let alive = NSHashTable<TrialDocument>.weakObjects()
    private(set) static var mostAtOnce = 0
    private(set) static var labelsRead: Set<String> = []
    private(set) static var sawBackup = false

    /// The project as it is now, rather than a past version of it.
    var isCurrent = false
    var hasEntered = false
    /// What a past version holds.
    nonisolated(unsafe) private(set) var edit: Edit?

    override init() {
        super.init()
        Self.alive.add(self)
        Self.mostAtOnce = max(Self.mostAtOnce, Self.alive.allObjects.count)
    }

    override class var autosavesInPlace: Bool { true }
    override class var readableTypes: [String] { [Package.fileType] }
    override class var writableTypes: [String] { [Package.fileType] }
    override class func isNativeType(_ type: String) -> Bool { type == Package.fileType }

    nonisolated override func read(from url: URL, ofType typeName: String) throws {
        let edit = try Edit.read(url)
        self.edit = edit
        let isMain = Thread.isMainThread
        note("read \u{201C}\(edit.label)\u{201D} from \(url.path)\(isMain ? "" : ", off the main thread")")
        DispatchQueue.main.async {
            Self.labelsRead.insert(edit.label)
            if edit.kept == .backupOnly {
                Self.sawBackup = true
                fact(1, "YES: \u{201C}\(edit.label)\u{201D}, which the app never kept, was opened from \(url.path).")
            }
        }
    }

    nonisolated override func write(to url: URL, ofType typeName: String) throws {
        fact(4, "write(to:) was called, for \(url.path).")
        let edit = self.edit
        if let edit { return try edit.encoded().write(to: url) }
        guard Thread.isMainThread else { throw CocoaError(.fileWriteUnknown) }
        try MainActor.assumeIsolated { try Session.shared.edit.encoded() }.write(to: url)
    }

    override func revert(toContentsOf url: URL, ofType typeName: String) throws {
        guard isCurrent else {
            note("revert was asked of a past version.")
            return try super.revert(toContentsOf: url, ofType: typeName)
        }
        let version = try Edit.read(url)
        fact(4, "Restore calls revert(toContentsOf:) on the document made by hand, with \(url == fileURL ? "project.json itself" : "the version\u{2019}s file").")
        fact(4, Session.shared.onDisk == version.label && Session.shared.edit.label != version.label
            ? "AppKit has written project.json by then."
            : "project.json is still as it was by then.")
        note("revert(toContentsOf: \(url.path)), to \u{201C}\(version.label)\u{201D}; on disk \u{201C}\(Session.shared.onDisk)\u{201D}.")
        Session.shared.restore(version)
        fileModificationDate = (try? FileManager.default.attributesOfItem(atPath: Session.shared.file.path))?[.modificationDate] as? Date
    }

    override func duplicate() throws -> NSDocument {
        fact(4, "duplicate() was called, on \(isCurrent ? "the document made by hand" : "a past version").")
        return try super.duplicate()
    }

    override func save(
        to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
        completionHandler: @escaping ((any Error)?) -> Void
    ) {
        fact(4, "save(to:) was called, operation \(saveOperation.rawValue), for \(url.path).")
        super.save(to: url, ofType: typeName, for: saveOperation, completionHandler: completionHandler)
    }

    override func makeWindowControllers() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1_100, height: 700),
            styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: VersionView(past: isCurrent ? nil : edit).environmentObject(Session.shared))
        window.contentMinSize = NSSize(width: 420, height: 320)
        if isCurrent, let editor = Session.shared.editorWindow { window.setFrame(editor.frame, display: false) }
        let controller = TrialWindowController(window: window)
        window.delegate = controller
        addWindowController(controller)
        note("makeWindowControllers for \(isCurrent ? "the project as it is" : "\u{201C}\(edit?.label ?? "nothing read")\u{201D}"); viewing mode: \(isInViewingMode); alive: \(Self.alive.allObjects.count).")
        if !isCurrent { fact(5, "A past version is a document of its own, with isInViewingMode \(isInViewingMode).") }
    }
}

final class TrialWindowController: NSWindowController, NSWindowDelegate {
    override func windowTitle(forDocumentDisplayName displayName: String) -> String { "Trial" }

    private var past: Edit? { (document as? TrialDocument).flatMap { $0.isCurrent ? nil : $0.edit } }

    func window(_ window: NSWindow, willResizeForVersionBrowserWithMaxPreferredSize preferred: NSSize, maxAllowedSize allowed: NSSize) -> NSSize {
        let screen = window.screen?.frame.size ?? .zero
        fact(5, "Window sizes offered: preferred \(Int(preferred.width))×\(Int(preferred.height)), at most \(Int(allowed.width))×\(Int(allowed.height)), on a screen of \(Int(screen.width))×\(Int(screen.height)).")
        return preferred
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { past == nil ? Session.shared.undoManager : nil }

    /// Copy and Paste for this window, where SwiftUI's focused values don't
    /// reach the menu: the plan's way round a no to question 6.
    var actions: EditActions { EditActions(past: past) }
}

// MARK: - Copy and paste

struct EditActions {
    /// The version copied from; nil for the project as it is.
    let past: Edit?

    @MainActor func copy() {
        Session.shared.clipboard = (past ?? Session.shared.edit).timelines["Main"] ?? []
        note("Copied Main of \u{201C}\((past ?? Session.shared.edit).label)\u{201D}.")
    }

    @MainActor func paste() {
        guard past == nil else { return note("Paste refused in a past version.") }
        var edit = Session.shared.edit
        edit.timelines["Main", default: []] += Session.shared.clipboard.map { "\($0) (pasted)" }
        Session.shared.change(to: edit, named: "Paste")
        note("Pasted \(Session.shared.clipboard.count) clips.")
    }
}

private struct EditActionsKey: FocusedValueKey { typealias Value = EditActions }

extension FocusedValues {
    var editActions: EditActions? {
        get { self[EditActionsKey.self] }
        set { self[EditActionsKey.self] = newValue }
    }
}

/// The Edit menu's Copy and Paste, following focused values as the app's do.
struct EditItems: View {
    @FocusedValue(\.editActions) private var focused

    var body: some View {
        Button("Copy") { run("Copy") { $0.copy() } }.keyboardShortcut("c")
        Button("Paste") { run("Paste") { $0.paste() } }.keyboardShortcut("v")
    }

    private func run(_ name: String, _ action: (EditActions) -> Void) {
        let controller = NSApp.keyWindow?.windowController as? TrialWindowController
        let place = Session.shared.isBrowsing
            ? "the browser, with \(controller == nil ? "no trial window" : controller?.actions.past == nil ? "the current side" : "a past version") in front"
            : "the editor"
        let isRight = focused.map { ($0.past == nil) == (controller?.actions.past == nil) } ?? false
        fact(6, "\(name)\u{2019}s menu item runs in \(place); SwiftUI\u{2019}s focused values \(focused == nil ? "don\u{2019}t reach it" : isRight ? "reach it" : "are another window\u{2019}s").")
        if let controller { action(controller.actions) } else if let focused { action(focused) } else { note("\(name) had nothing to act on.") }
    }
}

// MARK: - Views

/// A project, as it is or as it was: what both sides of the browser show.
struct VersionView: View {
    let past: Edit?
    @EnvironmentObject private var session: Session
    @State private var timeline = "Main"

    var body: some View {
        let edit = past ?? session.edit
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(past == nil ? "As it is" : "Past version").font(.caption.bold())
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(past == nil ? Color.green : edit.kept == .backupOnly ? .purple : .orange, in: .capsule)
                Text(edit.label).font(.title2.bold())
                Spacer()
                Menu(timeline) {
                    ForEach(edit.timelines.keys.sorted(), id: \.self) { name in
                        Button(name) {
                            timeline = name
                            note("The timelines menu works in \(past == nil ? "the current side" : "a past version").")
                        }
                    }
                }
                .fixedSize()
                Button("Copy Timeline") { EditActions(past: past).copy() }
            }
            ForEach(Array((edit.timelines[timeline] ?? []).enumerated()), id: \.offset) { _, clip in
                Text(clip).frame(maxWidth: .infinity, alignment: .leading).padding(8)
                    .background(.blue.opacity(0.5), in: .rect(cornerRadius: 6))
            }
            Spacer(minLength: 0)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.14))
        .preferredColorScheme(.dark)
        .focusedSceneValue(\.editActions, EditActions(past: past))
    }
}

struct EditorView: View {
    @EnvironmentObject private var session: Session
    @ObservedObject private var report = Report.shared

    var body: some View {
        HSplitView {
            VersionView(past: nil).frame(minWidth: 420)
            VStack(alignment: .leading, spacing: 10) {
                step("1", "Run the checks that need no browser.") { Button("Run Checks") { session.check() } }
                step("2", "In the Time Machine menu choose Back Up Now, and wait for it to finish. This project now says \u{201C}Backup only\u{201D}, which only the backup will have. With no backup disk, make a snapshot instead.") {
                    Button("Make Local Snapshot") { Task { await session.makeLocalSnapshot() } }
                }
                step("3", "Write three newer edits, each kept as a version.") { Button("Keep Versions") { session.keepVersions() } }
                step("4", "Browse. Go back to the oldest version: is it purple, \u{201C}Backup only\u{201D}? Press \u{2318}C in a past version, click the left side, press \u{2318}V, then \u{2318}Z. Then Restore a version. Browse again and hold Option for Restore a Copy.") {
                    Button("Browse All Versions\u{2026}") { session.browse(inOwnWindow: false) }
                }
                step("5", "The same in this window itself. Is it smoother? Is this window all right afterward?") {
                    Button("Browse in This Window\u{2026}") { session.browse(inOwnWindow: true) }
                }
                step("6", "If step 4 showed no purple version: look in the backups directly, then browse again. Needs Full Disk Access for this app.") {
                    Button("Look in Backups") { Task { await session.lookInBackups() } }
                }
                HStack {
                    Button("Copy Report") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(report.text, forType: .string)
                    }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([session.package]) }
                }
                ScrollView {
                    Text(report.text).font(.caption.monospaced()).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .defaultScrollAnchor(.bottom)
            }
            .padding()
            .frame(minWidth: 480)
            .disabled(!session.isReady)
        }
        .frame(minWidth: 1_100, minHeight: 700)
        .background(WindowReader { session.editorWindow = $0 })
    }

    private func step(_ number: String, _ text: String, @ViewBuilder _ button: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(number).bold()
            VStack(alignment: .leading, spacing: 4) {
                Text(text).fixedSize(horizontal: false, vertical: true)
                button()
            }
        }
    }
}

struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void

    final class Reader: NSView {
        var onWindow: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { onWindow?(window) }
        }
    }

    func makeNSView(context: Context) -> Reader {
        let view = Reader()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ view: Reader, context: Context) {}
}

// MARK: - The app

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let center = NotificationCenter.default
        for (name, text) in [
            (NSWindow.willEnterVersionBrowserNotification, "will enter"), (NSWindow.didEnterVersionBrowserNotification, "entered"),
            (NSWindow.willExitVersionBrowserNotification, "will leave"), (NSWindow.didExitVersionBrowserNotification, "left"),
        ] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                note("The window \(text) the version browser.")
                MainActor.assumeIsolated {
                    if name == NSWindow.didEnterVersionBrowserNotification { Session.shared.entered() }
                    // Once AppKit is done with the window.
                    if name == NSWindow.didExitVersionBrowserNotification { Task { Session.shared.finishBrowsing() } }
                }
            }
        }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.modifierFlags.contains(.command) {
                note("\u{2318}\(event.charactersIgnoringModifiers ?? "?") was pressed, in \(event.window.map { String(describing: type(of: $0)) } ?? "no window").")
            }
            return event
        }
        note("The document controller is a \(type(of: NSDocumentController.shared)).")

        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--auto"), arguments.indices.contains(index + 1) {
            Automatic.run(in: URL(fileURLWithPath: arguments[index + 1], isDirectory: true))
            return
        }
        do {
            try Session.shared.open(in: URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Version Browser Trial", directoryHint: .isDirectory))
        } catch { note("The trial project couldn\u{2019}t be made: \(error)") }
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct TrialApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        // The first made is the shared one.
        _ = TrialDocumentController()
        UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")
    }

    var body: some Scene {
        Window("Version Browser Trial", id: "editor") {
            EditorView().environmentObject(Session.shared)
        }
        .commands { CommandGroup(replacing: .pasteboard) { EditItems() } }
    }
}

// MARK: - By itself

/// All that can be tried with nobody there, as on CI: the checks, then the
/// browser opened, looked at, used as far as its controls are this app's
/// own, and closed. A local snapshot stands in for the backup disk.
@MainActor
enum Automatic {
    static func run(in folder: URL) {
        // A browser that hangs takes the main thread with it: says where.
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 150)
            note("Stopped: not done after 150 seconds.")
            let sample = Process()
            sample.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
            sample.arguments = ["\(getpid())", "2", "-file", folder.appending(path: "hang.txt").path]
            try? sample.run()
            sample.waitUntilExit()
            exit(3)
        }
        Task {
            do { try Session.shared.open(in: folder, fresh: true) } catch {
                note("The trial project couldn\u{2019}t be made: \(error)")
                exit(2)
            }
            Session.shared.check()
            await Session.shared.makeLocalSnapshot()
            Session.shared.keepVersions()
            NSApp.activate()
            await pause(2)
            // Twice over the editor's window, so that a failure in the
            // editor's own isn't taken for one of browsing again.
            for (name, ownWindow) in [("first", false), ("again", false), ("own-window", true)] {
                await browse(name, inOwnWindow: ownWindow, in: folder)
            }
            note("Done.")
            exit(0)
        }
    }

    private static func browse(_ name: String, inOwnWindow ownWindow: Bool, in folder: URL) async {
        Session.shared.browse(inOwnWindow: ownWindow)
        await pause(6)
        describeWindows()
        await picture("\(name).png", in: folder)
        for _ in 0..<6 {
            guard let older = button("Previous Version") else { break }
            older.performClick(nil)
            await pause(2)
        }
        await picture("\(name)-oldest.png", in: folder)

        // Copy in the past version, paste into the project, undo.
        let sides = NSApp.windows.filter { $0.isVisible && $0.windowController is TrialWindowController }
        let current = sides.first { ($0.windowController as? TrialWindowController)?.actions.past == nil }
        for past in sides where past !== current {
            past.makeKey()
            note("The past version can take the keys: \(past.isKeyWindow).")
            await press("c", code: 8)
        }
        current?.makeKey()
        let before = Session.shared.edit
        await press("v", code: 9)
        fact(6, "\u{2318}V \(Session.shared.edit == before ? "pasted nothing" : "pasted into the project").")
        await press("z", code: 6)
        fact(6, "\u{2318}Z \(Session.shared.edit == before ? "took the paste back" : "did nothing").")

        if let restore = button("Restore") {
            note("Pressing Restore.")
            restore.performClick(nil)
            await pause(4)
            await picture("\(name)-restored.png", in: folder)
        }
        if Session.shared.isBrowsing {
            await Session.shared.stopBrowsing()
            await pause(3)
        }
        Session.shared.finishBrowsing()
        await pause(1)
    }

    private static func pause(_ seconds: Int) async { try? await Task.sleep(for: .seconds(seconds)) }

    private static func button(_ title: String) -> NSButton? { buttons.first { $0.title == title && $0.isEnabled } }

    private static func press(_ key: String, code: UInt16) async {
        guard let window = NSApp.keyWindow, let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code
        ) else { return note("No key window to press \u{2318}\(key) in.") }
        NSApp.sendEvent(event)
        await pause(1)
    }

    private static var buttons: [NSButton] {
        func under(_ view: NSView) -> [NSButton] { ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap(under) }
        return NSApp.windows.compactMap { $0.contentView?.superview ?? $0.contentView }.flatMap(under)
    }

    private static func describeWindows() {
        for window in NSApp.windows {
            note("window \(type(of: window)) \u{201C}\(window.title)\u{201D} \(NSStringFromRect(window.frame)) visible \(window.isVisible) key \(window.isKeyWindow) level \(window.level.rawValue)")
        }
        for button in buttons where !button.title.isEmpty || button.accessibilityLabel() != nil {
            note("button \(type(of: button)) \u{201C}\(button.title)\u{201D} \(button.accessibilityLabel() ?? "") enabled \(button.isEnabled)")
        }
    }

    private static func picture(_ name: String, in folder: URL) async {
        let taken = await Tool.run("/usr/sbin/screencapture", ["-x", folder.appending(path: name).path])
        note("Picture \(name) (status \(taken.status)) \(taken.output)")
    }
}
