import AVFoundation
import CoreMedia
import CryptoKit
import CoreVideo
import Foundation

/// Makes, in the background, the subject mattes Subject Mask effects cut
/// with (docs/subject-mask.md): for each clip with one, and each clip of
/// footage an adjustment clip with one reaches, the scenes of its file
/// that it plays, a scene at a time, since the subject's colors are
/// learned across a scene; for a freeze frame, only the frames round the
/// one it holds. Kept in `SubjectMaskStore`.
///
/// Mattes are made from the ProRes footage the viewer, renders and export
/// draw (D14): a file's ProRes copies (`ViewerCopies`), or the file
/// itself when it is ProRes. A scene waits for its copy.
///
/// Until a frame's matte is made the effect cuts nothing; the viewer is
/// built again as each scene is done (`version`), background renders
/// wait until all that can be read are (`isSettled`), and an export makes
/// those missing first (`makeAll`), once it has made the copies.
@MainActor
@Observable
final class SubjectMaskMaker {
    /// A stretch of a file whose frames are made together: a scene, or
    /// the frames round a freeze frame's.
    struct Stretch: Hashable, Sendable {
        var url: URL
        /// In the file's own time.
        var range: CMTimeRange
        /// How long a frame of the file is, as the compositor counts them.
        var frameSeconds: Double
        var displayName: String
        /// The asset it is footage of.
        var assetID = UUID()
        /// The file is ProRes, so it is read as it is; any other is read
        /// from its ProRes copies.
        var isProRes = false
        /// The person's fixes to its frames (`SubjectFix`), which it is
        /// made again for when they change.
        var fixes: [SubjectFix] = []
        /// Whether its outlines are ink (Snap to Ink), off when any
        /// Subject Mask on its footage says so.
        var usesInk = true

        /// Which stretch of the file it is, whatever its fixes.
        var place: String {
            "\(range.start.value)_\(range.start.timescale)_\(range.end.value)_\(range.end.timescale)_\(frameSeconds)"
        }

        /// What the store knows it by, made: its place, whether it snaps
        /// to ink, and its fixes.
        var name: String {
            let made = usesInk ? place : "\(place)_noink"
            guard !fixes.isEmpty else { return made }
            let digest = SHA256.hash(data: Data(SubjectFix.text(fixes).utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
            return "\(made)_\(digest)"
        }

        /// The file's frames it holds, as mattes are numbered.
        var frames: Range<Int> {
            let first = Int((range.start.seconds / frameSeconds - 1e-6).rounded(.up))
            let end = Int((range.end.seconds / frameSeconds - 1e-6).rounded(.up))
            return first..<max(first, end)
        }
    }

    /// A file a stretch's frames are read from, and which of them.
    struct Part: Equatable, Sendable {
        /// The original file's times it gives.
        var range: CMTimeRange
        var url: URL
        /// The original's time of the file's frame at 0: a frame's time in
        /// the original is its time in the file plus this.
        var offset: CMTime = .zero

        /// The whole of `stretch` read from its own file.
        static func own(_ stretch: Stretch) -> [Part] {
            [Part(range: stretch.range, url: stretch.url)]
        }
    }

    /// The two parts of making a stretch, half of its progress each.
    enum Phase: Int, CaseIterable {
        /// Every frame is looked at, to tell the subject from what is
        /// behind it.
        case finding = 1
        /// Every frame again, to cut the subject out along its lines.
        case cutting

        init(at progress: Double) { self = progress < 0.5 ? .finding : .cutting }
    }

    /// Bumped when a stretch is made, so the viewer builds again.
    private(set) var version = 0
    /// The file being worked on and how far along, 0...1.
    private(set) var progressNote: (name: String, progress: Double)?
    /// The file whose mattes are being made or patched.
    private(set) var workingOn: URL?
    /// How many stretches are still to be made, the one under way
    /// included.
    private(set) var stretchesLeft = 0

    /// Each video asset's change scores, which its scenes are found from.
    @ObservationIgnored var sceneTracks: () -> [UUID: ChangeScoreTrack] = { [:] }
    @ObservationIgnored let store: SubjectMaskStore
    /// The ProRes copies made so far, which footage that isn't ProRes is
    /// read from.
    @ObservationIgnored var copies: () -> ViewerCopyIndex = { ViewerCopyIndex() }

    typealias Make = @Sendable (Stretch, [Part], SubjectMaskStore, @escaping @Sendable (Double) -> Void) async throws -> Void
    /// What makes one stretch from the files it is read from; a test can
    /// stand in for Vision.
    @ObservationIgnored var make: Make = { stretch, parts, store, progress in
        try await SubjectMaskMaker.make(stretch, from: parts, into: store, progress: progress)
    }

    @ObservationIgnored private var wanted: [Stretch] = [] { didSet { changes += 1 } }
    /// Those of `wanted` whose mattes aren't all made, kept rather than
    /// asked of the store each time: that looks at the file and at its
    /// folder for every stretch, on the main thread, as Play was pressed
    /// and four times a second by the render worker (F241 in
    /// docs/code-review-notes.md).
    @ObservationIgnored private var unmade: Set<Stretch> = [] { didSet { changes += 1 } }
    /// Bumped as either changes, for a look at the store to tell whether
    /// what it found is still of them.
    @ObservationIgnored private var changes = 0
    /// The look at the store under way in the background (`checkStore`).
    @ObservationIgnored private var check: Task<Void, Never>?
    /// Stretches that couldn't be read, not tried again this session.
    @ObservationIgnored private var failed: Set<Stretch> = []
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var making: Stretch?
    @ObservationIgnored private var isPlaying = false
    @ObservationIgnored private var urgent = 0
    @ObservationIgnored private var onProgress: ((Double) -> Void)?
    /// Fixes whose frames' mattes were patched at once (`patch`), before
    /// their stretch is made again, so a click shows in a moment.
    @ObservationIgnored private var patched: Set<SubjectFix> = []

    typealias Patch = @Sendable (Stretch, [Part], SubjectMaskStore) async throws -> Void
    /// What patches a stretch's stored mattes with its fixes.
    @ObservationIgnored var patch: Patch = { stretch, parts, store in
        try await SubjectMaskMaker.patch(stretch, from: parts, in: store)
    }

    init(store: SubjectMaskStore = .shared) {
        self.store = store
    }

    /// Takes what `project` uses, stopping the stretch under way if it is
    /// no longer wanted, and starts on what is missing.
    func update(project: EditingProject) {
        take(project, askingOfAll: false)
        checkStore()
    }

    /// Takes the stretches `project` wants, asking the store now of those
    /// not wanted before, or of them all.
    private func take(_ project: EditingProject, askingOfAll: Bool) {
        let known = askingOfAll ? [] : Set(wanted)
        let now = Self.stretches(in: project, sceneTracks: sceneTracks())
        if now != wanted { wanted = now }
        let left = Set(now.filter { known.contains($0) ? unmade.contains($0) : !store.isMade($0.name, of: $0.url) })
        if left != unmade { unmade = left }
        if let making, !now.contains(making) { job?.cancel() }
        startIfNeeded()
    }

    /// Asks the store of every stretch again, in the background, for
    /// mattes cleared from the Caches folder or whose footage was replaced
    /// since; asked again if what is wanted changed meanwhile.
    private func checkStore() {
        guard check == nil, !wanted.isEmpty else { return }
        let wanted = wanted, store = store, before = changes
        check = Task { [weak self] in
            let left = await Task.detached(priority: .utility) {
                Set(wanted.filter { !store.isMade($0.name, of: $0.url) })
            }.value
            guard let self else { return }
            self.check = nil
            guard before == self.changes else { return self.checkStore() }
            guard left != self.unmade else { return }
            self.unmade = left
            self.startIfNeeded()
        }
    }

    /// Nothing new is started while playing, where Vision would take from
    /// the frames shown; the stretch under way goes on.
    func setPlaying(_ playing: Bool) {
        isPlaying = playing
        startIfNeeded()
    }

    /// A copy was made or let go: a stretch waiting for it can start.
    func copiesChanged() {
        startIfNeeded()
    }

    /// Whether every matte wanted is made, or can't be yet: one whose
    /// ProRes copy isn't made waits for it, as renders do for the copy.
    var isSettled: Bool { !missing.contains { parts(of: $0) != nil } }

    /// Whether `url` has a stretch waiting for its ProRes copy.
    func waitsForCopy(of url: URL) -> Bool {
        let url = url.standardizedFileURL
        return missing.contains { $0.url == url && parts(of: $0) == nil }
    }

    /// Where `stretch` is read from: the file itself when it is ProRes,
    /// otherwise the copies holding all of it; nil until they do.
    func parts(of stretch: Stretch) -> [Part]? {
        if stretch.isProRes { return Part.own(stretch) }
        var parts: [Part] = []
        for part in copies().parts(of: stretch.url, over: stretch.range) {
            guard let copy = part.copy else { return nil }
            parts.append(Part(range: part.range, url: copy.url, offset: copy.offset))
        }
        return parts.isEmpty ? nil : parts
    }

    /// Makes every matte `project` needs that is missing, and returns once
    /// they are: what an export waits for. Cancelling the calling task
    /// stops waiting.
    func makeAll(for project: EditingProject, progress: @escaping (Double) -> Void = { _ in }) async throws {
        take(project, askingOfAll: true)
        urgent += 1
        defer {
            urgent -= 1
            onProgress = nil
        }
        let total = max(missing.filter { parts(of: $0) != nil }.count, 1)
        var waited = 0
        while true {
            try Task.checkCancellation()
            if job == nil { startIfNeeded() }
            guard let running = job else { break }
            let done = waited
            onProgress = { progress(min(1, (Double(done) + $0) / Double(total))) }
            await running.value
            waited += 1
        }
        progress(1)
    }

    private var missing: [Stretch] {
        guard !unmade.isEmpty else { return [] }
        return wanted.filter { unmade.contains($0) && !failed.contains($0) }
    }

    /// A stretch with a fix not yet patched into its stored mattes, while
    /// it has some to patch, and where it is read from.
    private var unpatched: (Stretch, [Part])? {
        for stretch in missing where stretch.fixes.contains(where: { !patched.contains($0) })
            && !store.frames(of: stretch.url).isDisjoint(with: stretch.frames) {
            if let parts = parts(of: stretch) { return (stretch, parts) }
        }
        return nil
    }

    /// The first stretch missing that can be read now, and where from.
    private var nextReadable: (Stretch, [Part])? {
        for stretch in missing {
            if let parts = parts(of: stretch) { return (stretch, parts) }
        }
        return nil
    }

    private func startIfNeeded() {
        defer {
            let left = missing.count
            if stretchesLeft != left { stretchesLeft = left }
        }
        guard job == nil, !isPlaying || urgent > 0 else { return }
        // Another window's maker may have made some since they were asked of.
        for stretch in missing where store.isMade(stretch.name, of: stretch.url) { unmade.remove(stretch) }
        if let (quick, parts) = unpatched {
            // A click shows at once: the frames it holds patched, then the
            // whole stretch made again, its colors learned with it.
            making = quick
            workingOn = quick.url
            let patch = patch, store = store
            patched.formUnion(quick.fixes)
            job = Task { [weak self] in
                try? await patch(quick, parts, store)
                guard let self else { return }
                self.job = nil
                self.making = nil
                self.workingOn = nil
                self.version += 1
                self.startIfNeeded()
            }
            return
        }
        guard let (next, parts) = nextReadable else { return }
        making = next
        progressNote = (next.displayName, 0)
        workingOn = next.url
        let make = make, store = store
        job = Task { [weak self] in
            var ok = true
            do {
                try await make(next, parts, store) { fraction in
                    Task { @MainActor in
                        self?.progressNote?.progress = fraction
                        self?.onProgress?(fraction)
                    }
                }
                try store.markMade(next.name, of: next.url)
            } catch {
                ok = false
            }
            guard let self else { return }
            if ok { self.unmade.remove(next) }
            let cancelled = Task.isCancelled
            self.job = nil
            self.making = nil
            self.progressNote = nil
            self.workingOn = nil
            if ok {
                self.version += 1
            } else if !cancelled {
                self.failed.insert(next)
            }
            self.startIfNeeded()
        }
    }

    // MARK: What is wanted

    /// A scene longer than this is made only around the part played, give
    /// or take `margin`.
    nonisolated static let longScene: Double = 60
    nonisolated static let margin: Double = 5
    /// How many frames either side of a freeze frame's are made with it:
    /// as many as the engine repairs a frame from, for one Vision misses
    /// the subject in.
    nonisolated static let roundFreeze = Int32(SubjectMasker.references)

    /// The stretches of footage the project's Subject Masks cut to: the
    /// scenes each clip with one plays, and those of each clip of footage
    /// an adjustment clip with one reaches, in timeline order. Worked out
    /// exactly as `ViewerCopies` works out its copies, so a copy holds
    /// each. A freeze frame wants only the frames round its own
    /// (`roundFreeze`), and nothing where a clip's scene holds that frame,
    /// so the still and the clip it is of are cut with the same matte.
    nonisolated static func stretches(in project: EditingProject, sceneTracks: [UUID: ChangeScoreTrack] = [:]) -> [Stretch] {
        var found: [Stretch] = []
        var seen: Set<Stretch> = []
        // Those of freeze frames alone, with the frame each holds.
        var frozen: [Stretch: Int] = [:]
        let fixes = project.subjectFixes
        let margin = CMTime(seconds: margin, preferredTimescale: 600)
        func masks(_ clip: TimelineClip) -> [Effect] {
            clip.effects.filter { $0.kind == .subjectMask && $0.enabled }
        }
        // Each clip of footage cut to, with whether a mask on it snaps to
        // ink; then, footage any mask takes without ink is made without.
        var reached: [(timeline: Timeline, clip: TimelineClip, usesInk: Bool)] = []
        for timeline in project.timelines {
            // Layers top first: an adjustment reaches the video layers
            // below it, down to its reach.
            for (index, layer) in timeline.layers.enumerated() where layer.kind == .video {
                for clip in layer.clips {
                    let on = masks(clip)
                    guard !on.isEmpty else { continue }
                    let usesInk = on.allSatisfy(\.snapsToInk)
                    guard clip.source == .adjustment else {
                        reached.append((timeline, clip, usesInk))
                        continue
                    }
                    let span = CMTimeRange(start: clip.startOffset, end: clip.endOffset)
                    for below in timeline.layers[(index + 1)...] where below.kind == .video {
                        for footage in below.clips where !footage.source.isAdjustmentSource {
                            let range = CMTimeRange(start: footage.startOffset, end: footage.endOffset)
                            if range.intersection(span).duration > .zero { reached.append((timeline, footage, usesInk)) }
                        }
                        if below.id == clip.reach { break }
                    }
                }
            }
        }
        var inkless: Set<UUID> = []
        for entry in reached where !entry.usesInk {
            guard case .media(let assetID) = entry.clip.source else { continue }
            // A freeze frame's footage is the video it was read from.
            let video = project.mediaClip(id: assetID).flatMap { project.frozenFrame(of: $0, rate: entry.timeline.frameRate)?.video.id }
            inkless.insert(video ?? assetID)
        }
        for (timeline, clip, _) in reached {
            func add(_ clip: TimelineClip) {
                guard clip.streams != .audio, case .media(let mediaID) = clip.source, let media = project.mediaClip(id: mediaID) else { return }
                if let from = project.frozenFrame(of: media, rate: timeline.frameRate), let time = media.frozenFrom?.time {
                    let rate = from.video.frameRate > 0 ? from.video.frameRate : timeline.frameRate
                    let frame = CMTimeRange(start: time, duration: Timeline.frameDuration(for: rate))
                    return add(from.video, from.url, frame, holding: from.frame)
                }
                guard media.kind == .video, let url = media.url, let used = clip.usedRange(of: media) else { return }
                add(media, url, used)
            }
            func add(_ asset: MediaClip, _ url: URL, _ used: CMTimeRange, holding frame: Int? = nil) {
                let assetID = asset.id
                let rate = asset.frameRate > 0 ? asset.frameRate : timeline.frameRate
                let frameDuration = Timeline.frameDuration(for: rate), frameSeconds = frameDuration.seconds
                let usedStart = used.start, usedEnd = used.end
                let scenes = project.scenes(ofAsset: assetID, track: sceneTracks[assetID])
                var spans = scenes.filter { $0.start < usedEnd && $0.end > usedStart }.map { ($0.start, $0.end) }
                if spans.isEmpty { spans = [(usedStart, usedEnd)] }
                for (start, end) in spans {
                    var from = start, to = end
                    if frame != nil {
                        let round = CMTimeMultiply(frameDuration, multiplier: roundFreeze)
                        from = CMTimeMaximum(from, CMTimeSubtract(usedStart, round))
                        to = CMTimeMinimum(to, CMTimeAdd(usedEnd, round))
                    } else if CMTimeSubtract(to, from).seconds > longScene {
                        from = CMTimeMaximum(from, CMTimeSubtract(usedStart, margin))
                        to = CMTimeMinimum(to, CMTimeAdd(usedEnd, margin))
                    }
                    // In the file's time, within it, as viewer copies are.
                    let range = CMTimeRange(
                        start: CMTimeMaximum(.zero, asset.fileTime(forSourceTime: from)),
                        end: CMTimeMinimum(asset.duration, asset.fileTime(forSourceTime: to))
                    )
                    guard range.duration > .zero else { continue }
                    var stretch = Stretch(
                        url: url.standardizedFileURL, range: range, frameSeconds: frameSeconds, displayName: asset.name,
                        assetID: assetID, isProRes: !ViewerCopies.needsCopy(codec: asset.codecName)
                    )
                    let frames = stretch.frames
                    stretch.fixes = (fixes[assetID] ?? []).filter { frames.contains($0.frame) }
                    stretch.usesInk = !inkless.contains(assetID)
                    if seen.insert(stretch).inserted {
                        found.append(stretch)
                        frozen[stretch] = frame
                    } else if frame == nil {
                        // A clip's scene as short as that is the clip's.
                        frozen[stretch] = nil
                    }
                }
            }
            add(clip)
        }
        guard !frozen.isEmpty else { return found }
        let scenes = Dictionary(grouping: found.filter { frozen[$0] == nil }, by: \.url)
        return found.filter { stretch in
            guard let frame = frozen[stretch] else { return true }
            return !(scenes[stretch.url] ?? []).contains { $0.frames.contains(frame) }
        }
    }

    /// The ProRes copies the stretches need, for `ViewerCopies` to make
    /// beside the clips' scenes: a scene's copy holds its stretch anyway,
    /// but a long video with no scenes found is copied whole only once
    /// the person agrees, and its stretch, the part played and a margin,
    /// is needed meanwhile; and a freeze frame's video may not be on a
    /// timeline at all.
    nonisolated static func copiesWanted(in project: EditingProject, sceneTracks: [UUID: ChangeScoreTrack]) -> [ViewerCopies.Wanted] {
        stretches(in: project, sceneTracks: sceneTracks).filter { !$0.isProRes }.map { stretch in
            ViewerCopies.Wanted(original: stretch.url, name: stretch.displayName, range: stretch.range, assetID: stretch.assetID)
        }
    }

    // MARK: Making

    /// Makes `stretch`'s mattes from `parts` (`parts(of:)`): reads its
    /// frames once for the engine to look at them all (`SubjectMasker`),
    /// then again to settle each and steady them (`SubjectSteadying`),
    /// and keeps each in `store`.
    nonisolated static func make(
        _ stretch: Stretch, from parts: [Part], into store: SubjectMaskStore, progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let sources = HandedOver(value: try await Source.open(parts))
        try await SampleReading.run { isCancelled in
            let sources = sources.value
            // The frames' numbers, and which show the same drawing, from
            // a reading at a tiny size.
            let small = try Frames.small(sources, range: stretch.range)
            let numbers = small.map { SubjectMaskStore.frame(at: $0.time.seconds, frameDuration: stretch.frameSeconds) }
            if isCancelled() { throw CancellationError() }
            let drawings = Drawings(small.map(\.luma))
            var edits: [Int: [SubjectEdit]] = [:]
            for fix in stretch.fixes {
                guard let clicked = numbers.firstIndex(of: fix.frame) else { continue }
                for index in drawings.frames(holding: clicked) { edits[index, default: []].append(fix.edit) }
            }
            // The engine asks for each frame in turn, so it is handed them
            // as they are read; none is held.
            var looked = Frames(sources, range: stretch.range)
            var lookedAt = 0
            let masker = try SubjectMasker(frameCount: numbers.count, picture: { _ in
                if isCancelled() { throw CancellationError() }
                guard let (_, picture) = try looked.next() else { throw FrameScorer.ScoringError.readerFailed("frames ran out") }
                lookedAt += 1
                progress(0.5 * Double(lookedAt) / Double(max(1, numbers.count)))
                return picture
            }, edits: edits, usesInk: stretch.usesInk)
            // Settled a frame at a time, then steadied a drawing at a time
            // (`SubjectSteadying`), so a drawing's mattes are kept once
            // its last frame is read.
            var settled = Frames(sources, range: stretch.range)
            var steadying = SubjectSteadying()
            var outcomes: [Int: String] = [:]
            func keep(_ steadied: SubjectSteadying.Steadied?) throws {
                guard let steadied else { return }
                for (number, matte) in zip(steadied.frames, steadied.mattes) {
                    try store.write(matte, of: stretch.url, frame: number)
                    outcomes[number] = steadied.outcome.rawValue
                }
            }
            for (index, number) in numbers.enumerated() {
                if isCancelled() { throw CancellationError() }
                guard let (_, picture) = try settled.next() else { break }
                let frame = masker.frame(index, picture: picture)
                try keep(steadying.add(number, drawing: drawings.drawing[index], frame: frame, picture: picture))
                progress(0.5 + 0.5 * Double(index + 1) / Double(max(1, numbers.count)))
            }
            try keep(steadying.finish())
            try store.writeOutcomes(outcomes, for: stretch.place, of: stretch.url)
        }
    }

    /// Patches the stored mattes of `stretch`'s fixed frames, and the
    /// frames showing the same drawings, with its fixes, without the rest
    /// of the stretch: what a click shows until it is made again. Read
    /// from `parts`, as it was made.
    nonisolated static func patch(_ stretch: Stretch, from parts: [Part], in store: SubjectMaskStore) async throws {
        let sources = HandedOver(value: try await Source.open(parts))
        try await SampleReading.run { isCancelled in
            let sources = sources.value
            let small = try Frames.small(sources, range: stretch.range)
            let numbers = small.map { SubjectMaskStore.frame(at: $0.time.seconds, frameDuration: stretch.frameSeconds) }
            let drawings = Drawings(small.map(\.luma))
            var edits: [Int: [SubjectEdit]] = [:]
            for fix in stretch.fixes {
                guard let clicked = numbers.firstIndex(of: fix.frame) else { continue }
                for index in drawings.frames(holding: clicked) { edits[index, default: []].append(fix.edit) }
            }
            guard let first = edits.keys.min(), let last = edits.keys.max() else { return }
            // Only the frames from the first fixed to the last are read.
            let end = last + 1 < small.count ? small[last + 1].time : stretch.range.end
            var frames = Frames(sources, range: CMTimeRange(start: small[first].time, end: end))
            var index = first
            while let (_, picture) = try frames.next(), index <= last {
                if isCancelled() { throw CancellationError() }
                defer { index += 1 }
                guard let frameEdits = edits[index], let matte = store.values(of: stretch.url, frame: numbers[index]),
                      matte.width == picture.width, matte.height == picture.height
                else { continue }
                let labels = SubjectFixing.labels(frameEdits, picture: picture, lines: InkSnap.lines(of: picture, usesInk: stretch.usesInk))
                try store.write(SubjectFixing.applying(labels, to: matte), of: stretch.url, frame: numbers[index])
            }
        }
    }

    /// Which frames of a stretch show the same drawing as those beside
    /// them: footage animated on twos or threes holds each drawing for two
    /// or three frames, so a fix to one is a fix to all of them.
    struct Drawings {
        /// Each frame's drawing, counted from 0.
        let drawing: [Int]
        /// How much a frame may differ from the one before, on average per
        /// pixel at the tiny size, and still be the same drawing: more than
        /// compression's noise, less than a line moving.
        static let same = 1.5

        init(_ lumas: [[UInt8]]) {
            var drawing: [Int] = []
            for (index, luma) in lumas.enumerated() {
                guard index > 0 else {
                    drawing.append(0)
                    continue
                }
                let before = lumas[index - 1]
                let difference = before.count == luma.count && !luma.isEmpty
                    ? Double(zip(before, luma).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }) / Double(luma.count)
                    : .infinity
                drawing.append(drawing[index - 1] + (difference < Self.same ? 0 : 1))
            }
            self.drawing = drawing
        }

        /// The frames showing the drawing frame `index` shows.
        func frames(holding index: Int) -> [Int] {
            drawing.indices.filter { drawing[$0] == drawing[index] }
        }
    }

    /// A file a stretch is read from, opened (`Part`).
    private struct Source {
        let asset: AVAsset
        let track: AVAssetTrack
        /// The original's times it gives.
        let range: CMTimeRange
        /// The original's time of its frame at 0.
        let offset: CMTime

        static func open(_ parts: [Part]) async throws -> [Source] {
            var sources: [Source] = []
            for part in parts {
                let asset = MediaFile.asset(at: part.url)
                guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                    throw FrameScorer.ScoringError.noVideoTrack
                }
                sources.append(Source(asset: asset, track: track, range: part.range, offset: part.offset))
            }
            return sources
        }

        /// Of the original's `range`, what it gives, in its own times.
        func own(_ range: CMTimeRange) -> CMTimeRange? {
            let shared = self.range.intersection(range)
            guard shared.isValid, shared.duration > .zero else { return nil }
            return CMTimeRange(start: CMTimeSubtract(shared.start, offset), duration: shared.duration)
        }

        /// A reader of its frames in `range` (its own times), in `format`.
        func reader(_ range: CMTimeRange, format: [String: Any]) throws -> (AVAssetReader, OutputBuffers) {
            let reader = try AVAssetReader(asset: asset)
            reader.timeRange = range
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: format)
            guard reader.canAdd(output) else { throw FrameScorer.ScoringError.readerFailed("unsupported video format") }
            let buffers = OutputBuffers(of: output, from: reader)
            do {
                try reader.start()
            } catch {
                throw FrameScorer.ScoringError.readerFailed(error.localizedDescription, underlying: error)
            }
            return (reader, buffers)
        }
    }

    /// The frames of a stretch of the original, in order, as BGRA
    /// pictures, read from each of its sources in turn; their times the
    /// original's.
    private struct Frames {
        private var sources: ArraySlice<Source>
        let range: CMTimeRange
        private var reading: (reader: AVAssetReader, buffers: OutputBuffers, own: CMTimeRange, offset: CMTime)?

        init(_ sources: [Source], range: CMTimeRange) {
            self.sources = sources[...]
            self.range = range
        }

        /// The frames inside `range`, as `next` gives them, each at 64×36:
        /// its time in the original and its brightness.
        static func small(_ sources: [Source], range: CMTimeRange) throws -> [(time: CMTime, luma: [UInt8])] {
            var frames: [(time: CMTime, luma: [UInt8])] = []
            for source in sources {
                guard let own = source.own(range) else { continue }
                let (reader, buffers) = try source.reader(own, format: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                    kCVPixelBufferWidthKey as String: 64,
                    kCVPixelBufferHeightKey as String: 36,
                ])
                while let sample = buffers.next() {
                    let time = CMSampleBufferGetPresentationTimeStamp(sample)
                    guard time >= own.start, time < own.end, let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
                    CVPixelBufferLockBaseAddress(buffer, .readOnly)
                    let width = CVPixelBufferGetWidthOfPlane(buffer, 0), height = CVPixelBufferGetHeightOfPlane(buffer, 0)
                    let rowBytes = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
                    var luma = [UInt8](repeating: 0, count: width * height)
                    if let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)?.assumingMemoryBound(to: UInt8.self) {
                        for row in 0..<height {
                            for column in 0..<width { luma[row * width + column] = base[row * rowBytes + column] }
                        }
                    }
                    CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
                    frames.append((CMTimeAdd(time, source.offset), luma))
                }
                if reader.status == .failed {
                    throw FrameScorer.ScoringError.readerFailed(reader.error?.localizedDescription ?? "unknown error", underlying: reader.error)
                }
            }
            return frames
        }

        /// The next frame inside the range and its time in the original;
        /// nil at the end.
        mutating func next() throws -> (CMTime, SubjectPicture)? {
            while true {
                if reading == nil {
                    guard let source = sources.popFirst() else { return nil }
                    guard let own = source.own(range) else { continue }
                    let (reader, buffers) = try source.reader(own, format: [
                        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                    ])
                    reading = (reader, buffers, own, source.offset)
                }
                guard let (reader, buffers, own, offset) = reading else { return nil }
                while let sample = buffers.next() {
                    let time = CMSampleBufferGetPresentationTimeStamp(sample)
                    // The reader starts at the sync frame before the range.
                    guard time >= own.start, time < own.end, let pixels = CMSampleBufferGetImageBuffer(sample) else { continue }
                    return (CMTimeAdd(time, offset), Self.picture(of: pixels))
                }
                if reader.status == .failed {
                    throw FrameScorer.ScoringError.readerFailed(reader.error?.localizedDescription ?? "unknown error", underlying: reader.error)
                }
                reading = nil
            }
        }

        private static func picture(of buffer: CVPixelBuffer) -> SubjectPicture {
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
            let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            if let base = CVPixelBufferGetBaseAddress(buffer) {
                pixels.withUnsafeMutableBytes { target in
                    for row in 0..<height {
                        target.baseAddress!.advanced(by: row * width * 4)
                            .copyMemory(from: base.advanced(by: row * rowBytes), byteCount: width * 4)
                    }
                }
            }
            return SubjectPicture(width: width, height: height, pixels: pixels)
        }
    }
}

private extension ClipSource {
    var isAdjustmentSource: Bool { self == .adjustment }
}
