import AppKit

/// File ▸ Add Beat Matched Songs…: links the songs beat matched in other
/// projects into the open one, with their beats showing, and says what
/// came of it (docs/beat-library.md).
@MainActor
enum AddSongsPanel {
    private static var isCollecting = false

    static func run(in session: ProjectSession) {
        guard let library = BeatLibrary.current, !isCollecting else { return }
        let panel = NSOpenPanel()
        panel.title = "Add Beat Matched Songs"
        panel.message = "Choose projects, or folders holding them. The songs you beat matched in them are added to this project with their beats. Their files stay where they are."
        panel.prompt = "Add Songs"
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [ProjectStore.packageType]
        guard panel.runModal() == .OK else { return }
        let places = panel.urls
        isCollecting = true
        Task {
            defer { isCollecting = false }
            let (report, added, present) = await add(from: places, library: library, to: session)
            guard !session.isClosed else { return }
            let alert = NSAlert()
            alert.messageText = title(for: report, added: added)
            alert.informativeText = details(of: report, added: added, present: present)
            alert.runModal()
        }
    }

    /// Adds the songs in one edit, so one undo takes them all out, and
    /// shows their beats on Main.
    static func add(
        from places: [URL], library: BeatLibrary, to session: ProjectSession, defaults: UserDefaults = .standard
    ) async -> (report: BeatCollection.Report, added: [String], present: [String]) {
        var report = await Task.detached(priority: .userInitiated) { await BeatCollection.collect(from: places, into: library) }.value
        let package = ProjectSession.packageNow(session.projectURL)
        let media = await BeatCollection.media(for: report.songs, packageURL: package, taken: Set(session.project.clips.map(\.id)))
        report.problems += media.unreadable
        guard !session.isClosed else { return (report, [], []) }
        var project = session.project
        let result = project.addBeatMatchedSongs(media.songs)
        if project != session.project { session.project = project }
        if let layerID = result.layerID {
            var choices = defaults.string(forKey: Preferences.beatMarkerLayers).flatMap(BeatMarkerChoices.init) ?? BeatMarkerChoices()
            choices.choose(layerID, for: project.rootTimelineID)
            defaults.set(choices.rawValue, forKey: Preferences.beatMarkerLayers)
        }
        return (report, result.added, result.present)
    }

    static func title(for report: BeatCollection.Report, added: [String]) -> String {
        if report.projects == 0 { return "No Projects Found There" }
        return switch added.count {
        case 0: "No Songs Added"
        case 1: "1 Beat Matched Song Added"
        default: "\(added.count) Beat Matched Songs Added"
        }
    }

    static func details(of report: BeatCollection.Report, added: [String], present: [String]) -> String {
        guard report.projects > 0 else { return "Choose a project, or a folder with projects in it." }
        var lines = ["Looked in \(report.projects) project\(report.projects == 1 ? "" : "s")."]
        func list(_ what: String, _ names: some Collection<String>) {
            guard !names.isEmpty else { return }
            let sorted = names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            lines.append("\(what): " + sorted.prefix(12).joined(separator: ", ") + (sorted.count > 12 ? ", and \(sorted.count - 12) more" : "") + ".")
        }
        list("On a Music layer of the main timeline, with their beats", added)
        list("Already on a Music layer here", present)
        if report.songs.isEmpty { lines.append("No beat matched songs were found.") }
        list("Skipped, their files weren\u{2019}t found", report.missing)
        list("Skipped, their files have changed since", report.changed)
        list("Couldn\u{2019}t be read or saved", report.problems)
        return lines.joined(separator: "\n\n")
    }
}
