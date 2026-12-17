import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// A project with something to export: a job's frames are looked at before
/// its exporter starts, and an empty timeline is refused there.
@MainActor
func projectToExport(side: Double = 1080, looks: [String] = []) -> EditingProject {
    var project = EditingProject.empty
    let t = project.rootTimelineID
    project.timelines[0].frameSize = CGSize(width: side, height: side)
    if let shape = project.addShapeLayer(.ellipse, to: t, duration: CMTime(value: 1, timescale: 1)) {
        for look in looks { _ = project.addEffect(EffectKind(package: look), toClip: shape.clipID, in: t) }
    }
    return project
}

/// A job exporting `project`'s root timeline, as `ExportWindow.run`
/// builds one once the save panel answers `file`.
@MainActor
func exportJob(_ timeline: String = "Main", as format: ExportFormat = .proRes422, to file: String,
               project: EditingProject = projectToExport()) -> ExportWindow.Job {
    ExportWindow.Job(
        project: project, timelineID: project.rootTimelineID, timelineName: timeline, format: format,
        loudness: .asMixed, audioTracks: .mix, destination: URL(filePath: "/tmp/amv-export-tests/\(file)")
    )
}

/// Stands in for the exporters behind `ExportWindow.perform`: each
/// export runs until the test finishes, fails or stops it, and writes
/// nothing, so a queue can be stepped through one export at a time.
@MainActor
final class StandInExports {
    private enum Ending { case finish(String?), fail(String) }
    private struct Failure: LocalizedError { let errorDescription: String? }

    /// The jobs started, in order, as `perform` was given them.
    private(set) var started: [ExportWindow.Job] = []
    private var endings: [ExportWindow.Job.ID: Ending] = [:]
    private var progress: [ExportWindow.Job.ID: @Sendable (Double) -> Void] = [:]
    /// How many of its polls each export has waited out: a poll begun
    /// after it was stopped throws instead.
    private(set) var polls: [ExportWindow.Job.ID: Int] = [:]
    /// The exports whose stand-in has returned or thrown.
    private(set) var ended: Set<ExportWindow.Job.ID> = []

    func hasStarted(_ id: ExportWindow.Job.ID) -> Bool { started.contains { $0.id == id } }
    func finish(_ id: ExportWindow.Job.ID, report: String? = nil) { endings[id] = .finish(report) }
    func fail(_ id: ExportWindow.Job.ID, _ message: String) { endings[id] = .fail(message) }
    /// Reports `fraction` as export `id` does, even after it has ended,
    /// as a last progress hop can.
    func report(_ fraction: Double, from id: ExportWindow.Job.ID) { progress[id]?(fraction) }

    func run(_ job: ExportWindow.Job, progress: @escaping @Sendable (Double) -> Void) async throws -> String? {
        started.append(job)
        self.progress[job.id] = progress
        defer { ended.insert(job.id) }
        while true {
            switch endings[job.id] {
            case .finish(let report): return report
            case .fail(let message): throw Failure(errorDescription: message)
            // Throws CancellationError once the export is stopped.
            case nil:
                try await Task.sleep(for: .milliseconds(2)) // real time: polls the export's state, as waitUntil does
                polls[job.id, default: 0] += 1
            }
        }
    }
}

/// An Export window whose exporters, save panel, alerts and end
/// announcement are stood in for, so its queue runs in a test with no
/// window, panel, alert or file.
@MainActor
final class ExportQueueHarness {
    let export = ExportWindow()
    /// Held here, since the window keeps the editor's renderer weakly.
    let renderer = RenderScheduler()
    let exports = StandInExports()
    /// How often the window was brought back as the exports ended.
    private(set) var announced = 0
    /// The names the save panel was offered, in order.
    private(set) var suggestedNames: [String] = []
    /// The messages of the alerts Export… would have shown, in order.
    private(set) var told: [String] = []
    /// What the save panel answers, given the name it suggests; nil is Cancel.
    var answerSavePanel: (String) -> URL? = { _ in
        Issue.record("A save panel was not expected")
        return nil
    }
    /// The files each Replace question about stems named, in order.
    private(set) var askedToReplace: [[URL]] = []
    /// What the Replace question about stems answers; true is Replace.
    var answerReplace: ([URL]) -> Bool = { _ in
        Issue.record("A question about replacing stems was not expected")
        return false
    }

    init() {
        // Its own, so `ExportWindow.running(packageURL:)` finds only it.
        export.packageURL = URL(filePath: "/tmp/amv-export-tests-\(UUID().uuidString).amv")
        export.perform = { [exports] job, _, progress in try await exports.run(job, progress: progress) }
        export.announceEnd = { [weak self] _ in self?.announced += 1 }
        export.tell = { [weak self] _, message in self?.told.append(message) }
        export.chooseDestination = { [weak self] name, _ in
            guard let self else { return nil }
            suggestedNames.append(name)
            return answerSavePanel(name)
        }
        export.confirmReplacing = { [weak self] files, _ in
            guard let self else { return false }
            askedToReplace.append(files)
            return answerReplace(files)
        }
    }

    /// Adds `job` as Export… does once its save panel answers.
    func add(_ job: ExportWindow.Job) {
        export.add(job, clearingOutcomes: !export.isRunning, renderer: renderer)
    }

    /// Clicks Export… for `project`'s root timeline.
    func run(_ project: EditingProject = .empty) {
        export.run(project: project, timelineID: project.rootTimelineID, renderer: renderer)
    }

    /// Waits for `condition`, as the queue moves on between main-actor turns.
    func settle(
        _ what: String = "the export queue", sourceLocation: SourceLocation = #_sourceLocation,
        _ condition: () -> Bool
    ) async throws {
        try await waitUntil(what, every: .milliseconds(2), sourceLocation: sourceLocation, condition)
    }

    /// Waits until export `id` has waited out a whole poll begun after
    /// now, or has ended: had it been stopped by now, it ends. What follows
    /// checks which.
    func pollOnce(_ id: ExportWindow.Job.ID, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let from = exports.polls[id, default: 0]
        try await settle("the export to poll again or end", sourceLocation: sourceLocation) {
            exports.polls[id, default: 0] >= from + 2 || exports.ended.contains(id)
        }
    }

    /// Stops whatever runs and waits for it to end. Every test ends with
    /// this, so no stand-in export keeps polling.
    func stopAll(sourceLocation: SourceLocation = #_sourceLocation) async throws {
        export.cancel()
        try await settle("the exports to stop", sourceLocation: sourceLocation) { !export.isRunning }
    }
}
