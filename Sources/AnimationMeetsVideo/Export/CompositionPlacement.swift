import AVFoundation
import CoreMedia
import Foundation

// What a composition is built from on its way to being one: media placed
// in root time, the tracks hosting it, and the clips to draw.

/// Track metadata for one media file, loaded once and reused across the many
/// rebuilds an editing session triggers.
struct MediaTrackInfo: @unchecked Sendable {
    /// The file it was read from, as asked for.
    var url: URL
    let asset: AVURLAsset
    let video: AVAssetTrack?
    let audio: AVAssetTrack?
    let videoRange: CMTimeRange
    let audioRange: CMTimeRange
    /// How many channels its sound has; 0 without sound.
    var audioChannels = 0
    /// Whether its sound is stored as linear PCM rather than compressed
    /// (AAC, ALAC, Opus, AC-3...): compressed sound plays from a decoded
    /// copy (`DecodedSoundCopies`).
    var audioIsLinearPCM = false
    /// From a decoded frame's pixels to the picture as shown: stretched to
    /// the shape its pixels have when they aren't square
    /// (`PixelShape`), then the track's preferredTransform, shifted so the
    /// rotated frame's origin is (0, 0); and the size of the picture as
    /// shown, rotation applied.
    let orientedTransform: CGAffineTransform
    let orientedSize: CGSize
    /// The size of the video's frames as stored, in pixels, when its codec
    /// can't carry transparency; nil when the frames may have some, or
    /// there is no video.
    var opaqueSize: CGSize?
    /// The colors its pictures are decoded in: those its track is tagged
    /// with, or for an untagged track those the decoder takes them to be;
    /// nil without video, or with colors the compositor doesn't know.
    var colors: SourceColors?
    /// The formats its picture track names, and the matrix the decoder
    /// takes one that names none to have: what a composition's track says
    /// its footage is (`declareFootage`).
    var pictureFormats: [CMFormatDescription] = []
    var decodedMatrix: String?
    /// How much later than asked its pictures are read: one tick of the
    /// video track's timescale, at most a quarter of a frame. A frame is
    /// shown from its time stamp on, and files whose stamps are rounded to
    /// a coarse timescale (1 ms from a Matroska file remuxed to MP4, 90 kHz
    /// from MPEG-TS, QuickTime's 600) stamp many frames a hair after their
    /// frame time, which then showed the frame before: a 23.976 fps file at
    /// 90 kHz showed every fourth frame twice and never the next. Read a
    /// tick late, each frame time falls inside its own frame whichever way
    /// its stamp was rounded; a file on an exact grid is read inside the
    /// same frame as before.
    var videoReadNudge = CMTime.zero
    /// How long a frame lasts in video whose frames are stored out of
    /// order (H.264's and HEVC's B-frames); nil in video stored in order,
    /// as ProRes is. See `CompositionExporter.needsOwnTrack`.
    var reorderedFrame: CMTime?
}

/// The shape of a video track's pixels when they aren't square: the size
/// its frames are stored and decoded at, and the stretch to the size they
/// are shown at, from the pixel aspect ratio in its format description.
/// The clean aperture is left out: the whole stored picture is shown.
struct PixelShape: Equatable {
    let stored: CGSize
    let shown: CGSize

    /// Nil for square pixels, or a format that gives no sizes.
    init?(_ format: CMFormatDescription) {
        let dimensions = CMVideoFormatDescriptionGetDimensions(format)
        let shown = CMVideoFormatDescriptionGetPresentationDimensions(format, usePixelAspectRatio: true, useCleanAperture: false)
        guard dimensions.width > 0, dimensions.height > 0, shown.width > 0, shown.height > 0 else { return nil }
        let stored = CGSize(width: Int(dimensions.width), height: Int(dimensions.height))
        guard abs(shown.width - stored.width) > 0.01 || abs(shown.height - stored.height) > 0.01 else { return nil }
        self.stored = stored
        self.shown = shown
    }

    var stretch: CGAffineTransform {
        CGAffineTransform(scaleX: shown.width / stored.width, y: shown.height / stored.height)
    }
}

actor MediaTrackCache {
    static let shared = MediaTrackCache()
    private var entries: [URL: MediaTrackInfo] = [:]

    func forget(_ url: URL) {
        entries[url] = nil
    }

    /// Reads the files not known yet, several at once, for `info` to have
    /// them: a build asks for them one by one. One that can't be read is
    /// left for the build to find.
    func prepare(_ urls: Set<URL>) async {
        let unknown = urls.filter { entries[$0] == nil }
        guard unknown.count > 1 else { return }
        _ = await severalAtOnce(Array(unknown)) { url in _ = try? await self.info(for: url) }
    }

    /// When to read `url` for the frame a timeline shows at `time` of it:
    /// a tick late, as a build reads it (`MediaTrackInfo.videoReadNudge`).
    /// For pictures read straight from a file.
    func readTime(_ time: CMTime, in url: URL) async -> CMTime {
        CMTimeAdd(time, (try? await info(for: url))?.videoReadNudge ?? .zero)
    }

    func info(for url: URL) async throws -> MediaTrackInfo {
        if let cached = entries[url] { return cached }

        let asset = MediaFile.asset(at: url)
        let video = try await asset.loadTracks(withMediaType: .video).first
        let audio = try await asset.loadTracks(withMediaType: .audio).first

        var videoRange = CMTimeRange.invalid
        var audioRange = CMTimeRange.invalid
        var transform = CGAffineTransform.identity
        var size = CGSize.zero
        var opaqueSize: CGSize?
        var colors: SourceColors?
        var formats: [CMFormatDescription] = []
        var decodedMatrix: String?
        var nudge = CMTime.zero
        var reorderedFrame: CMTime?
        if let video {
            if try await video.load(.requiresFrameReordering) {
                let rate = try await video.load(.nominalFrameRate)
                reorderedFrame = CMTime(seconds: 1 / Double(rate > 0 ? rate : 24), preferredTimescale: 240_000)
            }
            videoRange = try await video.load(.timeRange)
            let natural = try await video.load(.naturalSize)
            let preferred = try await video.load(.preferredTransform)
            formats = try await video.load(.formatDescriptions)
            let format = formats.first
            // A frame is decoded at its stored size; with pixels that
            // aren't square that isn't the size it is shown at, which
            // `naturalSize` already is. Drawn as if they were the same, a
            // DVD's 720×480 at 32:27 came out squeezed to 4:3 and was
            // passed through unstretched (code-review-notes.md, F155).
            let shape = format.flatMap(PixelShape.init)
            let stored = shape?.stored ?? natural
            let toShown = (shape?.stretch ?? .identity).concatenating(preferred)
            let rect = CGRect(origin: .zero, size: stored).applying(toShown)
            transform = toShown.concatenating(CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
            size = rect.size
            if let format, Self.isOpaque(format) {
                opaqueSize = stored
            }
            colors = format.flatMap { SourceColors(format: $0) }
            let namesMatrix = format.map { CMFormatDescriptionGetExtension($0, extensionKey: kCMFormatDescriptionExtension_YCbCrMatrix) != nil }
            if colors == nil || namesMatrix != true {
                let decoded = await Self.decodedTags(at: url)
                colors = colors ?? decoded?.colors
                decodedMatrix = decoded?.matrix
            }
            nudge = Self.readNudge(
                timescale: try await video.load(.naturalTimeScale), frameRate: Double(try await video.load(.nominalFrameRate))
            )
        }
        var channels = 0
        var linearPCM = false
        if let audio {
            audioRange = try await audio.load(.timeRange)
            if let format = try await audio.load(.formatDescriptions).first,
               let basic = CMAudioFormatDescriptionGetStreamBasicDescription(format) {
                channels = Int(basic.pointee.mChannelsPerFrame)
                linearPCM = basic.pointee.mFormatID == kAudioFormatLinearPCM
            }
        }

        let info = MediaTrackInfo(
            url: url.standardizedFileURL,
            asset: asset,
            video: video,
            audio: audio,
            videoRange: videoRange,
            audioRange: audioRange,
            audioChannels: channels,
            audioIsLinearPCM: linearPCM,
            orientedTransform: transform,
            orientedSize: size,
            opaqueSize: opaqueSize,
            colors: colors,
            pictureFormats: formats,
            decodedMatrix: decodedMatrix,
            videoReadNudge: nudge,
            reorderedFrame: reorderedFrame
        )
        entries[url] = info
        return info
    }

    /// The colors and matrix the decoder tags the first frame of `url`'s
    /// picture with, for a track that names none. The compositor can't read
    /// them from the frames it is handed, which are tagged as the
    /// timeline's (F153, F235). Read on a queue of its own, since a read
    /// blocks its thread (F159).
    static func decodedTags(at url: URL) async -> (colors: SourceColors?, matrix: String?)? {
        let asset = MediaFile.asset(at: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first else { return nil }
        // The caller waits, and nothing else touches the two meanwhile.
        let held = Held((track, asset))
        return await withCheckedContinuation { continuation in
            decodeQueue.async {
                let (track, asset) = held.value
                guard let reader = try? AVAssetReader(asset: asset) else { return continuation.resume(returning: nil) }
                let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_64RGBAHalf,
                ])
                let buffers = OutputBuffers(of: output, from: reader)
                do { try reader.start() } catch { return continuation.resume(returning: nil) }
                defer { reader.cancelReading() }
                let buffer = buffers.next().flatMap(CMSampleBufferGetImageBuffer)
                continuation.resume(returning: buffer.map {
                    (SourceColors(buffer: $0), CVBufferCopyAttachment($0, kCVImageBufferYCbCrMatrixKey, nil) as? String)
                })
            }
        }
    }

    /// Concurrent: `prepare` has a few files read at once, builds one.
    private static let decodeQueue = DispatchQueue(
        label: "MediaTrackCache.decodedTags", qos: .userInitiated, attributes: .concurrent
    )

    private struct Held<Value>: @unchecked Sendable {
        let value: Value
        init(_ value: Value) { self.value = value }
    }

    /// One tick of `timescale`, at most a quarter of a frame at
    /// `frameRate` (`MediaTrackInfo.videoReadNudge`), where stamps can have
    /// been rounded. Where a frame is a whole number of ticks (24 fps in
    /// 1/24 s or 1/600, 23.976 in 1/24000), its stamps are its frame times
    /// exactly, and the nudge is only `exactGridNudge`: a tick of the
    /// timescale there moved every moment up to a quarter frame later, so
    /// a 24 fps file on a 60 fps timeline showed a frame a timeline frame
    /// early (code-review-notes.md, F137).
    static func readNudge(timescale: CMTimeScale, frameRate: Double) -> CMTime {
        guard timescale > 0 else { return .zero }
        let tick = CMTime(value: 1, timescale: timescale)
        guard frameRate > 0, frameRate.isFinite else { return tick }
        let ticksPerFrame = Double(timescale) / frameRate
        if ticksPerFrame >= 0.999, abs(ticksPerFrame - ticksPerFrame.rounded()) < 0.01 {
            return CMTimeMinimum(tick, exactGridNudge)
        }
        return CMTimeMinimum(tick, CMTime(seconds: 0.25 / frameRate, preferredTimescale: 1_000_000))
    }

    /// The nudge for stamps on their frames' times: the grid a ramp's
    /// times are kept on (`TimelineClip.nearestTick`), so one that lands a
    /// hair before its frame still reads it.
    static let exactGridNudge = CMTime(value: 1, timescale: 240_000)

    /// Whether frames in `format` have no transparency: those of codecs
    /// without an alpha channel, and ProRes 4444 written 24 bits deep.
    /// Unknown codecs count as transparent.
    static func isOpaque(_ format: CMFormatDescription) -> Bool {
        switch CMFormatDescriptionGetMediaSubType(format) {
        case kCMVideoCodecType_H264, kCMVideoCodecType_HEVC,
             kCMVideoCodecType_AppleProRes422, kCMVideoCodecType_AppleProRes422HQ,
             kCMVideoCodecType_AppleProRes422LT, kCMVideoCodecType_AppleProRes422Proxy,
             kCMVideoCodecType_MPEG4Video, kCMVideoCodecType_MPEG2Video, kCMVideoCodecType_JPEG:
            return true
        case kCMVideoCodecType_AppleProRes4444, kCMVideoCodecType_AppleProRes4444XQ:
            let depth = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_Depth) as? Int
            return depth == 24
        default:
            return false
        }
    }
}

extension EditingProject {
    /// The files whose tracks a build of `timelineID` reads: those its
    /// clips and the timelines nested in it play.
    func filesPlayed(in timelineID: UUID) -> Set<URL> {
        let media = Dictionary(clips.map { ($0.id, $0) }) { first, _ in first }
        var files: Set<URL> = [], visited: Set<UUID> = [], waiting = [timelineID]
        while let id = waiting.popLast() {
            guard visited.insert(id).inserted, let timeline = timeline(id: id) else { continue }
            for clip in timeline.layers.flatMap(\.clips) {
                switch clip.source {
                case .media(let id):
                    if let media = media[id], media.kind != .image, let url = media.url { files.insert(url) }
                case .timeline(let id): waiting.append(id)
                case .adjustment, .graphic: break
                }
            }
        }
        return files
    }
}

/// One piece of media placed at an absolute time in the root timeline.
final class Placement {
    /// A stretch of the file played over a stretch of root time. They are
    /// the same length unless the clip is retimed, when the file is played
    /// faster or slower.
    struct Piece {
        var file: CMTimeRange
        var at: CMTime
        var duration: CMTime
    }

    let info: MediaTrackInfo
    /// How its footage runs on past the file's end, and where the file's
    /// original time starts in it; nil when it ends.
    var fold: (times: SourceFold, alignment: CMTime)?
    /// In order, one after the other.
    private(set) var pieces: [Piece]
    /// The retimed nested timelines it is in, whose time its pieces are in
    /// until `settle` moves them to root time.
    var nesting = NestedTime()
    /// How much later it plays than the footage it was copied from
    /// (`shifted`), in its own timeline's time.
    private(set) var delay = CMTime.zero
    /// Which of the file's streams to use; detached audio and its picture
    /// each play only one.
    var includesVideo: Bool
    var includesAudio: Bool

    /// Where the picture ended up in the composition, set when its track is
    /// built; nil if the file has none there.
    var trackID = kCMPersistentTrackID_Invalid
    var drawRange: CMTimeRange?
    /// The file time drawn at the start of `drawRange`.
    var drawSourceStart = CMTime.zero
    /// The ProRes copies its picture is read from (`ViewerCopies`), by file
    /// name; empty when it is read from the original.
    var copiesRead: [String] = []

    init(info: MediaTrackInfo, pieces: [Piece], includesVideo: Bool, includesAudio: Bool) {
        self.info = info
        self.pieces = pieces
        self.includesVideo = includesVideo
        self.includesAudio = includesAudio
    }

    /// Footage played unchanged: `file` starting at `at`.
    convenience init(info: MediaTrackInfo, file: CMTimeRange, at: CMTime, includesVideo: Bool, includesAudio: Bool) {
        self.init(info: info, pieces: [Piece(file: file, at: at, duration: file.duration)], includesVideo: includesVideo, includesAudio: includesAudio)
    }

    func copy() -> Placement {
        let copy = Placement(info: info, pieces: pieces, includesVideo: includesVideo, includesAudio: includesAudio)
        copy.fold = fold
        return copy
    }

    /// The same footage later in root time by `delay`, and later in the file
    /// by `fileShift`, cut where this placement ends: a copy drawn from
    /// earlier moments is only seen while the clip is. Left to run on by
    /// its delay, its track outlasted the clip, the composition ran to it,
    /// and an export with Trails ended in black frames
    /// (code-review-notes.md, F158). A copy delayed past the clip's end
    /// has no pieces.
    func shifted(by delay: CMTime = .zero, inFileBy fileShift: CMTime = .zero) -> Placement {
        let end = self.end
        let copy = Placement(
            info: info,
            pieces: pieces.flatMap { piece in
                let moved = Piece(
                    file: CMTimeRange(start: CMTimeAdd(piece.file.start, fileShift), duration: piece.file.duration),
                    at: CMTimeAdd(piece.at, delay), duration: piece.duration
                )
                // Shifted past the end of footage that runs on, it goes
                // on as the footage does.
                guard let fold, fileShift != .zero else { return [moved] }
                return moved.folded(by: fold.times.forSourceTimes, alignment: fold.alignment)
            }.compactMap { $0.ending(by: end) },
            includesVideo: includesVideo, includesAudio: includesAudio
        )
        copy.fold = fold
        copy.delay = CMTimeAdd(self.delay, delay)
        return copy
    }

    /// Moves its pieces from a retimed nested timeline's time to root time,
    /// whose frames are `frame` long.
    func settle(frame: CMTime) {
        guard !nesting.isEmpty else { return }
        pieces = pieces.flatMap { nesting.rootPieces(of: $0, frame: frame, forSound: !includesVideo) }.sorted { $0.at < $1.at }
    }

    /// The first moment of root time the placement plays from.
    var start: CMTime { pieces.first?.at ?? .zero }

    /// The moment of root time the placement stops playing.
    var end: CMTime { pieces.last.map { CMTimeAdd($0.at, $0.duration) } ?? .zero }
}

/// What else is built from a clip's footage besides the clip itself: the
/// frame after, for Blend, and the footage earlier, for Echo and Trails.
struct PlacementExtras {
    var next: Placement?
    var opticalFlow = false
    var echoes: [(placement: Placement, strength: Double)] = []
    var trails: [(placement: Placement, strength: Double)] = []
    /// For Feedback and Slit-Scan: the footage at earlier moments.
    var moments: [Placement] = []
    /// For Flow Smear: the footage some frames ahead in the file.
    var ahead: Placement?
    var frameDuration = CMTime.zero
    var alignmentOffset = CMTime.zero
    /// The end of the clip's trim, in its source time (`MediaDraw.trimEnd`).
    var trimEnd: CMTime?
    /// How the clip's source time falls in the file (`MediaDraw.fold`).
    var fold: SourceFold?
}

/// An ordered run of non-overlapping placements that share composition
/// tracks.
final class TrackHost {
    var placements: [Placement] = []
    /// The volumes the track plays through: the clip's own if it has one,
    /// the layer's if it has one, then those of the clips and layers of the
    /// timelines it is nested in.
    var volume: [MixStage] = []
    /// How the sound is retimed, when it is; nil to leave it to AVFoundation.
    var pitch: AVAudioTimePitchAlgorithm?

    init(placements: [Placement] = [], volume: [MixStage] = [], pitch: AVAudioTimePitchAlgorithm? = nil) {
        self.placements = placements
        self.volume = volume
        self.pitch = pitch
    }
}

/// A picture an effect takes, on its way to being an `InputDraw`.
enum BuildInput {
    case track(Placement, base: CGAffineTransform)
    case group(frameSize: CGSize, toOuter: CGAffineTransform, children: [BuildNode])
}

/// What makes a nested timeline a pattern, on its way to being a
/// `PatternPlan`.
struct BuildPattern {
    var layout: PatternLayout
    /// Holds the cell's stack, so that it is put in root time with the
    /// layers' clips.
    var cell: BuildNode
    /// The frame of the timeline the clip is in.
    var outerFrame: CGSize
    var cutLayers: Set<UUID>
    var plainLayers: Set<UUID> = []
    var stillLayers: Set<UUID> = []
    var dimsNeighbors = false
    var waveDuration: CMTime?

    func plan(of frameSize: CGSize) -> PatternPlan {
        var plan = PatternPlan(layout: layout, cell: cell.stack, frameSize: frameSize, outerFrame: outerFrame, cutLayers: cutLayers, plainLayers: plainLayers)
        plan.still.stillLayers = stillLayers
        plan.still.dimsNeighbors = dimsNeighbors
        plan.waveDuration = waveDuration
        return plan
    }
}

/// A clip on its way to being a `DrawClip`, once the composition's tracks
/// exist.
final class BuildNode {
    enum Content {
        case media(Placement, base: CGAffineTransform, extras: PlacementExtras)
        /// A still, drawn throughout the node's range with no track. Its
        /// trails are its own picture at earlier moments.
        case still(StillPicture, url: URL, base: CGAffineTransform, frozen: FrozenDraw?, trails: [(delay: CMTime, strength: Double)])
        case group(frameSize: CGSize, toOuter: CGAffineTransform, passThrough: Bool, children: [BuildNode], pattern: BuildPattern? = nil)
        case adjustment(reachedLayerIDs: Set<UUID>, reachesAll: Bool)
        /// A shape clip, drawn throughout the node's range.
        case graphic
        /// A masked layer's clips with the mask layer's (`MaskedDraw`),
        /// drawn wherever the layer has one.
        case masked(clips: [BuildNode], mask: [BuildNode], mode: MatteMode, maskID: UUID, isShared: Bool)
    }

    let content: Content
    var stack: ClipStack
    /// Where the clip is drawn in root time, for a group, an adjustment or a
    /// still. Footage's is where its track puts it.
    private(set) var range: CMTimeRange
    /// For a still in a retimed nested timeline, where each of its trails
    /// is drawn in root time.
    private var trailRanges: [CMTimeRange]?
    let owner: UUID
    /// The layer of its timeline the clip is on.
    let layerID: UUID
    /// The pictures its effects take, by the ID of the effect.
    let inputs: [UUID: BuildInput]

    init(content: Content, stack: ClipStack, range: CMTimeRange, owner: UUID, layerID: UUID, inputs: [UUID: BuildInput] = [:]) {
        self.content = content
        self.stack = stack
        self.range = range
        self.owner = owner
        self.layerID = layerID
        self.inputs = inputs
    }

    /// `nodes` and every node inside them, each once: a nested timeline
    /// drawn past a cut too shares its children with the one before it.
    static func all(in nodes: [BuildNode]) -> [BuildNode] {
        var seen: Set<ObjectIdentifier> = []
        var found: [BuildNode] = []
        func visit(_ node: BuildNode) {
            guard seen.insert(ObjectIdentifier(node)).inserted else { return }
            found.append(node)
            if case .group(_, _, _, let children, let pattern) = node.content {
                children.forEach(visit)
                if let pattern { visit(pattern.cell) }
            }
            if case .masked(let clips, let mask, _, _, _) = node.content { (clips + mask).forEach(visit) }
            for case .group(_, _, let children) in node.inputs.values { children.forEach(visit) }
        }
        nodes.forEach(visit)
        return found
    }

    /// Moves its range from a retimed nested timeline's time to root time,
    /// whose frames are `frame` long.
    func settle(frame: CMTime) {
        let nesting = stack.nesting
        guard !nesting.isEmpty, range.isValid else { return }
        if case .still(_, _, _, _, let trails) = content {
            trailRanges = trails.map {
                nesting.rootRange(showing: CMTimeRange(start: CMTimeAdd(range.start, $0.delay), duration: range.duration), frame: frame)
            }
        }
        range = nesting.rootRange(showing: range, frame: frame)
    }

    /// The inputs, drawn from tracks that now exist; one the file has no
    /// frames for is left out.
    func frozenInputs() -> [UUID: InputDraw] {
        inputs.compactMapValues { input -> InputDraw? in
            switch input {
            case .track(let placement, let base):
                guard let range = placement.drawRange else { return nil }
                let source = InputSource(url: placement.info.url, pieces: placement.pieces.map { .init(file: $0.file, at: $0.at, duration: $0.duration) })
                return InputDraw.track(
                    TrackCopy(trackID: placement.trackID, range: range, strength: 1, source: source, colors: placement.info.colors), base: base
                )
            case .group(let frameSize, let toOuter, let children):
                let drawn = children.compactMap { $0.frozen() }
                guard !drawn.isEmpty else { return nil }
                return InputDraw.group(GroupDraw(frameSize: frameSize, toOuter: toOuter, passThrough: false, children: drawn))
            }
        }
    }

    /// Nil for a picture the file has no frames for.
    func frozen() -> DrawClip? {
        switch content {
        case .media(let placement, let base, let extras):
            guard let range = placement.drawRange else { return nil }
            // The file's own, not the reference movie a Matroska file is
            // read through: mattes, thumbnails and stamps are kept by it.
            let url = placement.info.url
            func copy(_ extra: Placement, _ strength: Double) -> TrackCopy? {
                extra.drawRange.map {
                    TrackCopy(trackID: extra.trackID, range: $0, strength: strength,
                              delay: extra.nesting.isEmpty ? CMTimeSubtract($0.start, range.start) : extra.delay)
                }
            }
            return DrawClip(
                content: .media(MediaDraw(
                    trackID: placement.trackID, base: base, url: url,
                    sourceStart: placement.drawSourceStart, segmentStart: range.start,
                    frameDuration: extras.frameDuration, alignmentOffset: extras.alignmentOffset,
                    nextFrame: extras.next.flatMap { copy($0, 1) },
                    opticalFlow: extras.opticalFlow,
                    trimEnd: extras.trimEnd,
                    fold: extras.fold,
                    echoes: extras.echoes.compactMap { copy($0.placement, $0.strength) },
                    trails: extras.trails.compactMap { copy($0.placement, $0.strength) },
                    moments: extras.moments.compactMap { copy($0, 1) },
                    ahead: extras.ahead.flatMap { copy($0, 1) },
                    opaqueSize: placement.info.opaqueSize,
                    colors: placement.info.colors,
                    copiesRead: placement.copiesRead
                )),
                stack: stack, range: range, owner: owner, layerID: layerID, inputs: frozenInputs()
            )
        case .still(let picture, let url, let base, let frozen, let trails):
            return DrawClip(
                content: .media(MediaDraw(
                    trackID: kCMPersistentTrackID_Invalid, base: base, url: url,
                    sourceStart: .zero, segmentStart: range.start,
                    trails: trails.enumerated().map { index, trail in
                        TrackCopy(
                            trackID: kCMPersistentTrackID_Invalid,
                            range: trailRanges?[index] ?? CMTimeRange(start: CMTimeAdd(range.start, trail.delay), duration: range.duration),
                            strength: trail.strength, delay: trail.delay
                        )
                    },
                    still: picture, frozen: frozen
                )),
                stack: stack, range: range, owner: owner, layerID: layerID, inputs: frozenInputs()
            )
        case .masked(let clips, let mask, let mode, let maskID, let isShared):
            let drawn = clips.compactMap { $0.frozen() }
            guard let first = drawn.first else { return nil }
            let range = drawn.dropFirst().reduce(first.range) { $0.union($1.range) }
            return DrawClip(
                content: .masked(MaskedDraw(
                    clips: drawn, mask: mask.compactMap { $0.frozen() }, mode: mode, maskID: maskID, isShared: isShared
                )),
                stack: .none, range: range, owner: owner, layerID: layerID
            )
        case .graphic:
            return DrawClip(content: .graphic, stack: stack, range: range, owner: owner, layerID: layerID, inputs: frozenInputs())
        case .adjustment(let reachedLayerIDs, let reachesAll):
            return DrawClip(
                content: .adjustment(AdjustmentDraw(reachedLayerIDs: reachedLayerIDs, reachesAll: reachesAll)),
                stack: stack, range: range, owner: owner, layerID: layerID, inputs: frozenInputs()
            )
        case .group(let frameSize, let toOuter, let passThrough, let children, let pattern):
            let drawn = children.compactMap { $0.frozen() }
            guard !drawn.isEmpty else { return nil }
            return DrawClip(
                content: .group(GroupDraw(
                    frameSize: frameSize, toOuter: toOuter, passThrough: passThrough, children: drawn,
                    pushesTransforms: !drawn.contains { $0.everyClip.contains { $0.stack.dependsOnPixelSize } },
                    pattern: pattern?.plan(of: frameSize)
                )),
                stack: stack, range: range, owner: owner, layerID: layerID, inputs: frozenInputs()
            )
        }
    }
}

/// A stretch of the timeline with the clips drawn in it, top first.
struct PlannedRange {
    var range: CMTimeRange
    var clips: [DrawClip]
    var segment: RenderSegment
    /// The track whose frames are the stretch's as they are, when that is
    /// all it is.
    var passthrough: CMPersistentTrackID?
    /// Tracks the player decodes through the stretch without its drawing
    /// them (`LayeredInstruction.decodedOnly`).
    var decodedOnly: [CMPersistentTrackID] = []
}

extension Placement.Piece {
    /// The piece, whose file time runs on past the file's end, as pieces
    /// that each read what plays there. Restarts are placed on a grid the
    /// file's reads are exact on (`CompositionExporter.reversedPieceTimescale`).
    func folded(by fold: SourceFold, alignment: CMTime) -> [Placement.Piece] {
        let start = CMTimeSubtract(file.start, alignment), end = CMTimeSubtract(file.end, alignment)
        // One moment held for the piece's length, or so short a stretch
        // that it can hold no restart to see.
        guard file.duration > SourceFold.tolerance, file.duration > CompositionExporter.reversedPieceSpan else {
            return fold.time(start).map {
                [Placement.Piece(file: CMTimeRange(start: CMTimeAdd($0, alignment), duration: file.duration), at: at, duration: duration)]
            } ?? []
        }
        let isPlain = duration == file.duration
        let pace = duration.seconds / file.duration.seconds
        func placed(_ time: CMTime) -> CMTime {
            if time == start { return at }
            if time == end { return CMTimeAdd(at, duration) }
            let into = CMTimeSubtract(time, start)
            return CMTimeAdd(at, isPlain ? into : CMTime(
                seconds: into.seconds * pace, preferredTimescale: CompositionExporter.reversedPieceTimescale
            ))
        }
        return fold.stretches(from: start, to: end).compactMap { stretch in
            let from = placed(stretch.from), to = placed(stretch.to)
            guard to > from else { return nil }
            let read = stretch.isHeld ? CompositionExporter.reversedPieceSpan : stretch.source.duration
            return Placement.Piece(
                file: CMTimeRange(start: CMTimeAdd(stretch.source.start, alignment), duration: read), at: from, duration: CMTimeSubtract(to, from)
            )
        }
    }

    /// The part of the piece the file has frames for, where it plays in
    /// root time, and for how long: the piece itself unless the file runs
    /// out at one end, when the footage that is left plays for the share of
    /// the piece's time it has the share of the piece's file for. Nil when
    /// none of it is in the file.
    func within(_ available: CMTimeRange) -> (file: CMTimeRange, at: CMTime, length: CMTime)? {
        let kept = file.intersection(available)
        guard kept.isValid, kept.duration > .zero else { return nil }
        guard kept != file else { return (file, at, duration) }
        let ratio = file.duration.seconds > 0 ? duration.seconds / file.duration.seconds : 1
        let skipped = CMTimeSubtract(kept.start, file.start)
        return (
            kept,
            duration == file.duration ? CMTimeAdd(at, skipped) : CMTimeAdd(at, CMTimeMultiplyByFloat64(skipped, multiplier: ratio)),
            duration == file.duration ? kept.duration : CMTimeMultiplyByFloat64(kept.duration, multiplier: ratio)
        )
    }

    /// The piece played no later than `end` in root time: itself when it
    /// ends by then, nil when it starts at or after it, and otherwise its
    /// start, with the share of its file it plays in the time left. A
    /// retimed piece reads its file at its own ratio; one so short a share
    /// would read nothing (a backwards piece reads a moment, not a span)
    /// keeps its read and shows it for the time left.
    func ending(by end: CMTime) -> Placement.Piece? {
        guard at < end else { return nil }
        let length = CMTimeSubtract(end, at)
        guard length < duration else { return self }
        guard duration != file.duration else {
            return Placement.Piece(file: CMTimeRange(start: file.start, duration: length), at: at, duration: length)
        }
        let share = CMTimeMultiplyByFloat64(file.duration, multiplier: length.seconds / duration.seconds)
        let read = share > .zero ? share : file.duration
        return Placement.Piece(file: CMTimeRange(start: file.start, duration: read), at: at, duration: length)
    }
}
