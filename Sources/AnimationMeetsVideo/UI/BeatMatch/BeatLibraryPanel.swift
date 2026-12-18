import AppKit

/// The File menu's Beat Library commands: collecting the beats of earlier
/// projects, saying what came of it, and showing the folder.
@MainActor
enum BeatLibraryPanel {
    private static var isCollecting = false

    static func collect() {
        guard let library = BeatLibrary.current, !isCollecting else { return }
        let panel = NSOpenPanel()
        panel.title = "Collect Beats from Projects"
        panel.message = "Choose projects, or folders holding them. Their confirmed beats are copied to your beat library; the projects aren\u{2019}t changed."
        panel.prompt = "Collect"
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [ProjectStore.packageType]
        guard panel.runModal() == .OK else { return }
        let places = panel.urls
        isCollecting = true
        Task {
            let report = await Task.detached(priority: .userInitiated) { await BeatCollection.collect(from: places, into: library) }.value
            isCollecting = false
            let alert = NSAlert()
            alert.messageText = title(for: report)
            alert.informativeText = details(of: report)
            alert.addButton(withTitle: "OK")
            if !report.added.isEmpty { alert.addButton(withTitle: "Show in Finder") }
            if alert.runModal() == .alertSecondButtonReturn { showInFinder() }
        }
    }

    static func showInFinder() {
        guard let folder = BeatLibrary.current?.folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    static func title(for report: BeatCollection.Report) -> String {
        if report.projects == 0 { return "No Projects Found There" }
        return switch report.added.count {
        case 0: "No New Songs Found"
        case 1: "1 Song Added to Your Beat Library"
        default: "\(report.added.count) Songs Added to Your Beat Library"
        }
    }

    static func details(of report: BeatCollection.Report) -> String {
        guard report.projects > 0 else { return "Choose a project, or a folder with projects in it." }
        var lines = ["Looked in \(report.projects) project\(report.projects == 1 ? "" : "s")."]
        func list(_ what: String, _ names: some Collection<String>) {
            guard !names.isEmpty else { return }
            let sorted = names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            lines.append("\(what): " + sorted.prefix(12).joined(separator: ", ") + (sorted.count > 12 ? ", and \(sorted.count - 12) more" : "") + ".")
        }
        list("Added", report.added)
        list("Already in the library, left as they were", report.alreadyThere)
        list("Skipped, their files weren\u{2019}t found", report.missing)
        list("Skipped, their files have changed since", report.changed)
        list("Couldn\u{2019}t be read or saved", report.problems)
        return lines.joined(separator: "\n\n")
    }
}
