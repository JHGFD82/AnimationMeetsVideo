import AppKit
import SwiftUI

private struct ProjectSessionKey: FocusedValueKey { typealias Value = ProjectSession }

extension FocusedValues {
    /// The session of the editor window in front, for the File menu.
    var projectSession: ProjectSession? {
        get { self[ProjectSessionKey.self] }
        set { self[ProjectSessionKey.self] = newValue }
    }
}

/// An editor window: one project's session and its editor. The window
/// group keys windows by the project's package (`url`), so opening a
/// project that is already open brings its window forward; a window
/// opened without one shows the start sheet until a project is made or
/// chosen. The first window of a launch opens the projects open at the
/// last quit, the others in windows of their own.
struct ProjectWindow: View {
    static let groupID = "editor"

    @Binding var url: URL?
    @State private var session = ProjectSession()
    /// Set once this window has tried to open its project, so neither the
    /// start sheet nor an empty editor flashes up before that.
    @State private var opened = false
    /// Tells this window from the others, for which shows the effect
    /// package prompt's alerts.
    @State private var windowID = UUID()
    @Environment(\.openWindow) private var openWindow
    @Environment(\.controlActiveState) private var activeState
    @AppStorage(Preferences.recentProjects) private var recentProjectsStored = "[]"

    var body: some View {
        let session = session
        EditorView(
            project: Bindable(session.projectState)[dynamicMember: \.[from: windowID]], history: session.history, analysis: session.analysis,
            replacement: session.replacement, packageURL: session.projectURL,
            viewMemory: session.viewMemory, windowID: windowID
        )
            // The window runs again at every save; the editor follows the
            // project on its own (see `EditorView.==`).
            .equatable()
            .environment(session.projectState)
            .environment(session.autosaveStatus)
            .environment(session.opening)
            .environment(\.scriptWindow, session.scriptWindow)
            .accessibilityHidden(!opened || session.opening.step != nil)
            .overlay { ProjectLoadingCover(opening: session.opening, isStarting: !opened) }
            .projectDialogs(session: session, window: nil)
            .newEffectPackagePrompt(isHost: NewEffectPackagePrompt.shared.hostWindow == windowID)
            .onExternalProjectChange { await session.checkForExternalProjectChange() }
            .frame(minWidth: 1_100, minHeight: 700)
            .sheet(isPresented: Binding(get: { opened && session.isEmpty && session.openingURL == nil }, set: { _ in })) {
                ProjectStartView(
                    recents: RecentProjects(stored: recentProjectsStored).urls.filter { FileManager.default.fileExists(atPath: $0.path) },
                    onNew: {
                        Task {
                            if let created = await ProjectSession.createProject() { open(created) }
                        }
                    },
                    onOpen: { ProjectSession.chooseProjectToOpen().map(open) },
                    onOpenRecent: { ProjectWindows.shared.openRecent($0, from: session, openWindow: openWindow) },
                    onClose: closeOffered
                )
                .background(WindowReader { $0?.letsAppQuit() })
            }
            // While a script runs on this project (`ScriptRunner`), on a
            // view of its own so it never contends with the start sheet.
            .background(Color.clear.sheet(isPresented: Binding(get: { scriptRun != nil }, set: { _ in })) {
                if let run = scriptRun { ScriptRunSheet(run: run, onStop: ScriptRunner.shared.stop) }
            })
            .background(WindowCloseGuard(shouldClose: shouldClose))
            .background(WindowReader { session.editorWindow = $0 })
            .background(ProjectWindowTitle(projectState: session.projectState, savedProject: session.savedProject, packageURL: session.projectURL, autosaveStatus: session.autosaveStatus))
            .focusedSceneValue(\.projectSession, session)
            // A project opened from Finder (double-click, or dropped on
            // the Dock icon) comes to a window here rather than a new empty
            // one, which then sends it on (see `ProjectWindows.open`).
            .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
            .onOpenURL { opened in
                guard opened.isFileURL else { return }
                // An effect package is installed, not opened as a project.
                if opened.pathExtension == EffectPackage.fileExtension {
                    NewEffectPackagePrompt.shared.open(opened)
                    return
                }
                let package = ProjectStore.packageURL(forSelection: opened)
                if ProjectWindows.shared.launchHandled {
                    open(package)
                } else {
                    ProjectWindows.shared.openedAtLaunch = package
                }
            }
            // The effect package prompt shows on the window last in front.
            .onChange(of: activeState, initial: true) { _, state in
                if state == .key { NewEffectPackagePrompt.shared.claimHost(windowID) }
            }
            .task {
                // So the app can open a start window once this one, the
                // last, has closed (`ProjectWindows.openStartWindow`).
                ProjectWindows.shared.openWindow = openWindow
                session.onProjectURLChange = { url = $0 }
                session.autosaveStatus.save = { Task { await session.save() } }
                await openAtStart()
                opened = true
                while !Task.isCancelled {
                    try? await Task.sleep(for: ProjectSession.autosaveInterval)
                    await session.autosave()
                    await session.backUpIfDue()
                }
            }
            .onDisappear { session.close() }
    }

    /// Whether another window has a project, so this one can close
    /// without quitting the app.
    /// The script running on this window's project, if one is.
    private var scriptRun: ScriptRunner.Run? {
        guard let run = ScriptRunner.shared.current, run.kind == .script, !session.isEmpty,
              run.projectID == session.project.id
        else { return nil }
        return run
    }

    private var othersOpen: Bool {
        ProjectWindows.shared.sessions.contains { $0 !== session && !$0.isEmpty }
    }

    /// The start sheet's Close Window, offered while another window has
    /// a project.
    private var closeOffered: (() -> Void)? {
        othersOpen ? { closeWindow() } : nil
    }

    private func closeWindow() {
        session.editorWindow?.close()
    }

    private func open(_ package: URL) {
        ProjectWindows.shared.open(package, from: session, openWindow: openWindow)
    }

    /// The project this window was opened for; or, for the first window
    /// of a launch, what Finder asked to open, else the projects open at
    /// the last quit, the first here and the rest in windows of their own.
    private func openAtStart() async {
        if let url {
            guard !(await session.open(url)) else { return }
            self.url = nil
            // A window opened for a project that failed (its alert said
            // why) goes, when another window has a project to go back to.
            if othersOpen { closeWindow() }
            return
        }
        let windows = ProjectWindows.shared
        guard !windows.launchHandled else { return }
        windows.launchHandled = true
        if let requested = windows.openedAtLaunch {
            windows.openedAtLaunch = nil
            windows.open(requested, from: session, openWindow: openWindow)
            return
        }
        let reopen = windows.projectsToReopen()
        guard let first = reopen.first else { return }
        await session.open(first)
        for other in reopen.dropFirst() { openWindow(value: other) }
    }

    /// An export running from the project is offered to keep going, and
    /// unsaved changes for saving, before the window closes; either answer
    /// can keep it open. The save question needs the window kept on
    /// screen, so it is asked after saying no, and the window closed again
    /// once settled. Exports stop only once the window is sure to close,
    /// so cancelling the save question keeps them and their queue going.
    ///
    /// A take recording in any of the project's timelines is asked about
    /// too; going ahead stops it and puts it on its timeline before the
    /// save question, so it is saved with the project rather than left in
    /// the temporary folder (code-review-notes.md, F133).
    private func shouldClose(_ window: NSWindow) -> Bool {
        let exports = ExportWindow.running(in: window, packageURL: session.projectURL)
        guard ExportWindow.confirmStopping(exports, because: "Closing the project") else { return false }
        let takes = TakesUnderWay.recording(in: window, packageURL: session.projectURL)
        guard TakesUnderWay.confirmStopping(takes, because: "Closing the project") else { return false }
        if !takes.isEmpty {
            Task {
                await TakesUnderWay.stopAndKeep(takes)
                if session.hasUnsavedChanges, session.projectURL != nil {
                    let question = "Save changes to \u{201C}\(session.project.name)\u{201D} before closing?"
                    guard await session.settleUnsavedChanges(asking: question) else { return }
                }
                ExportWindow.stopExports(ExportWindow.running(in: window, packageURL: session.projectURL))
                session.closeConfirmed = true
                window.close()
            }
            return false
        }
        guard session.hasUnsavedChanges, session.projectURL != nil, !session.closeConfirmed else {
            ExportWindow.stopExports(exports)
            return true
        }
        Task {
            let question = "Save changes to \u{201C}\(session.project.name)\u{201D} before closing?"
            guard await session.settleUnsavedChanges(asking: question) else { return }
            // Those running now, which may have moved on since the question.
            ExportWindow.stopExports(ExportWindow.running(in: window, packageURL: session.projectURL))
            session.closeConfirmed = true
            window.close()
        }
        return false
    }
}
