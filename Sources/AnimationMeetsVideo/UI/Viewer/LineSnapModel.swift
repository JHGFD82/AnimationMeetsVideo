import CoreGraphics
import CoreMedia
import SwiftUI

/// Runs Snap Mask to Lines (docs/mask-designer.md, "Snapping a mask to
/// lines"): reads the pictures, looks for the lines away from the main
/// thread, and writes the outlines found as one undo step. It works from the
/// effects panel's menus, the Mask Designer's and the viewer's tools alike.
@MainActor
@Observable
final class LineSnapModel {
    /// Which of the mask's shapes are snapped.
    enum Extent: Equatable, Sendable { case shown, everyKeyframe }

    /// A mask to snap, at the playhead.
    struct Job: Sendable {
        var effectID: UUID
        var clipID: UUID
        var timelineID: UUID
        var time: CMTime
        var extent = Extent.shown
    }

    /// How lines are looked for: what the tools' options say.
    struct Settings: Equatable, Sendable {
        var source = LineSnapTool.Source.automatic
        /// In the frame's pixels.
        var reach = LineSnapModel.reach(tracing: TraceTool.defaultReach)
        var edge = InkTrace.Edge.withLine
        var tuning = InkTrace.Tuning()

        @MainActor static var kept: Settings {
            let kept = UserDefaults.standard
            return Settings(
                source: kept.string(forKey: Preferences.snapLinesFrom).flatMap(LineSnapTool.Source.init(rawValue:)) ?? .automatic,
                reach: LineSnapModel.reach(tracing: TraceTool.held(kept.object(forKey: Preferences.traceReach) as? Double ?? TraceTool.defaultReach)),
                edge: TraceModel.edge, tuning: TraceModel.tuning
            )
        }
    }

    /// What was found.
    enum Outcome: Sendable {
        struct Found: Sendable {
            var paths: [(key: CMTime, path: FreePath)]
            var source: LineSnapTool.Source
            /// The share of the outlines moved onto lines, 0...1.
            var onLine: Double
            /// How many shapes were looked at.
            var asked: Int
        }

        case found(Found)
        case noOutline, noPicture, noLayersBelow, noLines
    }

    private(set) var isWorking = false
    @ObservationIgnored private var work: Task<Void, Never>?

    /// A drawn mask is nearer its lines than a pointer following them, so
    /// they are looked for less far than Trace's Reach.
    nonisolated static func reach(tracing reach: Double) -> Double { (reach * 2 / 3).rounded() }

    /// Snaps `job`'s mask in `project`, saying in `notice` what came of it.
    /// `willEdit` is called just before the change. Asked for again while it
    /// works, it does nothing.
    func snap(
        _ job: Job, in project: Binding<EditingProject>, copies: ViewerCopyIndex?, settings: Settings = .kept, notice: RefusalNotice = .shared,
        willEdit: @escaping () -> Void = {}
    ) {
        guard !isWorking else { return }
        let started = project.wrappedValue
        guard let shape = Self.shape(job, in: started) else { return }
        isWorking = true
        work = Task {
            let outcome = await Self.find(job, in: started, copies: copies, settings: settings)
            isWorking = false
            guard case .found(let found) = outcome else { return notice.tell(Self.refusal(outcome)) }
            // Drawn on, undone or gone meanwhile, it is left alone.
            guard Self.shape(job, in: project.wrappedValue) == shape else {
                return notice.tell("The mask was changed while its lines were being found, so it was left as it is.")
            }
            let edited = LineSnapTool.project(
                project.wrappedValue, with: found.paths, of: job.effectID, ofClip: job.clipID, in: job.timelineID
            )
            willEdit()
            project.wrappedValue = edited
            notice.report(Self.report(found))
        }
    }

    /// Waits for what is under way, for tests.
    func settle() async { await work?.value }

    private static func shape(_ job: Job, in project: EditingProject) -> EffectControl? {
        project.clipAndLayer(job.clipID, in: job.timelineID)?.clip.effect(id: job.effectID)?.control(.path)
    }

    // MARK: Finding

    /// One picture's lines, for every moment asked about.
    private struct Tried: Sendable {
        var source: LineSnapTool.Source
        var paths: [(key: CMTime, path: FreePath)] = []
        var fit = 0.0
        var onLine = 0.0
    }

    nonisolated static func find(_ job: Job, in project: EditingProject, copies: ViewerCopyIndex?, settings: Settings) async -> Outcome {
        let moments = LineSnapTool.moments(
            of: job.effectID, ofClip: job.clipID, in: job.timelineID, of: project, at: job.time, everyKeyframe: job.extent == .everyKeyframe
        )
        guard !moments.isEmpty else { return .noOutline }
        var pictures: [(source: LineSnapTool.Source, picture: MaskPicture)] = []
        if settings.source != .below, let own = MaskPicture(before: job.effectID, ofClip: job.clipID, in: job.timelineID, of: project, copies: copies) {
            pictures.append((.clip, own))
        }
        if settings.source != .clip, let below = MaskPicture(under: job.clipID, in: job.timelineID, of: project, copies: copies) {
            pictures.append((.below, below))
        }
        guard !pictures.isEmpty else { return settings.source == .below ? .noLayersBelow : .noPicture }
        var tried: [Tried] = [], hasRead = false
        for (source, picture) in pictures {
            var found = Tried(source: source)
            for moment in moments {
                // One picture at a time: a mask can have a great many.
                guard let image = await picture.image(at: moment.time) else { continue }
                hasRead = true
                guard let snapped = LineSnapping(image, tuning: settings.tuning).snapped(
                    moment.outline(in: source), reach: settings.reach, side: moment.side(for: source, edge: settings.edge)
                ), let kept = moment.kept(snapped.path, from: source) else { continue }
                found.paths.append((moment.key, kept))
                found.fit += snapped.fit / Double(moments.count)
                found.onLine += snapped.onLine
            }
            guard !found.paths.isEmpty else { continue }
            found.onLine /= Double(found.paths.count)
            tried.append(found)
        }
        guard hasRead else { return .noPicture }
        guard let best = LineSnapTool.better(of: tried.map { ($0.source, $0.fit) }).flatMap({ source in tried.first { $0.source == source } }) else { return .noLines }
        return .found(.init(paths: best.paths, source: best.source, onLine: best.onLine, asked: moments.count))
    }

    // MARK: Saying so

    static func refusal(_ outcome: Outcome) -> String {
        switch outcome {
        case .noOutline: "The mask has no closed path here to snap. Close its path, or move the playhead to where it has one."
        case .noPicture: "The picture here can\u{2019}t be read, so no lines can be found in it."
        case .noLayersBelow: "Nothing shows on the layers below this clip here. Set Lines From to This Clip or Automatic in the pen\u{2019}s Tool Options."
        case .noLines, .found: "No drawn lines were found near the mask. To look farther from it, raise Reach in the Tool Options."
        }
    }

    static func report(_ found: Outcome.Found) -> String {
        let whose = found.source == .below ? "the layers below" : "this clip"
        let percent = Int((found.onLine * 100).rounded())
        let what = found.asked > 1 ? "\(found.paths.count) of \(found.asked) keyframes snapped" : "Mask snapped"
        let rest = percent >= 99 ? "" : " \(percent)% of the outline is on them; the rest is as you drew it."
        return "\(what) to the lines of \(whose)." + rest
    }
}

/// Does what a viewer tool's options ask of Snap Mask to Lines, whatever the
/// tool: on the Path Mask `LineSnapTool.aim` finds, at the playhead.
struct LineSnapRequests: View {
    let source: ViewerHandlesSource
    @Environment(ProjectState.self) private var projectState: ProjectState?
    @Environment(\.projectHistory) private var history

    var body: some View {
        Color.clear
            .accessibilityHidden(true)
            .onChange(of: source.state.snapRequest) { _, extent in
                guard let extent else { return }
                source.state.snapRequest = nil
                snap(extent)
            }
    }

    private func snap(_ extent: LineSnapModel.Extent) {
        let project = source.project.wrappedValue
        let setting = PenTool.Setting(
            timelineID: source.timelineID, time: source.playhead.time, selection: source.selection,
            selectedEffectID: source.effectsState.selectedEffectID, shownUpTo: source.effectsState.showUpTo?.effectID,
            locked: projectState?.lockedClipIDs ?? [], designedMask: source.designedMask
        )
        switch LineSnapTool.aim(in: project, setting, pen: source.state.pen.target) {
        case .locked: if let projectState { projectState.onRefused(.lockedClip) } else { ClipLockRefusal.signal() }
        case .driven: RefusalNotice.shared.tell(RefusalReason.drivenControl)
        case .noMask: RefusalNotice.shared.tell("Select a clip with a Path Mask to snap.")
        case .noOutline: RefusalNotice.shared.tell(LineSnapModel.refusal(.noOutline))
        case .several: RefusalNotice.shared.tell("There is more than one Path Mask here. Pick the one to snap in the effects panel.")
        case .mask(let target):
            // A trace under way is of the outline as it was.
            source.state.trace.drop()
            // Shown as the one picked, which it may not have been.
            if source.effectsState.selectedEffectID != target.effectID { source.effectsState.select(effect: target.effectID) }
            source.effectsState.lineSnap.snap(
                .init(effectID: target.effectID, clipID: target.clipID, timelineID: source.timelineID, time: setting.time, extent: extent),
                in: source.project, copies: source.state.copies()
            ) { history?.nameNextStep("Snap Mask to Lines") }
        }
    }
}
