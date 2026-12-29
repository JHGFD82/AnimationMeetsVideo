import AppKit
import AVFoundation
import CoreMedia
import Observation

/// A timeline as the browser shows it: its composition, built once for
/// each change to what it draws, which its filmstrip's pictures are made
/// from and which skimming it plays; a pattern's, of the pattern finished
/// (`EditingProject.showing`). See docs/browser.md, "Timelines".
@MainActor
final class TimelinePreview {
    let timelineID: UUID
    /// What it was built from: the composition key of the timelines it is
    /// drawn from (`EditingProject.timelinesDrawn(from:)`), so an edit to
    /// any other timeline leaves it alone.
    let key: CompositionKey
    /// The ProRes copies it is read from, of the files it shows.
    let copies: ViewerCopyIndex
    let frameSize: CGSize
    let duration: CMTime
    /// The volumes and pans its sound plays through, kept current by
    /// `TimelinePreviews` without rebuilding it, as the editor's are.
    let curves: MixCurves

    private let build: Task<ComposedTimeline?, Never>
    private var generators: [Int: AVAssetImageGenerator] = [:]
    /// The pictures made, kept until there are too many or memory runs
    /// short (`PictureCache`): about sixteen megabytes' worth, some hundreds
    /// of a filmstrip's frames.
    private let pictures = PictureCache(pixelLimit: 4_000_000)

    /// Pictures made at once across every timeline, as for files.
    private static let limiter = FrameThumbnails.Limiter(slots: 2)

    init(timelineID: UUID, project: EditingProject, key: CompositionKey? = nil, copies: ViewerCopyIndex = ViewerCopyIndex()) {
        self.timelineID = timelineID
        self.key = key ?? Self.key(of: timelineID, in: project)
        // A pattern is shown finished, as a clip of it would be.
        let shown = project.showing(timelineID)
        let timeline = shown.project.timeline(id: shown.timelineID)
        frameSize = timeline?.frameSize ?? CGSize(width: 16, height: 9)
        duration = timeline?.duration ?? .zero
        curves = MixCurves(MixCurves.of(project, forPreview: true))
        let copies = copies.of(shown.project.filesPlayed(in: shown.timelineID))
        self.copies = copies
        build = Task {
            try? await CompositionExporter.buildComposedTimeline(for: shown.project, timelineID: shown.timelineID, forPreview: true, viewerCopies: copies)
        }
    }

    /// The composition of `timelineID` and the timelines it is drawn from,
    /// cut from `whole`, the project's own key, when it is given.
    static func key(of timelineID: UUID, in project: EditingProject, whole: CompositionKey? = nil) -> CompositionKey {
        var key = whole ?? CompositionKey(project: project)
        var drawn = project.timelinesDrawn(from: timelineID)
        // A Waveform can draw the project's music, which Main has, where
        // the timelines playing this one put it.
        let drawsSound = project.timelines.contains { timeline in
            drawn.contains(timeline.id) && timeline.layers.contains { layer in
                layer.clips.contains { $0.effects.contains { $0.kind == .waveform } }
            }
        }
        if drawsSound { drawn.formUnion(project.timelines.map(\.id)) }
        key.timelines = key.timelines.filter { drawn.contains($0.id) }
        return key
    }

    /// The composition, once built; nil when it can't be (its media is
    /// missing, say), or the preview was let go first.
    func composed() async -> ComposedTimeline? {
        await build.value
    }

    /// Stops building it, for a preview replaced or no longer shown.
    func cancel() {
        build.cancel()
    }

    /// The picture `image(at:height:)` made, if it is still kept: until a
    /// few hundred others have been made since it was last asked for, or
    /// the system warns that memory is low.
    func cachedImage(at time: CMTime, height: CGFloat) -> NSImage? {
        pictures.object(forKey: Self.pictureKey(time, pixels: Self.pixels(height)))
    }

    /// The timeline's frame at `time`, at most `height` points tall (drawn
    /// at twice that in pixels). Nil when it can't be made, or when the
    /// calling task is cancelled before its turn.
    func image(at time: CMTime, height: CGFloat) async -> NSImage? {
        let pixels = Self.pixels(height)
        let key = Self.pictureKey(time, pixels: pixels)
        if let cached = pictures.object(forKey: key) { return cached }
        guard let composed = await composed(), await Self.limiter.acquire() else { return nil }
        let generator = generator(for: composed, pixels: pixels)
        // The last frame starts a frame before the end; the end itself has none.
        let latest = CMTimeSubtract(duration, CMTime(value: 1, timescale: 600))
        let made = await Self.render(HandedOver(value: generator), time: CMTimeMaximum(.zero, CMTimeMinimum(time, latest)))
        await Self.limiter.release()
        guard let made else { return nil }
        let image = NSImage(cgImage: made, size: NSSize(width: made.width, height: made.height))
        pictures.setObject(image, forKey: key)
        return image
    }

    private static func pixels(_ height: CGFloat) -> Int {
        Int((height * 2).rounded(.up))
    }

    private static func pictureKey(_ time: CMTime, pixels: Int) -> NSString {
        "\(time.value)/\(time.timescale)|\(pixels)" as NSString
    }

    /// Set up once for each size and never changed, so requests can share it.
    ///
    /// The compositor draws the picture at the size asked for, rather than
    /// at the timeline's frame size for the generator to shrink: shrinking
    /// a full HD frame to a filmstrip's 90 pixels, the generator handed
    /// back blocks of stale memory over much of the picture for some
    /// timelines (title cards nested in SongFocus's), while the frame the
    /// compositor drew was whole. Drawing small is cheaper too. So no
    /// `maximumSize` is set either: the compositor rounds each side to an
    /// even number on its own, and a limit worked out here was often a pixel
    /// or so under that, for which the generator shrank the picture after
    /// all, stale memory and all.
    private func generator(for composed: ComposedTimeline, pixels: Int) -> AVAssetImageGenerator {
        if let existing = generators[pixels] { return existing }
        let generator = AVAssetImageGenerator(asset: composed.composition)
        let scale = frameSize.height > 0 ? min(1, CGFloat(pixels) / frameSize.height) : 1
        generator.videoComposition = composed.videoComposition(scaledBy: scale)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        generators[pixels] = generator
        return generator
    }

    private nonisolated static func render(_ generator: HandedOver<AVAssetImageGenerator>, time: CMTime) async -> CGImage? {
        try? await generator.value.image(at: time).image
    }
}

/// The browser's previews of timelines, one each, made when first shown.
///
/// A preview is built again only once edits to what it draws have settled
/// (`settleDelay` after the last), so a run of edits builds it once, and
/// a build overtaken by a newer one is cancelled; until then the strips
/// keep the old pictures. Edits reach it from the editor
/// (`projectChanged`), not from the browser, which isn't redrawn while
/// only values change and so would hold an older project.
///
/// Each editor's window has its own, as it lets go of every preview not
/// among those last asked for.
@MainActor @Observable
final class TimelinePreviews {
    /// For filmstrips outside an editor's window.
    static let shared = TimelinePreviews()

    /// Goes up whenever a preview is replaced, so the strips that read it
    /// draw the new one.
    private(set) var revision = 0

    @ObservationIgnored let settleDelay: Duration
    @ObservationIgnored private var previews: [UUID: TimelinePreview] = [:]
    /// A rebuild waiting for edits to settle: the key it would be built
    /// to, and the wait.
    @ObservationIgnored private var pending: [UUID: (key: CompositionKey, copies: ViewerCopyIndex, wait: Task<Void, Never>)] = [:]
    /// The ProRes copies last given to `projectChanged`.
    @ObservationIgnored private var copies = ViewerCopyIndex()

    init(settleDelay: Duration = .milliseconds(500)) {
        self.settleDelay = settleDelay
    }

    /// The previews of `timelineIDs`, by ID, made now for any not yet
    /// shown, leaving out any that isn't in `project`. Those no longer
    /// listed are let go. An existing preview is returned as it is, even
    /// when `project` differs from what it was built from: changes come
    /// through `projectChanged`.
    func previews(of timelineIDs: [UUID], in project: EditingProject) -> [UUID: TimelinePreview] {
        _ = revision
        var found: [UUID: TimelinePreview] = [:]
        var whole: CompositionKey?
        for id in timelineIDs where project.timeline(id: id) != nil {
            if let existing = previews[id] {
                found[id] = existing
                continue
            }
            // Worked out once, and only when a preview is made.
            let projectKey = whole ?? CompositionKey(project: project)
            whole = projectKey
            let made = TimelinePreview(timelineID: id, project: project, key: TimelinePreview.key(of: id, in: project, whole: projectKey), copies: copies)
            previews[id] = made
            found[id] = made
        }
        for id in previews.keys where found[id] == nil { release(id) }
        return found
    }

    /// The preview of `timelineID`, made now if it isn't kept, leaving the
    /// others alone: for callers that each ask for one, such as nested
    /// clips. Nil when `project` has no such timeline.
    func preview(of timelineID: UUID, in project: EditingProject) -> TimelinePreview? {
        _ = revision
        if let existing = previews[timelineID] { return existing }
        guard project.timeline(id: timelineID) != nil else { return nil }
        let made = TimelinePreview(timelineID: timelineID, project: project, copies: copies)
        previews[timelineID] = made
        return made
    }

    /// The project as edited: each preview whose timeline draws something
    /// that changed is built again once edits settle, and every preview's
    /// sound follows the new volumes and pans at once. `copies` are the
    /// ProRes copies as they are; one is built again too when a copy of
    /// footage it shows is made.
    func projectChanged(_ project: EditingProject, copies: ViewerCopyIndex? = nil) {
        self.copies = copies ?? ViewerCopyIndex()
        guard !previews.isEmpty else { return }
        let whole = CompositionKey(project: project)
        let curves = MixCurves.of(project, forPreview: true)
        for (id, preview) in previews {
            guard project.timeline(id: id) != nil else {
                release(id)
                continue
            }
            if preview.curves.current != curves { preview.curves.replace(with: curves) }
            let key = TimelinePreview.key(of: id, in: project, whole: whole)
            let shown = project.showing(id)
            let copies = self.copies.of(shown.project.filesPlayed(in: shown.timelineID))
            if key == preview.key, copies == preview.copies {
                // Back to what it shows, as an undo before it settled.
                pending.removeValue(forKey: id)?.wait.cancel()
            } else if pending[id]?.key != key || pending[id]?.copies != copies {
                pending[id]?.wait.cancel()
                let delay = settleDelay
                pending[id] = (key, copies, Task { [weak self] in
                    try? await Task.sleep(for: delay)
                    guard !Task.isCancelled, let self else { return }
                    self.install(TimelinePreview(timelineID: id, project: project, key: key, copies: copies))
                })
            }
        }
    }

    /// Waits until every rebuild waiting for edits to settle has been made
    /// or cancelled. Each wait runs on the main actor, so how long that
    /// takes depends on what else it is doing, not only on `settleDelay`.
    /// A wait that finishes has installed its preview, and one cancelled
    /// was taken out or replaced as it was, so none is waited for twice.
    func settle() async {
        while let wait = pending.values.first?.wait {
            await wait.value
        }
    }

    /// Lets every preview go, as when the Timelines tab closes; they are
    /// made again when it is shown.
    func releaseAll() {
        for id in Array(previews.keys) { release(id) }
    }

    private func install(_ preview: TimelinePreview) {
        previews[preview.timelineID]?.cancel()
        previews[preview.timelineID] = preview
        pending[preview.timelineID] = nil
        revision += 1
    }

    private func release(_ id: UUID) {
        pending.removeValue(forKey: id)?.wait.cancel()
        previews.removeValue(forKey: id)?.cancel()
    }
}

/// The editor's previews of the timelines its nested clips play: the
/// pictures along those clips and the viewer's slip and trim frames.
/// Apart from the browser's (`TimelinePreviews`), which lets every
/// preview go when the Timelines tab closes. Each is made when first asked
/// for, from the project last given to `projectChanged`, and built again
/// as the browser's are once edits to what it draws settle.
@MainActor @Observable
final class NestedTimelinePreviews {
    @ObservationIgnored private let previews: TimelinePreviews
    @ObservationIgnored private var project: EditingProject?
    @ObservationIgnored private var copies: ViewerCopyIndex?
    /// Goes up with each project given, to tell a shape's preview that may
    /// be out of date.
    @ObservationIgnored private var edits = 0
    /// The shapes last skimmed in the browser, by clip, the latest last.
    @ObservationIgnored private var shapes: [(clipID: UUID, edits: Int, shape: ShapePreview)] = []
    /// How many of them are kept, to go back and forth over their tiles.
    static let shapeLimit = 8
    /// The timelines `project` has, watched so that what asked for a new
    /// one before it was here asks again.
    private var timelineIDs: Set<UUID> = []

    init(settleDelay: Duration = .milliseconds(500)) {
        previews = TimelinePreviews(settleDelay: settleDelay)
    }

    /// The preview of `timelineID`; nil before the first project or when
    /// it has no such timeline.
    func preview(of timelineID: UUID) -> TimelinePreview? {
        guard timelineIDs.contains(timelineID), let project else { return nil }
        return previews.preview(of: timelineID, in: project)
    }

    /// A clip of shapes by itself.
    struct ShapePreview {
        let preview: TimelinePreview
        /// Where the clip is in it.
        let range: CMTimeRange
        let frameRate: Double
    }

    /// The clip of shapes `clipID` drawn alone, as it is now: made the first
    /// time it is asked for, and again after an edit to what it draws. Nil
    /// before the first project or when it has no such clip.
    func preview(ofShape clipID: UUID, in timelineID: UUID) -> ShapePreview? {
        let known = shapes.firstIndex { $0.clipID == clipID }
        if let known, shapes[known].edits == edits { return shapes[known].shape }
        guard let alone = project?.showingAlone(clipID, in: timelineID), let timeline = alone.timeline(id: timelineID),
              let clip = alone.clipAndLayer(clipID, in: timelineID)?.clip
        else { return nil }
        let key = TimelinePreview.key(of: timelineID, in: alone)
        if let known {
            let kept = shapes.remove(at: known)
            if kept.shape.preview.key == key, kept.shape.preview.timelineID == timelineID {
                shapes.append((clipID, edits, kept.shape))
                return kept.shape
            }
        }
        let made = ShapePreview(
            preview: TimelinePreview(timelineID: timelineID, project: alone, key: key, copies: copies ?? ViewerCopyIndex()),
            range: CMTimeRange(start: clip.startOffset, end: clip.endOffset), frameRate: timeline.frameRate
        )
        shapes.append((clipID, edits, made))
        if shapes.count > Self.shapeLimit { shapes.removeFirst().shape.preview.cancel() }
        return made
    }

    func projectChanged(_ project: EditingProject, copies: ViewerCopyIndex? = nil) {
        self.project = project
        self.copies = copies
        edits += 1
        let ids = Set(project.timelines.map(\.id))
        if ids != timelineIDs { timelineIDs = ids }
        previews.projectChanged(project, copies: copies)
    }

    /// Waits for rebuilds waiting on edits, as `TimelinePreviews.settle`.
    func settle() async {
        await previews.settle()
    }
}
