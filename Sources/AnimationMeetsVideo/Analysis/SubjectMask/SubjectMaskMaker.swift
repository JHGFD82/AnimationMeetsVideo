import AVFoundation
import CoreMedia
import CoreVideo
import Foundation

/// Makes, in the background, the subject mattes Subject Mask effects cut
/// with (docs/subject-mask.md): for each clip with one, and each clip of
/// footage an adjustment clip with one reaches, the scenes of its file
/// that it plays, a scene at a time, since the subject's colors are
/// learned across a scene. Kept in `SubjectMaskStore`.
///
/// Until a frame's matte is made the effect cuts nothing; the viewer is
/// built again as each scene is done (`version`), background renders
/// wait until all are (`isSettled`), and an export makes those missing
/// first (`makeAll`).
@MainActor
@Observable
final class SubjectMaskMaker {
    /// A stretch of a file whose frames are made together: a scene.
    struct Stretch: Hashable, Sendable {
        var url: URL
        /// In the file's own time.
        var range: CMTimeRange
        /// How long a frame of the file is, as the compositor counts them.
        var frameSeconds: Double
        var displayName: String

        /// What the store knows it by.
        var name: String {
            "\(range.start.value)_\(range.start.timescale)_\(range.end.value)_\(range.end.timescale)_\(frameSeconds)"
        }
    }

    /// Bumped when a stretch is made, so the viewer builds again.
    private(set) var version = 0
    /// The file being worked on and how far along, 0...1.
    private(set) var progressNote: (name: String, progress: Double)?

    /// Each video asset's change scores, which its scenes are found from.
    @ObservationIgnored var sceneTracks: () -> [UUID: ChangeScoreTrack] = { [:] }
    @ObservationIgnored let store: SubjectMaskStore

    typealias Make = @Sendable (Stretch, SubjectMaskStore, @escaping @Sendable (Double) -> Void) async throws -> Void
    /// What makes one stretch; a test can stand in for Vision.
    @ObservationIgnored var make: Make = { stretch, store, progress in
        try await SubjectMaskMaker.make(stretch, into: store, progress: progress)
    }

    @ObservationIgnored private var wanted: [Stretch] = []
    /// Stretches that couldn't be read, not tried again this session.
    @ObservationIgnored private var failed: Set<Stretch> = []
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var making: Stretch?
    @ObservationIgnored private var isPlaying = false
    @ObservationIgnored private var urgent = 0
    @ObservationIgnored private var onProgress: ((Double) -> Void)?

    init(store: SubjectMaskStore = .shared) {
        self.store = store
    }

    /// Takes what `project` uses, stopping the stretch under way if it is
    /// no longer wanted, and starts on what is missing.
    func update(project: EditingProject) {
        wanted = Self.stretches(in: project, sceneTracks: sceneTracks())
        if let making, !wanted.contains(making) { job?.cancel() }
        startIfNeeded()
    }

    /// Nothing new is started while playing, where Vision would take from
    /// the frames shown; the stretch under way goes on.
    func setPlaying(_ playing: Bool) {
        isPlaying = playing
        startIfNeeded()
    }

    /// Whether every matte wanted is made, or can't be.
    var isSettled: Bool { missing.isEmpty }

    /// Makes every matte `project` needs that is missing, and returns once
    /// they are: what an export waits for. Cancelling the calling task
    /// stops waiting.
    func makeAll(for project: EditingProject, progress: @escaping (Double) -> Void = { _ in }) async throws {
        update(project: project)
        urgent += 1
        defer {
            urgent -= 1
            onProgress = nil
        }
        let total = max(missing.count, 1)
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
        wanted.filter { !failed.contains($0) && !store.isMade($0.name, of: $0.url) }
    }

    private func startIfNeeded() {
        guard job == nil, !isPlaying || urgent > 0, let next = missing.first else { return }
        making = next
        progressNote = (next.displayName, 0)
        let make = make, store = store
        job = Task { [weak self] in
            var ok = true
            do {
                try await make(next, store) { fraction in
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
            let cancelled = Task.isCancelled
            self.job = nil
            self.making = nil
            self.progressNote = nil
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

    /// The stretches of footage the project's Subject Masks cut to: the
    /// scenes each clip with one plays, and those of each clip of footage
    /// an adjustment clip with one reaches, in timeline order.
    nonisolated static func stretches(in project: EditingProject, sceneTracks: [UUID: ChangeScoreTrack] = [:]) -> [Stretch] {
        var found: [Stretch] = []
        var seen: Set<Stretch> = []
        func uses(_ clip: TimelineClip) -> Bool {
            clip.effects.contains { $0.kind == .subjectMask && $0.enabled }
        }
        for timeline in project.timelines {
            func add(_ clip: TimelineClip) {
                guard clip.streams != .audio, case .media(let assetID) = clip.source,
                      let asset = project.mediaClip(id: assetID), asset.kind == .video, let url = asset.url
                else { return }
                let rate = asset.frameRate > 0 ? asset.frameRate : timeline.frameRate
                let frameSeconds = Timeline.frameDuration(for: rate).seconds
                let usedStart = CMTimeMinimum(clip.trimStart, clip.trimEnd).seconds
                let usedEnd = CMTimeMaximum(clip.trimStart, clip.trimEnd).seconds
                let scenes = project.scenes(ofAsset: assetID, track: sceneTracks[assetID])
                var spans = scenes.filter { $0.start.seconds < usedEnd && $0.end.seconds > usedStart }
                    .map { ($0.start.seconds, $0.end.seconds) }
                if spans.isEmpty { spans = [(0, asset.duration.seconds)] }
                for (start, end) in spans {
                    var from = start, to = end
                    if to - from > longScene {
                        from = max(from, usedStart - margin)
                        to = min(to, usedEnd + margin)
                    }
                    // In the file's time, within it, as viewer copies are.
                    let fileStart = max(0, asset.fileTime(forSourceTime: CMTime(seconds: from, preferredTimescale: 600)).seconds)
                    let fileEnd = min(asset.duration.seconds, asset.fileTime(forSourceTime: CMTime(seconds: to, preferredTimescale: 600)).seconds)
                    guard fileEnd > fileStart else { continue }
                    let stretch = Stretch(
                        url: url.standardizedFileURL,
                        range: CMTimeRange(
                            start: CMTime(seconds: fileStart, preferredTimescale: 600),
                            end: CMTime(seconds: fileEnd, preferredTimescale: 600)
                        ),
                        frameSeconds: frameSeconds, displayName: asset.name
                    )
                    if seen.insert(stretch).inserted { found.append(stretch) }
                }
            }
            // Layers top first: an adjustment reaches the video layers
            // below it, down to its reach.
            for (index, layer) in timeline.layers.enumerated() where layer.kind == .video {
                for clip in layer.clips where uses(clip) {
                    guard clip.source == .adjustment else {
                        add(clip)
                        continue
                    }
                    let span = CMTimeRange(start: clip.startOffset, end: clip.endOffset)
                    for below in timeline.layers[(index + 1)...] where below.kind == .video {
                        for reached in below.clips where !reached.source.isAdjustmentSource {
                            let range = CMTimeRange(start: reached.startOffset, end: reached.endOffset)
                            if range.intersection(span).duration > .zero { add(reached) }
                        }
                        if below.id == clip.reach { break }
                    }
                }
            }
        }
        return found
    }

    // MARK: Making

    /// Makes `stretch`'s mattes: reads its frames once for the engine to
    /// look at them all (`SubjectMasker`), then again to settle each, and
    /// keeps each in `store`.
    nonisolated static func make(
        _ stretch: Stretch, into store: SubjectMaskStore, progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let asset = MediaFile.asset(at: stretch.url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw FrameScorer.ScoringError.noVideoTrack
        }
        let handedOver = HandedOver(value: (asset, track))
        try await SampleReading.run { isCancelled in
            let (asset, track) = handedOver.value
            // The frames' numbers, read without decoding them.
            let numbers = try Frames.times(asset: asset, track: track, range: stretch.range).map {
                SubjectMaskStore.frame(at: $0, frameDuration: stretch.frameSeconds)
            }
            if isCancelled() { throw CancellationError() }
            // The engine asks for each frame in turn, so it is handed them
            // as they are read; none is held.
            var looked = Frames(asset: asset, track: track, range: stretch.range)
            try looked.start()
            var lookedAt = 0
            let masker = try SubjectMasker(frameCount: numbers.count) { _ in
                if isCancelled() { throw CancellationError() }
                guard let (_, picture) = try looked.next() else { throw FrameScorer.ScoringError.readerFailed("frames ran out") }
                lookedAt += 1
                progress(0.5 * Double(lookedAt) / Double(max(1, numbers.count)))
                return picture
            }
            var settled = Frames(asset: asset, track: track, range: stretch.range)
            try settled.start()
            for (index, number) in numbers.enumerated() {
                if isCancelled() { throw CancellationError() }
                guard let (_, picture) = try settled.next() else { break }
                try store.write(masker.frame(index, picture: picture).matte, of: stretch.url, frame: number)
                progress(0.5 + 0.5 * Double(index + 1) / Double(max(1, numbers.count)))
            }
        }
    }

    /// The frames of a stretch of a file, in order, as BGRA pictures.
    private struct Frames {
        let asset: AVAsset
        let track: AVAssetTrack
        let range: CMTimeRange
        private var reader: AVAssetReader?
        private var output: AVAssetReaderTrackOutput?

        init(asset: AVAsset, track: AVAssetTrack, range: CMTimeRange) {
            self.asset = asset
            self.track = track
            self.range = range
        }

        mutating func start() throws {
            let reader = try AVAssetReader(asset: asset)
            reader.timeRange = range
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            ])
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { throw FrameScorer.ScoringError.readerFailed("unsupported video format") }
            reader.add(output)
            guard reader.startReading() else {
                throw FrameScorer.ScoringError.readerFailed(reader.error?.localizedDescription ?? "unknown error", underlying: reader.error)
            }
            self.reader = reader
            self.output = output
        }

        /// The times, in seconds, of the frames inside `range`, as `next`
        /// gives them, without decoding them.
        static func times(asset: AVAsset, track: AVAssetTrack, range: CMTimeRange) throws -> [Double] {
            let reader = try AVAssetReader(asset: asset)
            reader.timeRange = range
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { throw FrameScorer.ScoringError.readerFailed("unsupported video format") }
            reader.add(output)
            guard reader.startReading() else {
                throw FrameScorer.ScoringError.readerFailed(reader.error?.localizedDescription ?? "unknown error", underlying: reader.error)
            }
            var times: [Double] = []
            while let sample = output.copyNextSampleBuffer() {
                let time = CMSampleBufferGetPresentationTimeStamp(sample)
                // A sample without pictures, or outside the range, isn't
                // one `next` gives.
                guard CMSampleBufferGetNumSamples(sample) > 0, time >= range.start, time < range.end else { continue }
                times.append(time.seconds)
            }
            if reader.status == .failed {
                throw FrameScorer.ScoringError.readerFailed(reader.error?.localizedDescription ?? "unknown error", underlying: reader.error)
            }
            // Decoded, they come in presentation order.
            return times.sorted()
        }

        /// The next frame inside the range and its time in seconds; nil at
        /// the end.
        mutating func next() throws -> (Double, SubjectPicture)? {
            guard let output, let reader else { return nil }
            while let sample = output.copyNextSampleBuffer() {
                let time = CMSampleBufferGetPresentationTimeStamp(sample)
                // The reader starts at the sync frame before the range.
                guard time >= range.start, time < range.end, let pixels = CMSampleBufferGetImageBuffer(sample) else { continue }
                return (time.seconds, Self.picture(of: pixels))
            }
            if reader.status == .failed {
                throw FrameScorer.ScoringError.readerFailed(reader.error?.localizedDescription ?? "unknown error", underlying: reader.error)
            }
            return nil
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
