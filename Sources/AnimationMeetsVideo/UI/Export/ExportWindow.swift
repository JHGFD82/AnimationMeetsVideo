import AppKit
import Observation
import os
import SwiftUI
import UniformTypeIdentifiers

/// The Export window, opened from the toolbar's Export… or File > Export…
/// (⌘E). Its format and sound menus used to sit in the editor's toolbar,
/// where one left with the keyboard kept the arrow keys from the
/// playhead; in a window of their own they have the keys only while it is
/// in front. It runs the export too, so closing it leaves one going, with
/// its progress on the toolbar, and it comes back when the exports end.
/// Export… while one runs queues the timeline the editor shows then, in
/// the format and sound picked then, to start once those before it end;
/// the queue is listed in the window. Stop Export… asks first, naming the
/// export that starts next, and stops the one under way or, with Stop
/// All, the queue too (`confirmAndCancel`); closing the project or
/// quitting while one runs asks once (`confirmStopping`), and stops it and
/// the queue only once the close or quit goes ahead (`stopExports`).
@MainActor
@Observable
final class ExportWindow {
    var format = ExportFormat.proRes422
    /// The timeline Export exports, as the editor shows it.
    var timelineName = ""
    /// Pasted effect changes still to resolve in what it draws, which
    /// block the export (see `EditorToolbar.exportProject`).
    var pasteChangeCount = 0
    /// The export under way, if any.
    private(set) var current: Job?
    /// Exports waiting for the one under way, the first to start first.
    private(set) var queue: [Job] = []
    private(set) var progress: Double = 0
    /// How the exports since the window was last idle ended, oldest
    /// first, cleared once an export saved while none ran starts; those
    /// that end while its save panel is up stay.
    private(set) var outcomes: [Ended] = []
    var isRunning: Bool { current != nil }
    /// Exports what the window shows, once pasted changes are dealt with.
    @ObservationIgnored var onExport: () -> Void = {}
    /// Opens the Paste Changes list in the editor.
    @ObservationIgnored var onReviewPasteChanges: () -> Void = {}
    /// The window of the editor this exports from, which Paste Changes is
    /// shown over and whose closing stops the export.
    @ObservationIgnored weak var editorWindow: NSWindow?
    /// The project's package, whose closing stops the export.
    @ObservationIgnored var packageURL: URL?
    /// The editor's, which pauses while exports run.
    @ObservationIgnored private weak var renderer: RenderScheduler?
    @ObservationIgnored private var window: NSWindow?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Set once the export under way and those queued behind it are told to
    /// stop (`cancel`), until it has ended, so one winding down isn't asked
    /// about again, as when quitting.
    @ObservationIgnored private var isStopping = false
    @ObservationIgnored private var closeObserver: NSObjectProtocol?

    typealias Perform = @Sendable (Job, RenderCache?, @escaping @Sendable (Double) -> Void) async throws -> String?

    /// What runs one export, returning what mastering did as a sentence:
    /// the app's exporters (`write`). A test stands in for them, to end
    /// each export when it chooses (`StandInExports`).
    @ObservationIgnored var perform: Perform = { job, cache, progress in
        try await ExportWindow.write(job, cache: cache, progress: progress)
    }
    /// Where Export… saves, given the name to suggest and the format; nil
    /// for Cancel. The save panel (`askWhereToSave`), which a test answers.
    @ObservationIgnored var chooseDestination: @MainActor (_ suggestedName: String, _ format: ExportFormat) -> URL? = { name, format in
        ExportWindow.askWhereToSave(suggesting: name, format: format)
    }
    /// Asks whether a stems export may replace `files`, already in
    /// `folder` under the names its stems take; true on Replace. An
    /// alert (`askToReplaceStems`), which a test answers.
    @ObservationIgnored var confirmReplacing: @MainActor (_ files: [URL], _ folder: URL) -> Bool = { files, folder in
        ExportWindow.askToReplaceStems(files, in: folder)
    }
    /// Tells the person why Export… did nothing: an alert, which a test reads.
    @ObservationIgnored var tell: @MainActor (_ title: String, _ message: String) -> Void = {
        ProjectSession.showAlert(title: $0, message: $1)
    }
    /// Tells the person the exports have ended: the window comes back if it
    /// was closed, and the Dock icon bounces, since a long export may finish
    /// with the app behind another. A test counts the calls instead.
    @ObservationIgnored var announceEnd: @MainActor (ExportWindow) -> Void = { export in
        export.show()
        NSApp.requestUserAttention(.informationalRequest)
    }
    /// Every editor's, for closing a project or quitting to find the
    /// exports that would stop.
    private static let all = NSHashTable<ExportWindow>.weakObjects()

    init() {
        Self.all.add(self)
    }

    /// The exports running from `editor`, or from any editor on the
    /// project at `packageURL`.
    static func running(in editor: NSWindow? = nil, packageURL: URL? = nil) -> [ExportWindow] {
        all.allObjects.filter { export in
            export.isRunning && !export.isStopping
                && ((editor != nil && export.editorWindow === editor)
                    || (packageURL != nil && export.packageURL == packageURL))
        }
    }

    /// Every export running in the app, but those already stopping.
    static var runningAnywhere: [ExportWindow] {
        all.allObjects.filter { $0.isRunning && !$0.isStopping }
    }

    /// Where every export in the app under way or waiting saves, which a
    /// new one mustn't (`ExportDestinations`).
    static var takenDestinations: [URL] {
        all.allObjects.flatMap { [$0.current].compactMap { $0 } + $0.queue }.map(\.destination)
    }

    /// Why an export of `project` can't save to `places` (`Job.places`), or
    /// nil: one is a place an export under way or waiting writes, which
    /// one of them would replace (F172), or a media file this project or
    /// one of theirs reads, refused here rather than once the job's turn
    /// comes (F173).
    static func refusal(saving places: [URL], of project: EditingProject) -> String? {
        let jobs = jobs(of: all.allObjects)
        let taken = jobs.flatMap(\.places)
        if let place = places.first(where: { ExportDestinations.conflict(for: $0, among: taken) != nil }) {
            return "An export under way or waiting already saves to \u{201C}\(place.lastPathComponent)\u{201D}, and this one would replace it. Choose another name or place, or take that export out of the queue first."
        }
        for place in places {
            if let refusal = ExportDestinations.mediaRefusal(at: place, in: project) { return refusal }
            for job in jobs {
                if let refusal = ExportDestinations.mediaRefusal(at: place, in: job.project, namingProject: true) { return refusal }
            }
        }
        return nil
    }

    /// The jobs `exports` have under way and queued, in the order they
    /// run, as the question about stopping them counts them.
    static func jobs(of exports: [ExportWindow]) -> [Job] {
        exports.flatMap { export in [export.current].compactMap { $0 } + export.queue }
    }

    /// Asks whether to stop `exports`, which `reason` ("Closing the
    /// project") would, counting each one's export under way and those
    /// queued behind it. Stops nothing: the caller stops them
    /// (`stopExports`) once no later question can keep the window or app
    /// open. True when there are none or the person agrees; false to keep
    /// them going.
    static func confirmStopping(
        _ exports: [ExportWindow], because reason: String,
        ask: ([Job], String) -> Bool = { ExportWindow.askToStop($0, because: $1) }
    ) -> Bool {
        let jobs = jobs(of: exports)
        guard !jobs.isEmpty else { return true }
        return ask(jobs, reason)
    }

    /// Stops `exports` and drops those queued behind them, once closing
    /// can no longer be called off.
    static func stopExports(_ exports: [ExportWindow]) {
        for export in exports { export.cancel() }
    }

    /// Stops every export in the app, those already stopping too, and
    /// returns once each has ended and deleted its partial file, for
    /// quitting to wait on.
    static func stopEverythingAndWait() async {
        let tasks = all.allObjects.compactMap(\.task)
        for export in all.allObjects { export.cancel() }
        for task in tasks { await task.value }
    }

    /// Whether any export in the app has yet to end, stopping or not.
    static var anyUnderWay: Bool { all.allObjects.contains { $0.task != nil } }

    /// Asks whether to export though keyframes are still being written;
    /// true on yes. Return waits.
    static func askToExportAnyway(because pending: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Keyframes are still being written"
        alert.informativeText = pending
        alert.addButton(withTitle: "Wait")
        alert.addButton(withTitle: "Export Anyway")
        return alert.runModal() == .alertSecondButtonReturn
    }

    /// Asks whether to replace `files` in `folder` with stems of the same
    /// names; true on Replace. Return cancels.
    static func askToReplaceStems(_ files: [URL], in folder: URL) -> Bool {
        let text = replaceStemsText(files, in: folder)
        let alert = NSAlert()
        alert.messageText = text.message
        alert.informativeText = text.information
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Replace").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    /// The question `askToReplaceStems` asks, naming up to five of the
    /// files.
    static func replaceStemsText(_ files: [URL], in folder: URL) -> (message: String, information: String) {
        let place = "\u{201C}\(folder.lastPathComponent)\u{201D}"
        let message = files.count == 1
            ? "Replace \u{201C}\(files[0].lastPathComponent)\u{201D} in \(place)?"
            : "Replace \(files.count) files in \(place)?"
        let shown = files.prefix(5).map { "\u{201C}\($0.lastPathComponent)\u{201D}" }
        let more = files.count > shown.count ? ", and \(files.count - shown.count) more" : ""
        let named = files.count == 1 ? "" : " (\(shown.joined(separator: ", "))\(more))"
        let information = "The stems take the names of files already in the folder\(named). Replacing them can't be undone; the folder's other files stay."
        return (message, information)
    }

    /// Asks whether to stop `jobs`; true on yes.
    static func askToStop(_ jobs: [Job], because reason: String) -> Bool {
        let alert = NSAlert()
        if jobs.count == 1 {
            alert.messageText = "Stop exporting \u{201C}\(jobs[0].destination.lastPathComponent)\u{201D}?"
        } else {
            alert.messageText = "Stop \(jobs.count) exports?"
        }
        let what = jobs.count == 1 ? "the export" : "the exports"
        alert.informativeText = "\(reason) stops \(what), and what is exported so far is deleted."
        // Return keeps the export going; stopping it takes a click or Tab.
        alert.addButton(withTitle: "Keep Exporting")
        let stop = alert.addButton(withTitle: "Stop Export")
        stop.hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    /// What the person chose in the Stop Export… question.
    enum StopChoice { case keepExporting, stopCurrent, stopAll }

    /// Asks whether to stop `current`, saying which of `queue` starts next;
    /// with exports waiting it offers to stop them all too.
    private static func askToStopCurrent(_ current: Job, before queue: [Job]) -> StopChoice {
        let text = stopText(for: current, queue: queue)
        let alert = NSAlert()
        alert.messageText = text.message
        alert.informativeText = text.information
        // Return keeps the export going; stopping it takes a click or Tab.
        alert.addButton(withTitle: "Keep Exporting")
        alert.addButton(withTitle: "Stop Export").hasDestructiveAction = true
        if !queue.isEmpty { alert.addButton(withTitle: "Stop All").hasDestructiveAction = true }
        switch alert.runModal() {
        case .alertSecondButtonReturn: return .stopCurrent
        case .alertThirdButtonReturn: return .stopAll
        default: return .keepExporting
        }
    }

    /// The Stop Export… question, and what it says happens next.
    static func stopText(for current: Job, queue: [Job]) -> (message: String, information: String) {
        let message = "Stop exporting \u{201C}\(current.destination.lastPathComponent)\u{201D}?"
        guard let next = queue.first else {
            return (message, "Stopping stops the export, and what is exported so far is deleted.")
        }
        let file = "\u{201C}\(next.destination.lastPathComponent)\u{201D}"
        let information = queue.count == 1
            ? "What is exported so far is deleted, and \(file), waiting in the queue, starts at once. Stop All takes it out of the queue too."
            : "What is exported so far is deleted, and \(file), next of the \(queue.count) waiting, starts at once. Stop All takes them all out of the queue too."
        return (message, information)
    }

    enum Outcome: Equatable {
        case finished(url: URL, report: String?)
        case failed(String)
        /// Stopped by the person, or by its project closing or the app quitting.
        case stopped(url: URL)
    }

    /// One export as it was asked for, with the project as it was then,
    /// so edits made while it waits don't change what it exports.
    struct Job: Identifiable {
        let id = UUID()
        let project: EditingProject
        let timelineID: UUID
        let timelineName: String
        let format: ExportFormat
        let loudness: LoudnessTarget
        let audioTracks: ExportAudioTracks
        let destination: URL
        /// Whether the movie keeps transparency; only a ProRes 4444 one
        /// does (`CompositionExporter.keepsTransparency`).
        var keepsTransparency = false
        /// For stems, the files already in the destination folder that the
        /// person agreed to replace; the export replaces no others.
        var replacing: [URL] = []
        /// For a movie, the ProRes copies of its clips, made before it
        /// starts writing (`ViewerCopies.makeAll`), which it draws from.
        var copies: ViewerCopyIndex?

        /// Every place the export writes: its destination, and for stems
        /// each stem's file in that folder, named as the exporter names them.
        var places: [URL] { Self.places(of: format, at: destination, project: project, timelineID: timelineID) }

        static func places(of format: ExportFormat, at url: URL, project: EditingProject, timelineID: UUID) -> [URL] {
            guard format == .wavStems else { return [url] }
            return [url] + AudioExport.stemFiles(project: project, timelineID: timelineID, named: project.name, in: url).map(\.url)
        }

        /// The project to export: as it was asked for, its package effects
        /// fitted to their packages as they are now
        /// (`EditingProject.fitPackageEffects`). A package changed while the
        /// job waited fitted the open project (`ProjectSession.fitPackageEffects`)
        /// but not this copy, and the renderer reads the package as it is.
        var projectToExport: EditingProject {
            var project = project
            project.fitPackageEffects()
            return project
        }
    }

    /// How one export ended.
    struct Ended: Identifiable, Equatable {
        let id = UUID()
        let timelineName: String
        let outcome: Outcome
    }

    /// Opens the window, or brings it to the front.
    func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Design.SheetWidth.standard, height: 300),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Export"
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        let host = NSHostingView(rootView: ExportView(export: self))
        // The window follows the content's height, which grows by a
        // finished export's report, a blocking note or the queue, up to
        // what the screen leaves; past that the content scrolls
        // (`SheetFrame.scrollsContent`). Preferred size alone left it at
        // its first height with the rest cut off.
        host.sizingOptions = [.minSize, .intrinsicContentSize, .maxSize]
        window.contentView = host
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.didClose() }
        }
        window.setFrameAutosaveName("Export")
        if window.frame.origin == .zero { window.center() }
        self.window = window
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.close()
    }

    /// Brings the editor forward, for Paste Changes shown over it.
    func showEditor() {
        editorWindow?.makeKeyAndOrderFront(nil)
    }

    /// Stops the export under way and drops those waiting.
    func cancel() {
        guard isRunning else { return }
        isStopping = true
        queue.removeAll()
        task?.cancel()
    }

    /// Stops the export under way once the person agrees to, and the next
    /// one waiting starts; or, with Stop All, the queue too.
    func confirmAndCancel() {
        guard let asked = current else { return }
        switch Self.askToStopCurrent(asked, before: queue) {
        case .keepExporting: break
        // The question keeps the main actor running: `asked` may have ended
        // meanwhile and the next started, which goes on (`stop`).
        case .stopCurrent: stop(asked.id)
        // Whatever runs now, and all that waits, as the person asked.
        case .stopAll: cancel()
        }
    }

    /// Stops the export `id` if it is still the one under way; the next one
    /// waiting starts. False when it has already ended.
    @discardableResult func stop(_ id: Job.ID) -> Bool {
        guard current?.id == id else { return false }
        task?.cancel()
        return true
    }

    /// Takes a waiting export out of the queue.
    func remove(_ id: Job.ID) {
        queue.removeAll { $0.id == id }
    }

    /// Shows `fraction` as the progress of the export `id`, if that is still
    /// the one under way: progress hops to the main actor, so the last hops
    /// of one export can land after the next has started at 0.
    func setProgress(_ fraction: Double, of id: Job.ID) {
        guard current?.id == id else { return }
        progress = fraction
    }

    /// Asks where to save, then exports `timelineID` of `project` there
    /// in the format and sound picked: now, or, while another export
    /// runs, once those queued before it end. `renderer` pauses
    /// meanwhile, and a ProRes 422 export reuses its renders.
    func run(project: EditingProject, timelineID: UUID, renderer: RenderScheduler) {
        // The export takes the project as it is now: say so when keyframes
        // it would show are still being written. Never a refusal, since an
        // expression may wait for good (no Python here).
        if let pending = project.keyframesStillComing(), !Self.askToExportAnyway(because: pending) { return }
        let format = format
        let timelineName = project.timeline(id: timelineID)?.name ?? timelineName
        // Read before the panel, which is modal but lets the queue run on:
        // exports that end while it is up must not count as a fresh start.
        let wasRunning = isRunning
        // A second export of the project is told apart by its timeline.
        let baseName = wasRunning && !timelineName.isEmpty ? "\(project.name) \(timelineName)" : project.name
        let suggested = format == .wavStems ? "\(baseName) Stems" : baseName
        // Never the name of one under way or waiting, which this one would
        // delete (`ExportDestinations`).
        let name = ExportDestinations.freeName(suggested, fileExtension: format.fileExtension, avoiding: Self.takenDestinations)
        guard let url = chooseDestination(name, format) else { return }
        // Read after the panel: exports may have ended while it was open.
        let places = Job.places(of: format, at: url, project: project, timelineID: timelineID)
        if let refusal = Self.refusal(saving: places, of: project) {
            tell("Couldn't Export", refusal)
            return
        }
        // A missing font or file is said now, not when the job's turn comes.
        do {
            try ExportPreflight.check(project, timelineID: timelineID)
        } catch {
            tell("Couldn't Export", ErrorAdvice.sentence(for: error))
            return
        }
        // Stems go into a folder that may hold files of their names: ask
        // before replacing any (code-review-notes.md, F72). The exporter
        // refuses to replace any other, such as one arriving while the job
        // waits.
        var replacing: [URL] = []
        if format == .wavStems {
            let stems = AudioExport.stemFiles(project: project, timelineID: timelineID, named: project.name, in: url)
            let existing = AudioExport.existingFiles(among: stems.map(\.url))
            if !existing.isEmpty {
                guard confirmReplacing(existing, url) else { return }
                replacing = existing
            }
        }

        // As the window's menus (`ExportView`) keep them.
        let defaults = UserDefaults.standard
        let job = Job(
            project: project,
            timelineID: timelineID,
            timelineName: timelineName,
            format: format,
            loudness: defaults.string(forKey: Preferences.exportLoudness).flatMap { LoudnessTarget(rawValue: $0) } ?? .asMixed,
            audioTracks: defaults.string(forKey: Preferences.exportAudioTracks).flatMap { ExportAudioTracks(rawValue: $0) } ?? .mix,
            destination: url,
            keepsTransparency: CompositionExporter.keepsTransparency(
                preset: format.movie ?? .proRes422, asked: defaults.bool(forKey: Preferences.exportKeepsTransparency)
            ),
            replacing: replacing
        )
        // What runs now decides start or queue (`add`); what ran when
        // Export… was clicked decides whether earlier outcomes clear.
        add(job, clearingOutcomes: !wasRunning, renderer: renderer)
    }

    /// Asks where to save an export in `format`, suggesting `name`: a file,
    /// or for stems a new folder. Nil when the person cancels.
    static func askWhereToSave(suggesting name: String, format: ExportFormat) -> URL? {
        let panel = NSSavePanel()
        switch format {
        case .proRes422, .proRes4444: panel.allowedContentTypes = [.quickTimeMovie]
        case .wavMix: panel.allowedContentTypes = [.wav]
        case .wavStems:
            // The name is a new folder's, with a file per layer in it.
            panel.message = "Stems are saved in a new folder with this name, one file for each layer with sound."
        }
        panel.nameFieldStringValue = name
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Starts `job`, or queues it while another export runs; `renderer`
    /// pauses until the last has ended. `clearingOutcomes` first drops how
    /// the exports before it ended: true for an export saved while none
    /// ran, even if one started or ended while its save panel was up.
    func add(_ job: Job, clearingOutcomes: Bool, renderer: RenderScheduler) {
        self.renderer = renderer
        if clearingOutcomes { outcomes = [] }
        if isRunning {
            queue.append(job)
        } else {
            renderer.setExporting(true)
            start(job)
        }
    }

    private func start(_ job: Job) {
        let cache = renderer?.cache
        let copies = renderer?.viewerCopies
        let masks = renderer?.subjectMasks
        progress = 0
        current = job
        let id = job.id
        task = Task {
            let progress: @Sendable (Double) -> Void = { fraction in
                Task { @MainActor in self.setProgress(fraction, of: id) }
            }
            let outcome: Outcome
            do {
                var job = job
                // Files can go while a job waits: checked again before
                // its copies and mattes, which can take minutes (F177).
                try ExportPreflight.check(job.projectToExport, timelineID: job.timelineID)
                if job.format.movie != nil {
                    try await ExportPreflight.checkFrames(job.projectToExport, timelineID: job.timelineID)
                }
                // A movie is drawn from the ProRes copies of its clips
                // (D14): those still missing are made first, at once, and
                // the bar shows them before the export itself.
                if job.format.movie != nil, let copies {
                    job.copies = try await copies.makeAll(for: job.projectToExport, playing: job.timelineID) { progress($0) }
                    progress(0)
                }
                // Subject Masks cut nothing until their mattes are made.
                if job.format.movie != nil, let masks {
                    try await masks.makeAll(for: job.projectToExport) { progress($0) }
                    progress(0)
                }
                let report = try await perform(job, cache, progress)
                outcome = .finished(url: job.destination, report: report)
            } catch is CancellationError {
                outcome = .stopped(url: job.destination)
            } catch {
                let cause = ExportPreflight.cause(of: error, in: job.projectToExport, timelineID: job.timelineID)
                outcome = .failed(ErrorAdvice.sentence(for: cause))
            }
            ended(job, outcome)
        }
    }

    /// Runs `job` with the app's exporters; what mastering did, as a sentence.
    nonisolated private static func write(
        _ job: Job, cache: RenderCache?, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> String? {
        let project = job.projectToExport
        // Only shown once the export is done.
        let report = ReportBox()
        let compressed = OSAllocatedUnfairLock(initialState: [String]())
        let url = job.destination
        switch job.format {
        case .proRes422, .proRes4444:
            try await CompositionExporter.export(
                project: project, timelineID: job.timelineID, preset: job.format.movie ?? .proRes422,
                loudness: job.loudness, audioTracks: job.audioTracks, transparency: job.keepsTransparency,
                to: url, cache: cache, viewerCopies: job.copies,
                progress: progress, onMastered: { report.value = $0 },
                onOriginalsRead: { names in compressed.withLock { $0 = names } }
            )
        case .wavMix:
            report.value = try await AudioExport.exportMix(
                project: project, timelineID: job.timelineID, loudness: job.loudness, to: url,
                progress: progress
            )
        case .wavStems:
            try await AudioExport.exportStems(
                project: project, timelineID: job.timelineID, named: project.name, in: url,
                replacing: job.replacing, progress: progress
            )
        }
        let notes = [report.value?.summary, compressedNote(for: compressed.withLock { $0 })].compactMap { $0 }
        return notes.isEmpty ? nil : notes.joined(separator: "\n\n")
    }

    /// What a finished export says of the clips `names`, whose compressed
    /// files it read for want of their ProRes copies; nil for none.
    nonisolated static func compressedNote(for names: [String]) -> String? {
        guard let first = names.first else { return nil }
        let what = names.count == 1
            ? "\u{201C}\(first)\u{201D} was read from its original, compressed file"
            : "\(names.count) clips were read from their original, compressed files (\(names.joined(separator: ", ")))"
        return "\(what), because no ProRes copy could be made. The project\u{2019}s disk may be too full. "
            + "Frames can be dropped or repeated there: make room and export again, or check those clips in the exported file."
    }

    /// Notes how `job` ended and starts the next one waiting, or, with
    /// none, lets rendering go on and shows how they all ended.
    private func ended(_ job: Job, _ outcome: Outcome) {
        task = nil
        isStopping = false
        outcomes.append(Ended(timelineName: job.timelineName, outcome: outcome))
        if !queue.isEmpty {
            start(queue.removeFirst())
            return
        }
        current = nil
        renderer?.setExporting(false)
        // Not when the last was stopped: by the person, in the window, or
        // by its project closing, which closed the window too.
        if case .stopped = outcome { return }
        announceEnd(self)
    }

    /// Shows `outcome` as if an export had ended, for a picture of the
    /// view (`UISnapshots`).
    func showOutcomeWithoutRunning(_ outcome: Outcome?, timelineName: String = "Main") {
        outcomes = outcome.map { [Ended(timelineName: timelineName, outcome: $0)] } ?? []
    }

    /// Shows `ended` as if those exports had ended, oldest first, for a
    /// picture of the view (`UISnapshots`).
    func showOutcomesWithoutRunning(_ ended: [Ended]) {
        outcomes = ended
    }

    /// Shows `current` under way, `progress` along, with `queue` waiting
    /// behind it, for a picture of the view (`UISnapshots`).
    func showQueueWithoutRunning(current: Job, progress: Double, queue: [Job]) {
        self.current = current
        self.progress = progress
        self.queue = queue
    }

    private func didClose() {
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = nil
        window = nil
    }
}

/// Hands the mastering report out of the export's callback.
private final class ReportBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: LoudnessMastering.Report?
    var value: LoudnessMastering.Report? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
