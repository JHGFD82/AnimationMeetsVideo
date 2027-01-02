import AppKit
import SwiftUI

/// SwiftPM executables have no app bundle/Info.plist, so without this the
/// process never becomes the frontmost app and its window never appears.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        // Nothing under a dialog hovers, skims or takes a click.
        MainActor.assumeIsolated {
            WindowInputBlock.blockUnderSheets()
            // A field starting to be edited has its whole value selected.
            FieldTextSelection.install()
            // A click anywhere else ends the text being edited.
            TextEditEnding.install()
            // Its cursor goes with it.
            StrayCursor.install()
            // A click picks by the keys held at its press.
            ClickKeys.install()
            // The caches give memory back before the system has to ask.
            MemoryKeeper.shared.install()
        }
    }

    /// Closing the last project's window puts the start sheet back up
    /// instead (`ProjectWindows.unregister`); only Quit quits.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// The Dock icon clicked with no editor window open (every window was
    /// closed some other way) opens one with the start sheet.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated {
            guard !ProjectWindows.shared.hasEditorWindow else { return true }
            ProjectWindows.shared.openStartWindow()
            return false
        }
    }

    /// Each open project's unsaved changes are offered for saving first
    /// (see `ProjectWindows.shouldTerminate`).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated { ProjectWindows.shared.shouldTerminate() }
    }
}

@main
struct AnimationMeetsVideoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        ToolTipDelay.install()
        // Behind another app, nothing hovers, scrolls or takes a click.
        InactiveMouse.install()
        BeatLibrary.current = BeatLibrary()
        // In the background; a project waits for it before it is read, so
        // its package effects are known. Without the person's packages for
        // a recovery launch.
        if RecoveryLaunch.externalEffectsOff() {
            EffectPackageStatus.shared.launchWithoutExternalEffects()
        } else {
            EffectPackageStatus.shared.installAtLaunch()
        }
        // The projects open at the last quit are opened again by the first
        // window (`ProjectWindows.projectsToReopen`). Windows the system
        // restored as well would race it for the same projects, so its
        // restoration is off for this app only.
        UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")
    }

    var body: some Scene {
        // One window per open project, keyed by its package, so several
        // projects can be open at once (see `ProjectWindow`).
        WindowGroup("Animation Meets Video", id: ProjectWindow.groupID, for: URL.self) { $url in
            ProjectWindow(url: $url)
        }
        .windowResizability(.contentSize)
        // A second editor on one timeline of a project open above, from
        // the Timelines tab's Open in New Window (see `TimelineWindow`).
        WindowGroup("Timeline", id: TimelineWindow.groupID, for: TimelineWindowRef.self) { $ref in
            TimelineWindow(ref: $ref)
        }
        .windowResizability(.contentSize)
        .commands {
            ProjectCommands()
            FileCommands()
            EditCommands()
            ViewCommands()
            EditorMenus()
            WindowCommands()
        }

        // Help > Keyboard Shortcuts (⌘/).
        Window("Keyboard Shortcuts", id: KeyboardShortcutsView.windowID) {
            KeyboardShortcutsView()
        }
        .windowResizability(.contentMinSize)
        // Its own item in the Window menu, a second one to the Help menu's.
        .commandsRemoved()

        // App > About Animation Meets Video, with the built-in Python's
        // license notices (`AboutView`).
        Window("About \(AboutView.appName)", id: AboutView.windowID) {
            AboutView()
        }
        .windowResizability(.contentMinSize)
        .commandsRemoved()

        // App > Settings… (⌘,): how the editor behaves for every project.
        Settings {
            SettingsView()
        }
    }
}
