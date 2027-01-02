import AVFoundation
import CoreMedia
import Foundation
import os

import AVFoundation
import CoreMedia
import CryptoKit
import Foundation

enum ProResPreset: String, CaseIterable, Identifiable {
    case proRes422 = "ProRes 422"
    case proRes4444 = "ProRes 4444"

    var id: Self { self }

    /// Whether exports in this format may use the render cache, whose
    /// renders are ProRes 422.
    var reusesRenders: Bool { self == .proRes422 }

    var avPresetName: String {
        switch self {
        case .proRes422: AVAssetExportPresetAppleProRes422LPCM
        case .proRes4444: AVAssetExportPresetAppleProRes4444LPCM
        }
    }
}

enum CompositionError: LocalizedError {
    case emptyTimeline
    case cyclicTimeline
    /// A layer masks itself, through the masks of masks.
    case cyclicMask
    /// Timelines inside timelines past `NestingLimit.deepest` levels.
    case nestedTooDeep
    /// More clips in nested timelines than `NestingLimit.mostClips`.
    case tooManyNestedClips
    /// More clips in the later rounds of patterns and looped clips than
    /// `NestingLimit.mostRepeatedClips`.
    case tooManyRepeatedClips
    /// Adjustment clips holding adjustment clips, or masks of masks, with the timelines they
    /// are in, past `NestingLimit.deepestDrawing` levels, or drawing what
    /// they hold over and over past `NestingLimit.mostDrawings`.
    case stackedTooDeep
    /// A clip's file isn't there; carries the asset's name.
    case missingMedia(String)
    /// The video a matte wipe reads its map from is there but can't be
    /// read; carries its name.
    case unreadableMatte(String)
    /// Text is set in a font this Mac doesn't have; carries its name.
    case missingFont(String)
    case incompatiblePreset
    /// A frame would take more memory than the Mac has (`FrameMemory`).
    case framesTooLarge
    case noExportSession
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptyTimeline: "The timeline has no clips to export."
        case .cyclicTimeline: "This timeline embeds itself, directly or indirectly."
        case .cyclicMask: "A layer of this timeline masks itself, directly or through other masks."
        case .nestedTooDeep: "Timelines are nested more than \(NestingLimit.deepest) deep here, which is more than can be drawn. Take some of them out of the timelines they are in."
        case .tooManyNestedClips: "The timelines nested here add up to more than \(NestingLimit.mostClips.formatted()) clips, counting each one every time it is used, which is more than can be drawn. Use fewer nested timelines, or shorter parts of them."
        case .missingMedia(let name): "\u{201C}\(name)\u{201D} is missing, so the timeline can't be exported. Put the file back, or replace it from the Clips list in the browser."
        case .unreadableMatte(let name): "\u{201C}\(name)\u{201D}, which a Matte Wipe takes its map from or Speed Lines are filled with, can't be read, so the timeline can't be exported. Replace it from the Clips list in the browser, or pick another video in the inspector."
        case .missingFont(let name): "The font \u{201C}\(name)\u{201D} isn't installed, so text set in it can't be exported as it was designed. Install the font, or pick another in the inspector."
        case .tooManyRepeatedClips: "The patterns and looped clips here play again so often that they add up to more than \(NestingLimit.mostRepeatedClips.formatted()) clips, counting each one every time round, which is more than can be drawn. Make the part they repeat longer, use fewer clips in it, or place them for less time."
        case .stackedTooDeep: "Too many adjustment layers, layer masks and nested timelines apply to the same picture at once to be drawn. At most \(NestingLimit.deepestDrawing) can, and fewer when they reach down to different layers. Delete or turn off some of the adjustment layers or masks, or shorten them so fewer overlap."
        case .incompatiblePreset: "The selected ProRes preset can't export this timeline."
        case .framesTooLarge: "Some frames need more memory than this Mac has: the timeline\u{2019}s frame size is too large for the effects on it. Use a smaller frame size, or fewer layers or effects at once, such as Long Shadow, Light Rays and Glow."
        case .noExportSession: "Could not create an export session."
        case .exportFailed(let reason): reason
        }
    }
}

enum CompositionExporter {
    /// Set while building for the viewer: a clip whose file is missing is
    /// left out, as a gap, so the rest of the timeline can still be
    /// watched. Export and background renders stop on it instead
    /// (`CompositionError.missingMedia`), so a gap is never written out.
    @TaskLocal static var skipsMissingMedia = false

    /// Off, a render key resolves every frame of every clip rather than
    /// repeating frames that hold still (`renderKey`), for a test to check
    /// the keys come out the same.
    @TaskLocal static var keysSkipStillFrames = true

    /// Drops what was read from the file at `url`, for when it was replaced
    /// or changed on disk.
    static func forgetCachedMedia(at url: URL) async {
        await MediaTrackCache.shared.forget(url)
        await StillImages.shared.forget(url)
    }

    /// With `forPreview` the viewer may draw at a reduced size, so every
    /// stretch is drawn by the compositor, which has `meter` hear how long
    /// each frame took. Segments already rendered into `cache` play from
    /// there. `lasting` is how much of it to build, all of it for nil.
    /// `planningWith` only has the plan name the renders there it would
    /// play from, as `cache` does, without playing them.
    static func buildComposedTimeline(
        for project: EditingProject,
        timelineID: UUID,
        forPreview: Bool = false,
        meter: RenderMeter? = nil,
        options: DrawingOptions? = nil,
        cache: RenderCache? = nil,
        viewerCopies: ViewerCopyIndex? = nil,
        lasting: CMTime? = nil,
        keepsTransparency: Bool = false,
        planningWith planned: RenderCache? = nil
    ) async throws -> ComposedTimeline {
        // Slivers of gap between clips (a retimed clip's end can't be found
        // closer than a few microseconds) would draw black frames.
        // Disabled clips play as gaps, so the timeline keeps its length
        // when one is at the end.
        let length = lasting ?? project.timeline(id: timelineID)?.duration ?? .zero
        var project = project
        for index in project.timelines.indices {
            project.timelines[index] = project.timelines[index].withoutDisabledClips().closingSlivers()
        }
        guard let timeline = project.timeline(id: timelineID), !timeline.layers.isEmpty else {
            throw CompositionError.emptyTimeline
        }
        // Before anything looks through what is nested in it.
        if let nesting = project.deepestNesting(in: timelineID), nesting > NestingLimit.deepest {
            throw CompositionError.nestedTooDeep
        }
        // As with missing media, the viewer draws a substitute and export
        // stops, so a substitute font is never written out.
        if !forPreview, let font = project.missingFonts(in: timelineID).first {
            throw CompositionError.missingFont(font)
        }
        // What was read of a file is kept after it goes, and its frames
        // would fail one by one with no name to say (F75).
        if !forPreview, let media = project.missingMedia(in: timelineID).first {
            throw CompositionError.missingMedia(media)
        }

        // A build no longer wanted (the viewer moved to another timeline)
        // stops at each stage rather than finishing for nothing.
        try Task.checkCancellation()
        // Matte wipes' maps are read before drawing starts.
        let mattes = await MatteMaps.shared.load(for: project)
        try Task.checkCancellation()
        // The viewer draws noise for a map it can't read; it is never
        // written out (F220).
        if !forPreview, let name = project.unreadMatte(in: timelineID, mattes: mattes) {
            throw CompositionError.unreadableMatte(name)
        }
        await MediaTrackCache.shared.prepare(project.filesPlayed(in: timelineID))
        try Task.checkCancellation()
        let window = CMTimeRange(start: .zero, duration: length)
        var hosts: [TrackHost] = []
        let nodes = try await $skipsMissingMedia.withValue(forPreview) {
            try await flatten(
                project: project,
                timelineID: timelineID,
                visiting: [],
                nesting: NestingLimit(),
                window: window,
                offset: .zero,
                outerVolume: [],
                rootClipID: nil,
                hosts: &hosts
            )
        }
        settleNested(nodes, hosts, frame: timeline.frameDuration)

        let composition = AVMutableComposition()
        var audioTracks: [ComposedAudioTrack] = []
        /// Each retimed sound's track, the source track it plays from and
        /// how it is retimed.
        var retimedSound: [RetimedSoundFlush.Sound] = []
        /// The files read themselves for want of a copy (`ComposedTimeline.originalsRead`).
        var originalsRead: Set<URL> = []
        /// A stretch of some source's picture, to fill time after the last
        /// clip: from its ProRes copy, where that is what plays.
        var filler: (track: AVAssetTrack, range: CMTimeRange)?
        let mix = MixCurves.of(project, forPreview: forPreview)
        /// Where the last sound ends, as placed, before any is moved earlier.
        var soundEnd = CMTime.zero
        /// Clips and layers with a pan; mono sound played through any of
        /// them plays from a stereo copy, which can be panned.
        let panned = Set(mix.pan.keys)

        for host in hosts {
            try Task.checkCancellation()
            var videoTrack: AVMutableCompositionTrack?
            var audioTrack: AVMutableCompositionTrack?
            /// The source track its sound last came from.
            var lastSource: AVAssetTrack?
            /// Every source its sound came from, each once.
            var sources: [SoundSource] = []
            let pans = host.volume.contains { $0.fade == nil && panned.contains($0.id) }
            // The sound effects it plays through hold it back; it starts
            // that much earlier, so it is heard where it was placed.
            let latency = host.volume.filter { $0.fade == nil }
                .flatMap { mix.effects[$0.id] ?? [] }
                .reduce(0) { $0 + AudioEffectUnit.latency(of: $1.kind) }
            let ahead = CMTime(seconds: latency, preferredTimescale: 96_000)

            for placement in host.placements {
                let info = placement.info
                var audioInfo = info
                if pans, placement.includesAudio, info.audioChannels == 1 {
                    // Without its copy the sound plays centered: in the
                    // viewer, which goes on playing; an export would be
                    // written without the pan asked for, and said nothing
                    // (code-review-notes.md, F33), so it stops with why.
                    // The copy is linear PCM, so it also serves sound sped
                    // up below.
                    audioInfo = try await Self.soundCopy(of: info, forPreview: forPreview) {
                        try await StereoProxies.stereo(for: info)
                    } lost: { reason in
                        "is mono, and the stereo copy its pan needs couldn\u{2019}t be made (\(reason)). Export again, or center its pan."
                    }
                } else if placement.includesAudio, info.audio != nil, !info.audioIsLinearPCM {
                    // Compressed sound plays from its decoded copy, so it
                    // isn't decoded again on every pass (DecodedSoundCopies).
                    // Sped up, it must: it stalls a read of the mix for
                    // good (F147), and played goes silent from about 19
                    // times; decoded, neither.
                    let spedUp = host.pitch != nil && DecodedSoundCopies.playsFaster(placement, within: info.audioRange)
                    if forPreview, !spedUp {
                        // The file plays well meanwhile: the viewer reads
                        // it until the copy, made in the background, is
                        // there for its next build.
                        if let copy = await DecodedSoundCopies.existing(for: info) {
                            audioInfo = copy
                        } else {
                            DecodedSoundCopies.prepare(for: info)
                        }
                    } else {
                        // Without the copy the viewer plays the file, silent
                        // that fast, there being nothing better to play; an
                        // export stops with why, sped up as it would stall.
                        audioInfo = try await Self.soundCopy(of: info, forPreview: forPreview) {
                            try await DecodedSoundCopies.decoded(for: info)
                        } lost: { reason in
                            spedUp
                                ? "plays sped up, and the decoded copy that needs couldn\u{2019}t be made (\(reason)). Export again, or play it at its own speed."
                                : "is compressed, and the decoded copy it plays from couldn\u{2019}t be made (\(reason)). Export again."
                        }
                    }
                }
                if let sourceVideo = info.video, placement.includesVideo {
                    // The ProRes copies of the clip's scenes stand in for
                    // the file's picture wherever they hold it, their times
                    // the original's less each copy's offset
                    // (`ViewerCopies`); the original is read where none
                    // does. Every timeline path passes them: the viewer,
                    // renders and export alike (D14).
                    struct Source {
                        var track: AVAssetTrack
                        var offset: CMTime
                        var nudge: CMTime
                        var readable: CMTimeRange
                        var info: MediaTrackInfo
                    }
                    let original = Source(track: sourceVideo, offset: .zero, nudge: info.videoReadNudge, readable: info.videoRange, info: info)
                    var copied: [URL: Source] = [:]
                    func source(for copy: ViewerCopyIndex.Copy?) async -> Source {
                        guard let copy else { return original }
                        if let known = copied[copy.url] { return known }
                        guard let copiedInfo = try? await MediaTrackCache.shared.info(for: copy.url), let track = copiedInfo.video
                        else { return original }
                        let found = Source(
                            track: track, offset: copy.offset, nudge: copiedInfo.videoReadNudge, readable: copiedInfo.videoRange, info: copiedInfo
                        )
                        copied[copy.url] = found
                        return found
                    }
                    var playing: CMTimeRange?
                    /// Its own, or the one the clips before it are on.
                    var track = videoTrack
                    for piece in placement.pieces {
                        guard let (file, at, length) = piece.within(info.videoRange) else { continue }
                        let parts = viewerCopies?.parts(of: info.url, over: file) ?? [(file, nil)]
                        if track == nil || (playing == nil && parts.contains { $0.copy == nil } && Self.needsOwnTrack(file, of: info)) {
                            track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
                            if videoTrack == nil { videoTrack = track }
                        }
                        for (index, part) in parts.enumerated() {
                            // One copy takes over from another a tick
                            // early, as each is read a tick late: a join
                            // that retiming rounds to a hair past its frame
                            // still shows the frame after it, not the last
                            // of the scene before.
                            let start = index == 0 ? part.range.start : CMTimeSubtract(part.range.start, info.videoReadNudge)
                            let end = index == parts.count - 1 ? part.range.end : CMTimeSubtract(part.range.end, info.videoReadNudge)
                            let from = await source(for: part.copy)
                            if let copy = part.copy, from.track !== sourceVideo, !placement.copiesRead.contains(copy.url.lastPathComponent) {
                                placement.copiesRead.append(copy.url.lastPathComponent)
                            }
                            if from.track === sourceVideo { originalsRead.insert(info.url) }
                            if filler == nil {
                                filler = (from.track, CMTimeRange(
                                    start: CMTimeSubtract(start, from.offset), duration: CMTimeSubtract(end, start)
                                ))
                            }
                            let partAt = CMTimeAdd(at, CMTimeSubtract(start, file.start))
                            // A tick late, so a frame stamped a hair after
                            // its time is still the one shown
                            // (`videoReadNudge`). A part that ends with its
                            // file can't be read past its end: it is read
                            // to the end, and the file's last tick, inside
                            // its last frame, fills the tick left over.
                            // Stretching it back instead would undo the
                            // tick by the end.
                            let read = CMTimeRange(
                                start: CMTimeAdd(CMTimeSubtract(start, from.offset), from.nudge), duration: CMTimeSubtract(end, start)
                            )
                            let readable = from.readable
                            if readable.isValid, read.end > readable.end, readable.end > read.start,
                               case let excess = CMTimeSubtract(read.end, readable.end), CMTimeCompare(excess, from.nudge) <= 0 {
                                let main = CMTimeRange(start: read.start, end: readable.end)
                                try track?.insertTimeRange(main, of: from.track, at: partAt)
                                try track?.insertTimeRange(
                                    CMTimeRange(start: CMTimeSubtract(readable.end, excess), duration: excess),
                                    of: from.track, at: CMTimeAdd(partAt, main.duration)
                                )
                            } else {
                                try track?.insertTimeRange(read, of: from.track, at: partAt)
                            }
                            track?.declareFootage(of: from.info, in: timeline.colorSpace)
                        }
                        // Retimed footage plays faster or slower than it was
                        // shot.
                        if length != file.duration {
                            track?.scaleTimeRange(CMTimeRange(start: at, duration: file.duration), toDuration: length)
                        }
                        if playing == nil { placement.drawSourceStart = file.start }
                        let played = CMTimeRange(start: at, duration: length)
                        playing = playing.map { $0.union(played) } ?? played
                    }
                    if let playing {
                        placement.trackID = track?.trackID ?? kCMPersistentTrackID_Invalid
                        placement.drawRange = playing
                    }
                }
                if let sourceAudio = audioInfo.audio, placement.includesAudio {
                    for piece in placement.pieces {
                        guard let placed = piece.within(audioInfo.audioRange) else { continue }
                        soundEnd = CMTimeMaximum(soundEnd, CMTimeAdd(placed.at, placed.length))
                        // Sound played slower than 1/32 or faster than 32
                        // times is silent (`ClipTime.soundSpeeds`).
                        guard ClipTime.playsSound(file: placed.file.duration, over: placed.length) else { continue }
                        guard let (file, at, length) = Self.moved(placed, earlierBy: ahead) else { continue }
                        if audioTrack == nil {
                            audioTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
                        }
                        try audioTrack?.insertTimeRange(file, of: sourceAudio, at: at)
                        lastSource = sourceAudio
                        if !sources.contains(where: { $0.track === sourceAudio }) {
                            sources.append(SoundSource(asset: audioInfo.asset, track: sourceAudio))
                        }
                        if length != file.duration {
                            audioTrack?.scaleTimeRange(CMTimeRange(start: at, duration: file.duration), toDuration: length)
                        }
                    }
                }
            }

            if let audioTrack {
                audioTracks.append(ComposedAudioTrack(track: audioTrack, stages: host.volume, pitch: host.pitch, latency: latency, sources: sources))
                if let pitch = host.pitch, let lastSource {
                    retimedSound.append(RetimedSoundFlush.Sound(track: audioTrack, source: lastSource, pitch: pitch))
                }
            }
        }

        let tree = nodes.compactMap { $0.frozen() }
        // Stills have no track, so with no footage there is nothing to give
        // the composition pictures or a length: a black frame stands in.
        var blank: AVURLAsset?
        if filler == nil, !tree.isEmpty {
            blank = try await BlankFrame.asset()
            if let blank, let track = try await blank.loadTracks(withMediaType: .video).first {
                filler = (track, try await track.load(.timeRange))
            }
        }
        guard composition.duration > .zero || blank != nil else {
            throw CompositionError.emptyTimeline
        }
        // Sound moved earlier for its effects' delay mustn't end the
        // composition early, or what the effects still hold is never heard.
        if composition.duration < soundEnd {
            try await padSound(of: composition, to: soundEnd)
        }
        // Sections and disabled clips can run past the last clip. A
        // composition ends with its last media (an empty edit at the end
        // doesn't count), so a frame of some source is stretched over the
        // rest on a track of its own. No
        // instruction shows that track, so the stretch plays as black. The
        // black frame for stills covers everything, so there is always a
        // video track to draw, however long the sound runs.
        // The composition ends on a frame, so an export writes whole frames
        // and cuts no sound (`wholeFrameRange`): sound running on past the
        // pictures, or an audio clip ending between frames, is followed to
        // the next frame. A gap under a microsecond is left, since a stretch
        // that short can't be made (F138); the export's check reports it.
        let framedEnd = Timeline.frameAligned(CMTimeMaximum(composition.duration, length), toFramesOf: frameDuration(for: timeline.frameRate), .up)
        if composition.duration < framedEnd || blank != nil, let filler,
           blank != nil || CMTimeSubtract(framedEnd, composition.duration).seconds >= 1e-6,
           let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let gap = blank != nil
                ? CMTimeRange(start: .zero, end: framedEnd)
                : CMTimeRange(start: composition.duration, end: framedEnd)
            let piece = CMTimeRange(start: filler.range.start, duration: CMTimeMinimum(filler.range.duration, frameDuration(for: timeline.frameRate)))
            try withExtendedLifetime(blank) {
                try track.insertTimeRange(piece, of: filler.track, at: gap.start)
            }
            track.scaleTimeRange(CMTimeRange(start: gap.start, duration: piece.duration), toDuration: gap.duration)
        }
        guard composition.duration > .zero else {
            throw CompositionError.emptyTimeline
        }
        // Once the length is settled, which this doesn't change.
        let soundEnds = try await RetimedSoundFlush.flush(retimedSound, in: composition)
        for index in audioTracks.indices {
            let entry = audioTracks[index]
            let drained = soundEnds[entry.track.trackID]
            audioTracks[index].isDrained = drained != nil
            // With no room to drain it, its stage rings on all the same,
            // for about 9 ms (F204).
            if entry.pitch != nil {
                if let drained {
                    audioTracks[index].soundEnd = drained
                } else {
                    audioTracks[index].soundEnd = CMTimeRangeGetEnd(try await entry.track.load(.timeRange))
                }
            }
        }

        try Task.checkCancellation()
        var plan = try planRanges(
            tree: tree, overallDuration: composition.duration, allowsPassthrough: !forPreview,
            frameSize: timeline.frameSize, frameRate: timeline.frameRate, colorSpace: timeline.colorSpace,
            canvasMargin: project.canvasMargin, dithers: timeline.dithers, mattes: mattes,
            renders: cache ?? planned
        )
        let canvasMargin = project.canvasMargin
        var cachedKeys: Set<String> = []
        let unrenderedPlan = plan
        if let cache {
            cachedKeys = try await substituteCachedRanges(
                &plan, from: cache, into: composition, frame: frameDuration(for: timeline.frameRate),
                keepsFootageDecoding: forPreview
            )
        }

        try Task.checkCancellation()
        let videoComposition = Self.buildVideoComposition(
            plan: plan,
            hasPictures: !tree.isEmpty,
            renderSize: timeline.frameSize,
            frameRate: timeline.frameRate,
            colorSpace: timeline.colorSpace,
            forPreview: forPreview,
            canvasMargin: canvasMargin,
            meter: meter,
            options: options,
            background: timeline.previewBackground,
            keepsTransparency: keepsTransparency,
            dithers: timeline.dithers,
            mattes: mattes
        )
        // The same timeline drawing every stretch from its clips, which the
        // composition still holds the tracks of, for a drag to follow
        // without swapping the item (see `PlaybackModel.playWithoutRenders`).
        let unrendered = cachedKeys.isEmpty ? nil : Self.buildVideoComposition(
            plan: unrenderedPlan,
            hasPictures: !tree.isEmpty,
            renderSize: timeline.frameSize,
            frameRate: timeline.frameRate,
            colorSpace: timeline.colorSpace,
            forPreview: forPreview,
            canvasMargin: canvasMargin,
            meter: meter,
            options: options,
            background: timeline.previewBackground,
            keepsTransparency: keepsTransparency,
            dithers: timeline.dithers,
            mattes: mattes
        )
        return ComposedTimeline(
            composition: composition, videoComposition: videoComposition,
            segments: plan.map(\.segment), cachedKeys: cachedKeys, audioTracks: audioTracks,
            unrenderedVideoComposition: unrendered,
            originalsRead: originalsRead,
            largestScale: forPreview ? videoComposition.map { FrameMemory.scale(fitting: $0) } ?? 1 : 1,
            largestUnrenderedScale: forPreview ? unrendered.map { FrameMemory.scale(fitting: $0) } ?? 1 : 1
        )
    }

    /// Whether a clip whose first piece plays `file` of `info` can't
    /// follow other footage on its track. With footage before it, a reader
    /// gives a moment of a frame stored after a later one (H.264's and
    /// HEVC's B-frames) as that later one; whole frames read right. A
    /// backwards clip and a pattern held past its end start on a moment
    /// (code-review-notes.md, F225 and F226). ProRes stores its frames in
    /// order, so clips read from their copies share a track.
    static func needsOwnTrack(_ file: CMTimeRange, of info: MediaTrackInfo) -> Bool {
        info.reorderedFrame.map { file.duration.seconds < $0.seconds * 0.99 } ?? false
    }

    /// The track info of a copy of `info`'s sound that `make` makes, which
    /// its sound plays from: `info` itself when there is none, in the
    /// viewer, which goes on playing the file; an export stops instead,
    /// saying the sound of the file `lost` the copy for its reason.
    private static func soundCopy(
        of info: MediaTrackInfo, forPreview: Bool, make: () async throws -> MediaTrackInfo?, lost: (String) -> String
    ) async throws -> MediaTrackInfo {
        func failure(_ reason: String) -> Error {
            CompositionError.exportFailed("The sound of \u{201C}\(info.url.lastPathComponent)\u{201D} \(lost(reason))")
        }
        let copy: MediaTrackInfo?
        do {
            copy = try await make()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if forPreview { return info }
            throw failure(error.localizedDescription)
        }
        if let copy { return copy }
        if !forPreview, info.audio != nil { throw failure("its file can\u{2019}t be looked at") }
        return info
    }

    /// Fills a composition's sound out to `end` with silence on a track of
    /// its own: an empty stretch at the end doesn't count toward its length,
    /// but silence does, and the other tracks' taps run on through it.
    static func padSound(of composition: AVMutableComposition, to end: CMTime) async throws {
        // 16-bit: silence needs no more.
        let silence = StereoProxies.folder.appending(path: "silence-16.caf")
        if !FileManager.default.fileExists(atPath: silence.path) {
            try FileManager.default.createDirectory(at: StereoProxies.folder, withIntermediateDirectories: true)
            guard let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2),
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000)
            else { return }
            buffer.frameLength = 48_000
            for channel in 0..<2 { buffer.floatChannelData![channel].update(repeating: 0, count: 48_000) }
            let partial = StereoProxies.folder.appending(path: "silence-\(UUID().uuidString).caf")
            try AVAudioFile(forWriting: partial, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            ], commonFormat: .pcmFormatFloat32, interleaved: false).write(from: buffer)
            try? FileManager.default.moveItem(at: partial, to: silence)
            try? FileManager.default.removeItem(at: partial)
        }
        // Kept while its track is used: a track whose asset is gone can't
        // be inserted from.
        let asset = AVURLAsset(url: silence)
        guard let source = try await asset.loadTracks(withMediaType: .audio).first,
              let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { return }
        var at = composition.duration
        try withExtendedLifetime(asset) {
            while at < end {
                let length = CMTimeMinimum(CMTimeSubtract(end, at), CMTime(value: 1, timescale: 1))
                try track.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: source, at: at)
                at = CMTimeAdd(at, length)
            }
        }
    }

    /// A stretch of sound placed `earlier` before where it plays, for effects
    /// that hold it back that long. What would fall before the start of the
    /// timeline is left out, in proportion for retimed sound. Nil when none
    /// is left.
    static func moved(
        _ piece: (file: CMTimeRange, at: CMTime, length: CMTime), earlierBy earlier: CMTime
    ) -> (file: CMTimeRange, at: CMTime, length: CMTime)? {
        guard earlier > .zero else { return piece }
        let at = CMTimeSubtract(piece.at, earlier)
        guard at < .zero else { return (piece.file, at, piece.length) }
        let cut = CMTimeMultiplyByFloat64(at, multiplier: -1)
        guard cut < piece.length else { return nil }
        let fileCut = CMTimeMultiplyByFloat64(cut, multiplier: piece.file.duration.seconds / piece.length.seconds)
        return (
            CMTimeRange(start: CMTimeAdd(piece.file.start, fileCut), duration: CMTimeSubtract(piece.file.duration, fileCut)),
            .zero, CMTimeSubtract(piece.length, cut)
        )
    }

    /// Lays `composed`'s sound out as the mix on one track, then a stem for
    /// each layer with sound on a track each, rendered into `scratch`. The
    /// mix is rendered too unless `mixed` (mastered already). Returns the
    /// stems' files; none when the timeline has no sound.
    static func addStems(
        to composed: ComposedTimeline, project: EditingProject, timelineID: UUID, curves: MixCurves, mixed: Bool, in scratch: URL,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> [URL] {
        guard !composed.audioTracks.isEmpty else { return [] }
        let length = composed.composition.duration
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        if !mixed {
            let mix = scratch.appending(path: "mix.caf")
            try await LoudnessMastering.render(composed, curves: curves, limiting: false, to: mix) { progress($0 / 3) }
            try await LoudnessMastering.replaceAudio(of: composed.composition, with: mix)
        }
        let stems = try await AudioExport.exportStems(
            project: project, timelineID: timelineID, named: "stem", in: scratch, asWAV: false,
            progress: { progress(1.0 / 3 + $0 * 2 / 3) }
        )
        for stem in stems { try await LoudnessMastering.addAudio(to: composed.composition, from: stem, upTo: length) }
        return stems
    }

    /// Cancelling the calling task cancels the export, deletes the partial
    /// file, and throws `CancellationError`. A ProRes 422 export plays the
    /// stretches already rendered into `cache` from there instead of
    /// compositing them again; renders are ProRes 422 themselves, so a 4444
    /// export always composites from the sources to keep its extra detail.
    /// The sound is mixed to a file first, without audio taps
    /// (`TapFreeMix`), and mastered to the loudness target unless that is
    /// as mixed (`LoudnessMastering`), which takes the first tenth of the
    /// progress. The picture is read from `viewerCopies`, the ProRes copies
    /// of the clips (D14), wherever they hold it; `onOriginalsRead` is told
    /// the clips of compressed footage read from their own files because
    /// none does. Returns how many rendered segments were reused.
    @discardableResult
    static func export(
        project: EditingProject,
        timelineID: UUID,
        preset: ProResPreset,
        loudness: LoudnessTarget = .asMixed,
        audioTracks: ExportAudioTracks = .mix,
        transparency: Bool = false,
        to url: URL,
        cache: RenderCache? = nil,
        viewerCopies: ViewerCopyIndex? = nil,
        progress: @escaping @Sendable (Double) -> Void = { _ in },
        onMastered: @escaping @Sendable (LoudnessMastering.Report) -> Void = { _ in },
        onOriginalsRead: @escaping @Sendable ([String]) -> Void = { _ in }
    ) async throws -> Int {
        try ExportDestinations.refuseMediaFile(at: url, in: project)
        let composed = try await buildComposedTimeline(
            for: project, timelineID: timelineID, cache: preset.reusesRenders ? cache : nil, viewerCopies: viewerCopies,
            keepsTransparency: keepsTransparency(preset: preset, asked: transparency)
        )
        try FrameMemory.check(composed)
        let compressed = compressedFootage(readBy: composed, in: project)
        if !compressed.isEmpty { onOriginalsRead(compressed) }
        let curves = MixCurves(MixCurves.of(project))
        let mastered = try await LoudnessMastering.master(
            composed, curves: curves, to: loudness, in: FileManager.default.temporaryDirectory,
            progress: { progress($0 / 10) }
        )
        defer { mastered.map { try? FileManager.default.removeItem(at: $0.file) } }
        if let mastered { onMastered(mastered.report) }
        // Stems go on tracks of their own after the mix, which then has to
        // be a track of its own too, rendered unless it was mastered.
        let scratch = FileManager.default.temporaryDirectory.appending(path: "export-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let rendered = audioTracks == .mixAndStems
            ? try await addStems(to: composed, project: project, timelineID: timelineID, curves: curves, mixed: mastered != nil, in: scratch) {
                progress(0.1 + 0.1 * $0)
            }
            : []
        // The sound is always mixed before the movie is written, never by
        // the export session through the audio taps: AudioToolbox crashes
        // when an offline tap runs late with two or more of them, and with
        // one leaves the rest silent (F131, code-review-notes.md).
        // Mastered or with stems, it already is.
        if mastered == nil, rendered.isEmpty, !composed.audioTracks.isEmpty {
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            let mix = scratch.appending(path: "mix.caf")
            try await LoudnessMastering.render(composed, curves: curves, limiting: false, to: mix) { progress(0.1 * $0) }
            try await LoudnessMastering.replaceAudio(of: composed.composition, with: mix)
        }
        let exportShare = rendered.isEmpty ? 0.9 : 0.8

        let isCompatible = await AVAssetExportSession.compatibility(
            ofExportPreset: preset.avPresetName,
            with: composed.composition,
            outputFileType: .mov
        )
        guard isCompatible else {
            throw CompositionError.incompatiblePreset
        }

        guard let exportSession = AVAssetExportSession(asset: composed.composition, presetName: preset.avPresetName) else {
            throw CompositionError.noExportSession
        }
        exportSession.videoComposition = composed.videoComposition
        if let frame = composed.videoComposition?.frameDuration, let range = wholeFrameRange(of: composed.composition, frame: frame) {
            exportSession.timeRange = range
        }

        // The save panel confirmed replacing a file already there, and the
        // Export window refuses a place another export under way or queued
        // saves to (`ExportDestinations`). What is there stays until the
        // export has finished beside it (`ExportFile`).
        let partial = ExportFile.partial(for: url)

        let states = exportSession.states(updateInterval: 0.2)
        let progressTask = Task {
            for await state in states {
                if case .exporting(let exportProgress) = state {
                    progress(1 - exportShare + exportProgress.fractionCompleted * exportShare)
                }
            }
        }
        defer { progressTask.cancel() }

        do {
            try await exportSession.export(to: partial, as: .mov)
            try ExportFile.finish(partial, at: url)
        } catch {
            // Asked before the partial goes, which may be what filled the disk.
            let failure = ExportFile.failure(error, writingTo: url)
            try? FileManager.default.removeItem(at: partial)
            if error is CancellationError || Task.isCancelled {
                throw CancellationError()
            }
            throw failure ?? CompositionError.exportFailed(error.localizedDescription)
        }
        return composed.cachedKeys.count
    }

    /// The names of the clips of compressed footage (H.264, HEVC and all
    /// else a ProRes copy is made of) that `composed` reads some of from
    /// their own files, in the browser's order, each once.
    static func compressedFootage(readBy composed: ComposedTimeline, in project: EditingProject) -> [String] {
        guard !composed.originalsRead.isEmpty else { return [] }
        var names: [String] = []
        for clip in project.clips where clip.kind == .video && !clip.isAnimatedPicture {
            guard let url = clip.url, composed.originalsRead.contains(url), ViewerCopies.needsCopy(codec: clip.codecName),
                  !names.contains(clip.name)
            else { continue }
            names.append(clip.name)
        }
        return names
    }

    /// Whether an export keeps transparency: if and only if it is ProRes
    /// 4444 and keeping it was asked for. Otherwise, and in ProRes 422,
    /// which has no alpha, what nothing covers is black and transparency
    /// is blended onto it, as the viewer shows it.
    static func keepsTransparency(preset: ProResPreset, asked: Bool) -> Bool {
        asked && preset == .proRes4444
    }

    /// The range an export writes when `composition` doesn't end on a
    /// frame: up to its last whole frame. Whatever is past it the export
    /// would write as a whole frame more than the timeline holds
    /// (code-review-notes.md, F140). Clips are placed on whole frames and
    /// the composition is padded to the next frame, so this is never needed;
    /// it is logged, at any size, as the sign of a regression in whatever
    /// placed a clip. Nil for a composition ending on a frame.
    static func wholeFrameRange(of composition: AVComposition, frame: CMTime) -> CMTimeRange? {
        let duration = composition.duration
        let end = Timeline.frameAligned(duration, toFramesOf: frame, .down)
        guard end > .zero, CMTimeCompare(end, duration) < 0 else { return nil }
        exportLog.error("""
            A composition ended \((duration.seconds - end.seconds) * 1e9, format: .fixed(precision: 2)) ns past its last frame \
            (\(duration.value)/\(duration.timescale) s); exporting up to the frame
            """)
        return CMTimeRange(start: .zero, end: end)
    }
}

/// Exporting's log: what a check caught that should never happen.
let exportLog = Logger(subsystem: "com.jhgfd.animationmeetsvideo", category: "Export")
