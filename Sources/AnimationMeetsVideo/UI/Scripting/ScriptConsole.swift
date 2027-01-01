import AppKit
import Observation
import SwiftUI

extension EnvironmentValues {
    /// Where scripts read what a window shows (see `ScriptWindowState`):
    /// the project's own window's, or a timeline window's own.
    @Entry var scriptWindow: ScriptWindowState?
}

/// The Python Console (Scripts > Python Console, or the console button in
/// the editor's header): output above, one input line below, in a popover
/// drawn in the editor window under that button (`WindowPopover`), not a
/// window of its own, so sharing the window's screen shows it. There is
/// one console for the app; it shows in the window of the project its
/// lines run on, the one in front, and moves with it to another project's
/// window brought forward. Each line entered is a run of its own on that
/// project, so each is an undo step when it changed something; names set
/// on one line are there on the next. The title names that project. What
/// scripts print, and their tracebacks, come here too. It stays open
/// until closed, so a script's output is there to read.
@MainActor
@Observable
final class ScriptConsolePopover {
    static let shared = ScriptConsolePopover()

    /// The editor window it shows in; nil while closed.
    private(set) var window: ObjectIdentifier?
    /// The project the last line ran on, so a line on another says so.
    @ObservationIgnored weak var lastProject: ProjectSession?
    /// The editor windows that can show it, each drawing it while it is
    /// theirs.
    @ObservationIgnored private var hosts: [ObjectIdentifier: () -> NSWindow?] = [:]
    @ObservationIgnored private var mainObserver: NSObjectProtocol?

    var isOpen: Bool { window != nil }

    init() {
        // It follows the window in front, so it is always in the window of
        // the project a line would run on.
        mainObserver = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeMainNotification, object: nil, queue: .main) { [weak self] note in
            guard let window = note.object as? NSWindow else { return }
            let id = ObjectIdentifier(window)
            MainActor.assumeIsolated {
                guard let self, self.isOpen else { return }
                if self.hosts[id] != nil, self.window != id { self.window = id }
            }
        }
    }

    /// An editor window that can show the console, while it is open.
    func register(_ window: NSWindow) {
        hosts[ObjectIdentifier(window)] = { [weak window] in window }
    }

    func unregister(_ window: NSWindow) {
        let id = ObjectIdentifier(window)
        hosts.removeValue(forKey: id)
        // Moves to another project's window, if one is open.
        if self.window == id { self.window = frontHost() }
    }

    /// Opens it in the window in front, or moves it there.
    func show() {
        UserDefaults.standard.set(true, forKey: Preferences.showsScriptConsole)
        guard let host = frontHost() else {
            RefusalNotice.shared.tell("Open a project to use the Python Console.")
            return
        }
        window = host
    }

    /// The console button: opens it in `window`, or closes it there.
    func toggle(in window: NSWindow?) {
        guard let window else { return }
        let id = ObjectIdentifier(window)
        if self.window == id { return close() }
        register(window)
        UserDefaults.standard.set(true, forKey: Preferences.showsScriptConsole)
        self.window = id
    }

    func close() {
        UserDefaults.standard.set(false, forKey: Preferences.showsScriptConsole)
        window = nil
    }

    /// The editor window in front, else any that can show it.
    private func frontHost() -> ObjectIdentifier? {
        for candidate in [NSApp.mainWindow, NSApp.keyWindow].compactMap({ $0 }) {
            let id = ObjectIdentifier(candidate)
            if hosts[id] != nil { return id }
        }
        return hosts.first { $0.value() != nil }?.key
    }

    static func title(for front: ProjectWindows.FrontProject) -> String {
        guard case .project(let session) = front, let name = session.displayName else { return "Python Console" }
        return "Python Console \u{2014} \(name)"
    }

    /// Why a line can't run on any project, or nil with the project it runs
    /// on: the one whose window, its own or a timeline window, is the main
    /// window.
    static func problem(with front: ProjectWindows.FrontProject) -> String? {
        switch front {
        case .project: nil
        case .none: "Open a project to run Python on it."
        case .unclear: "More than one project is open and the window in front is none of theirs. Click a window of the project to run it on, then press Return again."
        }
    }
}

/// The console's content.
struct ScriptConsole: View {
    let transcript: ScriptTranscript
    let runner: ScriptRunner
    @State private var line = ""
    /// Where the up and down arrows are in the history; nil on a new line.
    @State private var historyIndex: Int?
    /// Whether the next line starts the console's names afresh.
    @State private var fresh = true
    @FocusState private var inputFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            // A system text view: VoiceOver reads it as one text, by
            // character, word or line, and a selection spans entries. On
            // the well, where the error tone reads at 5.2:1.
            TranscriptView(entries: transcript.entries)
            Groove()
            HStack(spacing: Design.Space.step) {
                Text(verbatim: ">>>")
                    .font(Design.Typeface.numeric)
                    .foregroundStyle(Design.textSecondary)
                    .accessibilityHidden(true)
                TextField("Python", text: $line)
                    .textFieldStyle(.plain)
                    .font(Design.Typeface.numeric)
                    .foregroundStyle(Design.textPrimary)
                    .focused($inputFocused)
                    .onSubmit(submit)
                    .onKeyPress(.upArrow) { step(-1) }
                    .onKeyPress(.downArrow) { step(1) }
                    .accessibilityLabel("Python line")
                    .accessibilityHint("Return runs it on the project in the front window, which the console's title names. Up and down arrows step through earlier lines. Escape or Command-Period stops a line that is running.")
                    // Kept enabled while a line runs, so it keeps the
                    // keyboard and Escape reaches it; submit() waits.
                    .onExitCommand { if runner.isRunning { runner.stop() } }
                if runner.isRunning {
                    ProgressView().controlSize(.small)
                    Button("Stop", action: runner.stop)
                        .help("Stop the line that is running (\u{2318}.)")
                        .keyboardShortcut(".", modifiers: .command)
                } else {
                    Button("Clear") {
                        transcript.clear()
                        fresh = true
                    }
                    .help("Clears the output and forgets the names set so far")
                }
            }
            .padding(Design.Space.step)
        }
        .background(Design.Surface.floating.color)
        .preferredColorScheme(.dark)
        .tint(Design.accent)
        .onAppear { inputFocused = true }
    }

    private func submit() {
        let code = line
        guard !code.trimmingCharacters(in: .whitespaces).isEmpty, !runner.isRunning else { return }
        // Never another project in place of the one in front (F35): with
        // none to tell, the line stays to run again once one is chosen.
        let front = ProjectWindows.shared.frontProject
        guard case .project(let session) = front else {
            let problem = ScriptConsolePopover.problem(with: front) ?? ""
            transcript.append(.problem(problem))
            AccessibilityNotification.Announcement(problem).post()
            return
        }
        let console = ScriptConsolePopover.shared
        if console.lastProject !== session, let name = session.displayName {
            transcript.append(.note("On \u{201C}\(name)\u{201D}"))
        }
        console.lastProject = session
        transcript.append(.input(code))
        line = ""
        historyIndex = nil
        let request = HelperRequest(kind: .line, code: code, freshConsole: fresh)
        fresh = false
        Task {
            let outcome = await runner.run(request, named: "Console", on: ScriptTarget(session: session))
            // What came of it is said, so it needn't be looked for.
            switch outcome {
            case .failed(let failure): AccessibilityNotification.Announcement("Error: \(failure.summary)").post()
            case .couldNotRun(let reason): AccessibilityNotification.Announcement("Couldn't run: \(reason)").post()
            case .projectChanged: AccessibilityNotification.Announcement("The project changed while it ran; nothing was kept").post()
            case .refused(let reason): AccessibilityNotification.Announcement("Nothing was kept. \(reason)").post()
            case .finished:
                let said = transcript.entries.last.flatMap { $0.kind == .input ? nil : $0.text }
                AccessibilityNotification.Announcement(said.map { String($0.prefix(300)) } ?? "Done").post()
            }
            inputFocused = true
        }
    }

    /// Steps through the lines typed before.
    private func step(_ direction: Int) -> KeyPress.Result {
        let history = transcript.history
        guard !history.isEmpty else { return .ignored }
        let next = (historyIndex ?? history.count) + direction
        if next >= history.count {
            historyIndex = nil
            line = ""
        } else {
            historyIndex = max(next, 0)
            line = history[historyIndex!]
        }
        return .handled
    }
}

/// The console's transcript, as a read-only system text view: lines typed
/// in the secondary tone after ">>> ", printed text (stderr too) and
/// values in the primary one, errors in the error tone, a problem the
/// app reports after "Error:", and notes in the warning tone. It
/// scrolls to the end as entries come.
private struct TranscriptView: NSViewRepresentable {
    let entries: [ScriptTranscript.Entry]

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = true
        scroll.backgroundColor = NSColor(Design.Surface.well.color)
        if let text = scroll.documentView as? NSTextView {
            text.isEditable = false
            text.isSelectable = true
            text.drawsBackground = true
            text.backgroundColor = NSColor(Design.Surface.well.color)
            text.textContainerInset = NSSize(width: Design.Space.step, height: Design.Space.step)
            text.setAccessibilityLabel("Console output")
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? NSTextView else { return }
        let ids = entries.map(\.id)
        // Most updates add to the end; a whole new text only when it changed.
        guard ids != context.coordinator.shown || entries.last?.text != context.coordinator.lastText else { return }
        context.coordinator.shown = ids
        context.coordinator.lastText = entries.last?.text
        text.textStorage?.setAttributedString(Self.attributed(entries))
        text.scrollToEndOfDocument(nil)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var shown: [UUID] = []
        var lastText: String?
    }

    static func attributed(_ entries: [ScriptTranscript.Entry]) -> NSAttributedString {
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let result = NSMutableAttributedString()
        for entry in entries {
            var text = entry.text.hasSuffix("\n") ? String(entry.text.dropLast()) : entry.text
            let color: Color
            switch entry.kind {
            case .input:
                text = ">>> " + text
                color = Design.textSecondary
            // stderr too: it carries warnings and progress as often as
            // errors, and red with no word beside it would be colour alone
            // saying "error". A real error comes back as `.error`.
            case .output, .errorOutput, .result: color = Design.textPrimary
            case .error:
                // A traceback ends naming its error; a problem says so.
                if !text.hasPrefix("Traceback"), !text.contains("Error:") { text = "Error: " + text }
                color = Design.statusDanger
            case .note: color = Design.statusWarning
            }
            result.append(NSAttributedString(string: text + "\n", attributes: [.font: font, .foregroundColor: NSColor(color)]))
        }
        return result
    }
}
