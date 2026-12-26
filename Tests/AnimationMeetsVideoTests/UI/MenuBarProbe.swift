import AppKit
import ApplicationServices
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The built app's own menu bar, read and used through accessibility, as only
/// the running app has it: which menus are there with no project open, with
/// one, with a clip selected and with a pattern open, and every item's key.
/// Writes `menu-bar-<when>.txt`, and a picture of each menu open, to
/// `build/test-logs`.
///
/// Run alone with `MENU_BAR=1 swift test --filter MenuBarProbe`: it launches
/// the app, which takes the focus, and needs what runs it allowed under
/// Accessibility (and Screen Recording, for the pictures) in System Settings.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["MENU_BAR"] != nil))
struct MenuBarProbe {
    private static let logs = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appending(path: "build/test-logs", directoryHint: .isDirectory)
    private static let editing = ["Playback", "Clip", "Timeline", "Design", "Scripts"]

    /// The app launched on `projects` alone, whatever was open before.
    private final class Running {
        let process = Process()
        let app: AXUIElement

        init(projects: [URL]) throws {
            // Beside the test bundle, where the build puts both.
            let bundle = try #require(Bundle.allBundles.first { $0.bundlePath.hasSuffix(".xctest") })
            process.executableURL = bundle.bundleURL.deletingLastPathComponent().appending(path: "AnimationMeetsVideo")
            let paths = String(decoding: try JSONEncoder().encode(projects.map(\.path)), as: UTF8.self)
            process.arguments = ["-\(Preferences.openProjects)", paths]
            try process.run()
            app = AXUIElementCreateApplication(process.processIdentifier)
        }

        deinit { process.terminate() }

        private static func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }

        private static func children(_ element: AXUIElement) -> [AXUIElement] {
            value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
        }

        static func title(_ element: AXUIElement) -> String { value(element, kAXTitleAttribute) as? String ?? "" }

        static func isEnabled(_ element: AXUIElement) -> Bool { value(element, kAXEnabledAttribute) as? Bool ?? false }

        /// The menus after the Apple menu and the app's own.
        var menus: [AXUIElement] {
            guard let bar = Self.value(app, kAXMenuBarAttribute) else { return [] }
            return Array(Self.children(bar as! AXUIElement).dropFirst(2))
        }

        var titles: [String] { menus.map(Self.title) }

        /// Each window's title and the project it shows, for a wait that
        /// ran out.
        var windows: [String] {
            (Self.value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []).map {
                "window: \(Self.title($0)), \(Self.value($0, kAXDocumentAttribute) as? String ?? "no project")"
            }
        }

        func items(of menu: AXUIElement) -> [AXUIElement] { Self.children(menu).first.map(Self.children) ?? [] }

        /// The item at `path`, such as `["Edit", "Select All"]`.
        func item(_ path: String...) -> AXUIElement? {
            var found = menus.first { Self.title($0) == path[0] }
            for name in path.dropFirst() { found = found.flatMap { items(of: $0).first { Self.title($0) == name } } }
            return found
        }

        /// The menu as lines: a check, the title, its key, and whether it is
        /// dimmed; those of a submenu further in.
        func outline(_ menu: AXUIElement, indent: String = "  ") -> [String] {
            items(of: menu).flatMap { item -> [String] in
                let title = Self.title(item)
                guard !title.isEmpty else { return [indent + "----"] }
                let mark = Self.value(item, kAXMenuItemMarkCharAttribute) as? String ?? " "
                var line = "\(indent)\(mark) \(title)"
                if let key = Self.value(item, kAXMenuItemCmdCharAttribute) as? String, !key.isEmpty {
                    let flags = Self.value(item, kAXMenuItemCmdModifiersAttribute) as? Int ?? 0
                    let signs = (flags & 4 != 0 ? "⌃" : "") + (flags & 2 != 0 ? "⌥" : "") + (flags & 1 != 0 ? "⇧" : "") + (flags & 8 == 0 ? "⌘" : "")
                    line += "   [\(signs)\(key)]"
                }
                if !Self.isEnabled(item) { line += "   (dimmed)" }
                return [line] + outline(item, indent: indent + "    ")
            }
        }
    }

    private func write(_ running: Running, _ when: String) throws {
        let lines = running.windows + running.menus.flatMap { [Running.title($0)] + running.outline($0) }
        try FileManager.default.createDirectory(at: Self.logs, withIntermediateDirectories: true)
        try lines.joined(separator: "\n").write(to: Self.logs.appending(path: "menu-bar-\(when).txt"), atomically: true, encoding: .utf8)
    }

    /// Waits, writing the menu bar as it was if it runs out.
    private func wait(_ running: Running, for what: String, _ condition: () -> Bool) async throws {
        do {
            try await waitUntil(what, limit: .seconds(30), every: .milliseconds(100), condition)
        } catch {
            try write(running, "timed-out")
            try await picture(running, ["File"], "timed-out")
            throw error
        }
    }

    /// Opens each menu, takes a picture of the screen, and closes it.
    private func picture(_ running: Running, _ names: [String], _ when: String) async throws {
        for name in names {
            guard let menu = running.menus.first(where: { Running.title($0) == name }) else { continue }
            AXUIElementPerformAction(menu, kAXPressAction as CFString)
            try await Task.sleep(for: .milliseconds(700)) // real time: the menu drawn on screen
            let screenshot = Process()
            screenshot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            screenshot.arguments = ["-x", Self.logs.appending(path: "menu-\(when)-\(name).png").path]
            try screenshot.run()
            screenshot.waitUntilExit()
            AXUIElementPerformAction(menu, kAXCancelAction as CFString)
            try await Task.sleep(for: .milliseconds(300)) // real time: the menu put away
        }
    }

    private func project(in folder: URL) async throws -> URL {
        var project = EditingProject.empty
        let made = project.addShapeLayer(.text, to: project.rootTimelineID)
        _ = try #require(made)
        let package = folder.appending(path: "Menus.amv", directoryHint: .isDirectory)
        try await ProjectStore.save(project, to: package)
        return package
    }

    @Test func theEditingMenusComeWithAProject() async throws {
        try #require(AXIsProcessTrusted(), "not allowed under Accessibility")
        let running = try Running(projects: [])
        try await wait(running, for: "the menu bar") { running.titles.contains("Help") }
        try write(running, "no-project")
        #expect(running.titles == ["File", "Edit", "View", "Window", "Help"])
    }

    @Test func theMenusFollowTheWindow() async throws {
        try #require(AXIsProcessTrusted(), "not allowed under Accessibility")
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let running = try Running(projects: [try await project(in: folder)])
        try await wait(running, for: "the editing menus") { running.titles.contains("Clip") }
        #expect(running.titles == ["File", "Edit", "View"] + Self.editing + ["Window", "Help"])
        let all = try #require(running.item("Edit", "Select All"))
        try await wait(running, for: "the editor in front") {
            running.item("Playback", "Play/Pause").map(Running.isEnabled) == true
        }
        try write(running, "project")
        #expect(running.item("Clip", "Move").map(Running.isEnabled) == false)

        AXUIElementPerformAction(all, kAXPressAction as CFString)
        try await wait(running, for: "a clip selected") { running.item("Clip", "Move").map(Running.isEnabled) == true }
        try write(running, "clip")
        try await picture(running, ["File", "Edit", "View"] + Self.editing, "clip")

        let made = try #require(running.item("Design", "New Pattern"))
        AXUIElementPerformAction(made, kAXPressAction as CFString)
        try await wait(running, for: "the Pattern menu") { running.titles.contains("Pattern") }
        #expect(running.titles == ["File", "Edit", "View", "Playback", "Clip", "Timeline", "Pattern", "Scripts", "Window", "Help"])
        #expect(running.item("Timeline", "Record Audio\u{2026}") == nil)
        try write(running, "pattern")
        try await picture(running, ["Timeline", "Pattern"], "pattern")

        let done = try #require(running.item("Pattern", "Done"))
        AXUIElementPerformAction(done, kAXPressAction as CFString)
        try await wait(running, for: "the Design menu back") { running.titles.contains("Design") }
        #expect(running.titles == ["File", "Edit", "View"] + Self.editing + ["Window", "Help"])
    }
}
