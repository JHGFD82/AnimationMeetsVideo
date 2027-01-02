import CoreMedia
import Foundation
import Observation
import QuartzCore

/// Renders the viewed timeline's segments into the render cache in the
/// background, one at a time, only while the timeline is idle: any edit,
/// scrub, playback or export stops the render in progress, and rendering resumes
/// after `idleSeconds` (two) of quiet, starting at the playhead. It also waits while the Mac is hot or in
/// Low Power Mode. A finished render bumps `finishedCount`, so the viewer
/// rebuilds and plays it. `renderNow` skips the wait and tries failed
/// pieces again.
@MainActor
@Observable
final class RenderScheduler {
    struct ActiveRender {
        var key: String
        var progress: Double
    }

    enum State: Equatable {
        case pending, rendered, failed
        case rendering(Double)
    }

    /// The viewed timeline's segments, in order.
    private(set) var segments: [RenderSegment] = [] {
        didSet { refreshClipProgress() }
    }
    /// Keys whose render is in the cache.
    private(set) var rendered: Set<String> = [] {
        didSet { refreshClipProgress() }
    }
    private(set) var active: ActiveRender? {
        didSet {
            // As a render goes on only its own clips' progress changes.
            if let active, active.key == oldValue?.key {
                refreshClipProgress(ofSegmentsKeyed: active.key)
            } else {
                refreshClipProgress()
            }
        }
    }
    private(set) var finishedCount = 0

    /// ProRes copies of the clips the project's timelines use, which the
    /// viewer, renders and export draw from (D14), in the same package.
    /// Renders wait until they are made.
    let viewerCopies = ViewerCopies()
    /// The subject mattes Subject Mask effects cut with, made in the
    /// background from the copies (docs/subject-mask.md). Renders wait
    /// until they are made.
    let subjectMasks = SubjectMaskMaker()

    init() {
        // Mattes are made from the ProRes copies, as they are drawn: a
        // scene waiting for its copy starts once it is made.
        subjectMasks.copies = { [viewerCopies] in viewerCopies.index }
        viewerCopies.alsoWanted = { project, tracks in SubjectMaskMaker.copiesWanted(in: project, sceneTracks: tracks) }
        viewerCopies.onIndexChanged = { [weak subjectMasks] in subjectMasks?.copiesChanged() }
        viewerCopies.onUnmadeChanged = { [weak self] in self?.noteProcessing() }
    }

    /// The clips of the timeline shown that the viewer doesn't draw from
    /// their footage's ProRes copy yet (`FootageProcessing`): the copy
    /// isn't made, or the viewer's item was built before it was. The
    /// viewer covers them with a notice and the timeline marks them from
    /// the moment the viewer is asked to show them, before it has built
    /// them from the original, until its item reads each one's copy.
    private(set) var processing: [ProcessingSpan] = []
    /// The first frames of those the viewer's notice came to, blurred,
    /// behind it; each dropped once its clip is drawn from its copy.
    let processingPosters = ProcessingPosters()
    /// The project and timeline the viewer was last asked to show, which
    /// `processing` is of: newer than `project` while it builds.
    @ObservationIgnored private var asked: (project: EditingProject, timelineID: UUID)?
    /// The copies the viewer's item reads; nil until it has one.
    @ObservationIgnored private var shownCopies: ViewerCopyIndex?

    func noteRequested(project: EditingProject, timelineID: UUID) {
        asked = (project, timelineID)
        // Starts the copies it needs now, not once the original is built.
        viewerCopies.update(project: project)
        noteProcessing()
    }

    /// The viewer's notice covers it for `span`: its copy is made next,
    /// and its poster read.
    func noticeShown(_ span: ProcessingSpan) {
        processingPosters.show(span)
        if let poster = span.poster { viewerCopies.showing(poster.url, at: poster.time) }
    }

    func noteShown(copies: ViewerCopyIndex?) {
        shownCopies = copies
        noteProcessing()
    }

    private func noteProcessing() {
        let now = asked.map {
            FootageProcessing.spans(
                in: $0.project, timelineID: $0.timelineID,
                unmade: viewerCopies.unmade, unshown: viewerCopies.unshown(in: shownCopies)
            )
        } ?? []
        guard now != processing else { return }
        processing = now
        processingPosters.keep(now)
    }

    /// The package whose cache is used; nil stops rendering.
    var packageURL: URL? {
        didSet {
            guard packageURL != oldValue else { return }
            viewerCopies.packageURL = packageURL
            // The viewer's item read the other package's copies.
            shownCopies = nil
            job?.cancel()
            look?.cancel()
            look = nil
            onDisk = []
            prunesNext = false
            segments = []
            rendered = []
            failed = [:]
            isForced = false
            survey?.cancel()
            survey = nil
            if let packageURL { RenderCache(packageURL: packageURL).removePartials() }
        }
    }

    /// The project's undo history, whose steps decide which renders are
    /// still used (`RenderUse`); without it nothing is pruned.
    @ObservationIgnored weak var history: ProjectHistory?
    /// Plans every timeline of the package once, so pruning knows the
    /// renders of those no window has shown.
    @ObservationIgnored private var survey: Task<Void, Never>?

    var cache: RenderCache? { packageURL.map(RenderCache.init(packageURL:)) }

    /// How long the timeline must be quiet before rendering starts.
    @ObservationIgnored var idleSeconds = 2.0

    typealias Render = @Sendable (RenderSegment, ComposedTimeline, RenderCache, @escaping @Sendable (Double) -> Void) async throws -> Void

    /// What renders one segment; a test can hold a render open to stop it
    /// partway, which a real render may finish too soon for.
    @ObservationIgnored var render: Render = { segment, composed, cache, progress in
        try await SegmentRenderer.render(segment, from: composed, into: cache, progress: progress)
    }

    @ObservationIgnored private var project: EditingProject?
    @ObservationIgnored private var timelineID: UUID?
    /// Bumped by every `update`, so work planned from an older project is dropped.
    @ObservationIgnored private var planVersion = 0
    @ObservationIgnored private var exportBuild: (version: Int, composed: ComposedTimeline)?
    @ObservationIgnored private var lastActivity = CACurrentMediaTime()
    @ObservationIgnored private var isPlaying = false
    /// Set while an export runs (`setExporting`), which rendering waits for.
    @ObservationIgnored private(set) var isExporting = false
    /// A value is being dragged with the mouse held: however long the pointer
    /// rests, nothing renders until it is let go.
    @ObservationIgnored private var isInteracting = false
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var job: Task<Void, Error>?
    /// Keys that couldn't be rendered, with why, so they aren't tried again
    /// and again; shown on the timeline until `renderNow` tries them again.
    private(set) var failed: [String: String] = [:] {
        didSet { refreshClipProgress() }
    }
    /// The progress of each clip a view has asked about, by clip. Not
    /// watched itself: each cell is, by the one view that reads it.
    @ObservationIgnored private(set) var clipProgress: [UUID: ClipRenderProgress] = [:]
    /// Every clip's progress as last worked out, asked about or not, for a
    /// new cell to start from. Not watched: worked out as a clip's block was
    /// first drawn, it had the block watch the whole plan, and the first
    /// plan after a project opened redrew every block (F188 in
    /// docs/code-review-notes.md).
    @ObservationIgnored private var clipFractions: [UUID: Double] = [:]
    /// Set by `renderNow`: render without waiting for the timeline to be
    /// quiet, until it is all rendered or something is edited or played.
    private(set) var isForced = false

    /// Takes the plan from the viewer's latest build of `project`; nil
    /// when the viewer plans nothing (Show Up to Here), which says nothing
    /// of the renders the timeline uses.
    func update(project: EditingProject, timelineID: UUID, segments: [RenderSegment]?) {
        // Asked again at each build: it costs a look at the disk.
        for key in unfitted { failed[key] = nil }
        unfitted = []
        viewerCopies.update(project: project)
        subjectMasks.update(project: project)
        self.project = project
        self.timelineID = timelineID
        asked = (project, timelineID)
        noteProcessing()
        self.segments = segments ?? []
        planVersion += 1
        exportBuild = nil
        // As last seen, until the folder has been looked at again.
        if packageURL != nil { rendered = Self.keys(of: self.segments).intersection(onDisk) }
        if let active, !pending.contains(where: { $0.key == active.key }) {
            job?.cancel()
        }
        if let segments, let packageURL, let history {
            RenderUse.of(package: packageURL).plan(
                Self.keys(of: segments), timelineID: timelineID,
                landed: !history.isHoldingChanges, step: history.stepsRegistered
            )
            prunesNext = true
        }
        lookAtFolder()
        startWorkerIfNeeded()
    }

    /// The finished renders in the cache's folder as last seen, with those
    /// finished since.
    @ObservationIgnored private var onDisk: Set<String> = []
    /// The look at the folder under way in the background. No render starts
    /// until it is done, or one already there could be made again.
    @ObservationIgnored private var look: Task<Void, Never>?
    /// Whether the renders nothing uses go once the folder is looked at.
    @ObservationIgnored private var prunesNext = false

    /// Lists the cache's folder in the background, then takes which of the
    /// plan's renders are there and prunes the rest. Asking for each piece's
    /// file, and listing the folder to prune it, held the main thread up at
    /// every edit (F242 in docs/code-review-notes.md).
    private func lookAtFolder() {
        guard look == nil, let cache else { return }
        let version = planVersion, finished = finishedCount
        look = Task { [weak self] in
            let keys = await Task.detached(priority: .utility) { cache.finishedKeys() }.value
            // Cancelled as the package is let go of.
            guard let self, !Task.isCancelled else { return }
            self.look = nil
            // Planned or rendered since: what was seen may be older.
            guard version == self.planVersion, finished == self.finishedCount else { return self.lookAtFolder() }
            self.onDisk = keys
            let rendered = Self.keys(of: self.segments).intersection(keys)
            if rendered != self.rendered { self.rendered = rendered }
            if self.prunesNext {
                self.prunesNext = false
                self.prune()
            }
            self.startWorkerIfNeeded()
        }
    }

    private static func keys(of segments: [RenderSegment]) -> Set<String> {
        segments.reduce(into: Set<String>()) { $0.formUnion($1.renderKeys) }
    }

    /// Deletes the renders neither the project nor its last undo step
    /// uses, once every timeline's are known; not during an export, which
    /// may read one of a timeline being edited.
    private func prune() {
        guard let packageURL, let cache, history != nil, !isExporting else { return }
        let use = RenderUse.of(package: packageURL)
        switch use.survey {
        case .done: break
        case .notStarted: return startSurvey(of: use)
        case .running, .failed: return
        }
        var keeping = use.kept
        if let active { keeping.insert(active.key) }
        // Chosen and deleted here, against the plans as they are now, not in
        // a task: one that ran late would keep an older plan's renders and
        // delete a newer one's. Only the listing is made in the background.
        let unused = onDisk.subtracting(keeping)
        cache.remove(unused)
        onDisk.subtract(unused)
    }

    private func startSurvey(of use: RenderUse) {
        use.survey = .running
        survey = Task { [weak self] in
            guard let self else { return use.survey = .notStarted }
            await self.plan(everyTimelineInto: use)
            self.survey = nil
            if use.survey == .done {
                self.prunesNext = true
                self.lookAtFolder()
            }
        }
    }

    /// Plans each timeline of the project as the viewer would, into `use`.
    private func plan(everyTimelineInto use: RenderUse) async {
        // Keys say which copies and mattes are read, so like renders the
        // survey waits until they are made.
        while !Task.isCancelled, !(viewerCopies.isSettled && subjectMasks.isSettled) {
            try? await Task.sleep(for: .milliseconds(250))
        }
        guard !Task.isCancelled, let project else { return use.survey = .notStarted }
        let copies = viewerCopies.index
        for timeline in project.timelines {
            do {
                let composed = try await CompositionExporter.buildComposedTimeline(
                    for: project, timelineID: timeline.id, forPreview: true, viewerCopies: copies, planningWith: cache
                )
                use.surveyed(Self.keys(of: composed.segments), timelineID: timeline.id)
            } catch CompositionError.emptyTimeline {
                use.surveyed([], timelineID: timeline.id)
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return use.survey = .notStarted }
                NSLog("Not pruning renders: couldn't plan a timeline (%@)", ErrorAdvice.chain(of: error))
                return use.survey = .failed
            }
        }
        use.survey = .done
    }

    /// An edit or scrub: stops the render in progress and restarts the wait.
    func noteActivity() {
        lastActivity = CACurrentMediaTime()
        isForced = false
        job?.cancel()
    }

    /// Renders what still needs it now, starting at the playhead, without
    /// waiting for two seconds of quiet, a cool Mac or Low Power Mode to
    /// end, and tries again the pieces that failed. Playing, exporting or
    /// any edit or scrub still stops it.
    func renderNow() {
        failed = [:]
        isForced = true
        startWorkerIfNeeded()
    }

    /// The renders not made because the disk is too full (`CacheSpace`),
    /// marked failed until the next build or Render Now.
    @ObservationIgnored private var unfitted: Set<String> = []
    /// The bytes free on the disk a folder is on; stood in for by tests.
    @ObservationIgnored var freeSpace: (URL) -> Int64? = CacheSpace.free(at:)

    /// Whether the last look at the disk left renders or copies unmade.
    var isShortOfSpace: Bool { viewerCopies.isShortOfSpace || rendersAreShortOfSpace }
    private var rendersAreShortOfSpace = false

    /// Whether `renderNow` has anything to do.
    var canRenderNow: Bool { packageURL != nil && segments.contains { $0.needsRender && !$0.isRendered(in: rendered) } }

    func setPlaying(_ playing: Bool) {
        isPlaying = playing
        viewerCopies.setPlaying(playing)
        subjectMasks.setPlaying(playing)
        noteActivity()
    }

    /// A drag holding the mouse starts or ends. Starting stops the render in
    /// progress at once, not at the first step that changes the picture, so
    /// it doesn't compete with the first frames; the two seconds of quiet
    /// count from the drag's end.
    func setInteracting(_ interacting: Bool) {
        isInteracting = interacting
        noteActivity()
    }

    /// An export needs the machine, so rendering waits until it's done.
    func setExporting(_ exporting: Bool) {
        isExporting = exporting
        noteActivity()
    }

    /// Where the playhead is parked; rendering starts from there.
    @ObservationIgnored var playhead: CMTime = .zero

    /// Segments still to render, each key once: from the playhead to the
    /// end first, since that is what plays next, then the rest in order.
    var pending: [RenderSegment] {
        var seen: Set<String> = []
        let waiting = segments.filter { segment in
            segment.needsRender && !segment.isRendered(in: rendered) && failed[segment.key] == nil
                && seen.insert(segment.key).inserted
        }
        let ahead = waiting.filter { $0.range.end > playhead }
        return ahead + waiting.filter { $0.range.end <= playhead }
    }

    func state(of segment: RenderSegment) -> State? {
        guard segment.needsRender else { return nil }
        if segment.isRendered(in: rendered) { return .rendered }
        if let active, active.key == segment.key { return .rendering(active.progress) }
        if failed[segment.key] != nil { return .failed }
        return .pending
    }

    /// How much of what `clipID` takes part in is rendered, while some of
    /// it still isn't; nil when it needs no rendering or all is done.
    func progress(forClip clipID: UUID) -> Double? {
        var total = 0.0, done = 0.0
        for segment in segments where segment.needsRender && segment.clipIDs.contains(clipID) {
            let length = segment.range.duration.seconds
            total += length
            switch state(of: segment) {
            case .rendered: done += length
            case .rendering(let fraction): done += length * fraction
            default: break
            }
        }
        guard total > 0, done < total else { return nil }
        return done / total
    }

    /// `progress(forClip:)` kept up to date in a cell of its own. A view
    /// reading `progress(forClip:)` watches every segment's state, and so
    /// is redrawn as any clip's render goes on; reading this cell, it is
    /// redrawn only when the clip's own progress changes.
    func progressCell(forClip clipID: UUID) -> ClipRenderProgress {
        if let cell = clipProgress[clipID] { return cell }
        let cell = ClipRenderProgress(value: clipFractions[clipID])
        clipProgress[clipID] = cell
        return cell
    }

    /// Works out every clip's progress again, in one pass over the segments.
    private func refreshClipProgress() {
        var totals: [UUID: (total: Double, done: Double)] = [:]
        for segment in segments where segment.needsRender {
            let length = segment.range.duration.seconds
            let done: Double = switch state(of: segment) {
            case .rendered: length
            case .rendering(let fraction): length * fraction
            default: 0
            }
            for clipID in segment.clipIDs {
                totals[clipID, default: (0, 0)].total += length
                totals[clipID, default: (0, 0)].done += done
            }
        }
        clipFractions = totals.compactMapValues { $0.total > 0 && $0.done < $0.total ? $0.done / $0.total : nil }
        for (clipID, cell) in clipProgress { cell.update(clipFractions[clipID]) }
    }

    /// Works out again the progress of the clips in the segments with `key`.
    private func refreshClipProgress(ofSegmentsKeyed key: String) {
        for segment in segments where segment.key == key {
            for clipID in segment.clipIDs {
                clipFractions[clipID] = progress(forClip: clipID)
                clipProgress[clipID]?.update(clipFractions[clipID])
            }
        }
    }

    private var isIdle: Bool {
        guard !isPlaying, !isExporting, !isInteracting else { return false }
        if isForced { return true }
        let thermal = ProcessInfo.processInfo.thermalState
        return CACurrentMediaTime() - lastActivity >= idleSeconds
            && thermal != .serious && thermal != .critical
            && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    private func startWorkerIfNeeded() {
        guard worker == nil, look == nil, packageURL != nil, !pending.isEmpty else { return }
        worker = Task { [weak self] in
            await self?.work()
            self?.worker = nil
        }
    }

    private func work() async {
        while !Task.isCancelled {
            guard let cache, let next = pending.first else {
                isForced = false
                return
            }
            // A render is drawn from the clips' copies, so it waits for
            // them rather than draw from the originals and be drawn again;
            // so too for subject mattes, without which nothing is cut.
            guard look == nil, isIdle, viewerCopies.isSettled, subjectMasks.isSettled else {
                try? await Task.sleep(for: .milliseconds(250))
                continue
            }
            // A render is at most `RenderSegment.maxFrames` frames, far
            // less than the reserve, so one look before each is enough.
            let hasRoom = (packageURL.flatMap(freeSpace) ?? .max) > CacheSpace.reserve
            if rendersAreShortOfSpace == hasRoom { rendersAreShortOfSpace = !hasRoom }
            guard hasRoom else {
                for segment in pending {
                    unfitted.insert(segment.key)
                    failed[segment.key] = ErrorAdvice.sentence(for: CacheSpace.shortage())
                }
                continue
            }
            let version = planVersion, package = packageURL
            do {
                let composed = try await exportComposition()
                // The project may have changed while it was being built.
                guard version == planVersion, isIdle, pending.contains(where: { $0.key == next.key }) else { continue }
                // Drawn at full size, as an export is. Only this stretch:
                // the rest of the timeline may be fine.
                try FrameMemory.check(composed, in: next.range)
                active = ActiveRender(key: next.key, progress: 0)
                let report: @Sendable (Double) -> Void = { [weak self] fraction in
                    Task { @MainActor in
                        guard let self, self.active?.key == next.key else { return }
                        self.active?.progress = fraction
                    }
                }
                let render = self.render
                let job = Task.detached(priority: .utility) {
                    try await render(next, composed, cache, report)
                }
                self.job = job
                try await job.value
                if packageURL == package {
                    onDisk.insert(next.key)
                    rendered.insert(next.key)
                }
                finishedCount += 1
                // Sized up in the background, since the folder is rarely
                // over; chosen and deleted here, as `prune` does.
                let bytes = await Task.detached(priority: .utility) { cache.finishedBytes() }.value
                if bytes > RenderCache.defaultLimit, packageURL == package {
                    cache.evict(keeping: Self.keys(of: segments))
                    lookAtFolder()
                }
            } catch is CancellationError {
            } catch {
                NSLog("Couldn't render a segment (%@): %@", next.key, ErrorAdvice.chain(of: error))
                failed[next.key] = error.localizedDescription
            }
            active = nil
            job = nil
        }
    }

    /// The timeline built for export, which renders are drawn from, made
    /// once per plan.
    private func exportComposition() async throws -> ComposedTimeline {
        if let exportBuild, exportBuild.version == planVersion { return exportBuild.composed }
        guard let project, let timelineID else { throw CancellationError() }
        let version = planVersion
        let composed = try await CompositionExporter.buildComposedTimeline(
            for: project, timelineID: timelineID, viewerCopies: viewerCopies.index
        )
        if version == planVersion { exportBuild = (version, composed) }
        return composed
    }
}

/// How much of one clip is rendered, while some of it still isn't (see
/// `RenderScheduler.progressCell(forClip:)`); nil when it needs no
/// rendering or all is done.
@MainActor
@Observable
final class ClipRenderProgress {
    private(set) var value: Double?

    init(value: Double?) {
        self.value = value
    }

    /// Sets the value, telling its view only when it changed.
    func update(_ value: Double?) {
        if self.value != value { self.value = value }
    }
}
