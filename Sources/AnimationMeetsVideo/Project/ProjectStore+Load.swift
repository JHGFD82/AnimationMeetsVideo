import CoreMedia
import Foundation
import os

/// Opening and saving projects' log: what a file needed changed to open.
let projectLog = Logger(subsystem: "com.jhgfd.animationmeetsvideo", category: "Project")

extension ProjectStore {
    /// Loads a package. `importMedia` reads a media file's metadata, by
    /// default with `MediaImporter` into this package; it is a parameter so
    /// tests can run without real footage. `projectFile` reads
    /// the edit from another file, such as a backup, instead of
    /// `project.json`; paths in it are still relative to the package.
    /// `onFileRead` hears how many of the project's media files have been
    /// read, and of how many, from 0.
    static func load(
        from packageURL: URL,
        projectFile: URL? = nil,
        importMedia: (@Sendable (URL) async throws -> MediaClip)? = nil,
        onFileRead: (@Sendable (_ count: Int, _ total: Int) -> Void)? = nil
    ) async throws -> ProjectLoadResult {
        try validatePackage(at: packageURL)
        let fileURL = projectFile ?? packageURL.appending(path: projectFileName)
        let data = try Data(contentsOf: fileURL)

        guard let version = JSONFile.formatVersion(of: data), version >= 1 else {
            throw ProjectStoreError.unsupportedVersion(nil)
        }
        // Older files aren't migrated, and newer ones can't be read.
        guard version == ProjectFile.currentVersion else {
            throw ProjectStoreError.unsupportedVersion(version)
        }
        let file = try JSONFile.decode(ProjectFile.self, from: data, shape: ProjectFile.shape, failure: ProjectStoreError.invalidFile)
        try refuseRepeatedIDs(in: file)
        try refuseOutOfRange(in: file)

        var importedClips: [UUID: MediaClip] = [:]
        var orderedIDs: [UUID] = []
        var missingMedia: [URL] = []
        var offlineMedia: [UUID] = []
        var changedMedia: [UUID] = []
        let urls = file.assets.map { asset in
            asset.path.hasPrefix("/") ? URL(fileURLWithPath: asset.path) : packageURL.appending(path: asset.path)
        }
        // An animated picture brought in before they played stays a still
        // until it is reimported as a video.
        let toRead = zip(file.assets, urls).map { (url: $1, asStill: $0.kind == MediaKind.image.rawValue) }
        onFileRead?(0, toRead.count)
        let read = await severalAtOnce(toRead, onDone: { onFileRead?($0, toRead.count) }) { url, asStill in
            do {
                let clip = if let importMedia { try await importMedia(url) } else {
                    try await MediaImporter.importClip(at: url, packageURL: packageURL, asStill: asStill)
                }
                return Result<MediaClip, any Error>.success(clip)
            } catch { return .failure(error) }
        }
        // Cancelled, as when its window closes, the files not yet read fail
        // and would be taken for missing ones (F217).
        try Task.checkCancellation()
        // Looked through once, not once for every missing file.
        lazy var uses = AssetUse.all(in: file.timelines)
        for ((asset, url), result) in zip(zip(file.assets, urls), read) {
            var clip: MediaClip
            do {
                clip = try result.get()
                if let saved = asset.fileStamp, saved != FileStamp(url: url) { changedMedia.append(asset.id) }
            } catch {
                // Kept, offline: dropping it would lose its clips for good at
                // the next save, as when a drive simply isn't plugged in.
                missingMedia.append(url)
                offlineMedia.append(asset.id)
                clip = offlineClip(for: asset, at: url, in: packageURL, use: uses[asset.id] ?? AssetUse())
            }
            clip.id = asset.id
            clip.name = asset.name
            clip.sceneEdits = asset.sceneEdits?.edits ?? SceneEdits()
            clip.beatMap = asset.beatMap?.map ?? BeatMap()
            // A span that isn't one, which only a hand edit leaves, is left out.
            clip.sungEdits = asset.sung.map { spans in
                TimeRanges.union(spans.filter { $0.start.time >= .zero && $0.end.time > $0.start.time }.map { CMTimeRange(start: $0.start.time, end: $0.end.time) })
            }
            clip.alignmentOffset = asset.alignmentOffset?.time ?? .zero
            clip.originalDuration = asset.originalDuration?.time
            clip.previousPaths = asset.previousPaths ?? []
            clip.referenceForgotten = asset.referenceForgotten ?? false
            clip.skipsSceneDetection = asset.skipsSceneDetection ?? false
            clip.keywords = []
            for keyword in asset.keywords ?? [] { keyword.apply(to: &clip) }
            clip.credits = (asset.credits ?? []).compactMap(\.mark)
            clip.info = asset.info?.info ?? MediaInfo()
            clip.frozenFrom = asset.frozenFrom?.frozen
            clip.isFreezeFrame = asset.freezeFrame == true || clip.frozenFrom != nil
            clip.acceptedStamp = asset.fileStamp ?? FileStamp(url: url)
            importedClips[asset.id] = clip
            orderedIDs.append(asset.id)
        }

        let timelineIDs = Set(file.timelines.map(\.id))

        func resolveSource(_ entry: ProjectFile.SourceEntry) -> ClipSource? {
            switch entry.kind {
            case .media: entry.id.flatMap { importedClips[$0] != nil ? ClipSource.media($0) : nil }
            case .timeline: entry.id.flatMap { timelineIDs.contains($0) ? ClipSource.timeline($0) : nil }
            case .adjustment: .adjustment
            case .graphic: .graphic
            }
        }

        // A clip whose media file or nested timeline the file doesn't have,
        // as only a hand edit leaves, refuses the file: it was dropped, and
        // the next save lost it for good. (A file that is merely missing
        // loads offline, above.)
        for timeline in file.timelines {
            for layer in timeline.layers {
                for clip in layer.clips where resolveSource(clip.source) == nil {
                    throw ProjectStoreError.invalidFile(
                        "A clip of the timeline \u{201C}\(timeline.name)\u{201D} (\(clip.id.uuidString.lowercased())) uses a \(clip.source.kind == .timeline ? "timeline" : "media file") the project doesn\u{2019}t have."
                    )
                }
            }
        }

        let timelines: [Timeline] = file.timelines.map { entry in
            let layerIDs = Set(entry.layers.map(\.id))
            return Timeline(
                id: entry.id,
                name: entry.name,
                layers: entry.layers.map { layerEntry in
                    TimelineLayer(
                        id: layerEntry.id,
                        customName: layerEntry.customName,
                        kind: LayerKind(rawValue: layerEntry.kind) ?? .video,
                        clips: linkingPieces(layerEntry.clips.compactMap { clipEntry in
                            guard let source = resolveSource(clipEntry.source) else { return nil }
                            return TimelineClip(
                                id: clipEntry.id,
                                source: source,
                                startOffset: clipEntry.startOffset.time,
                                trimStart: clipEntry.trimStart.time,
                                trimEnd: clipEntry.trimEnd.time,
                                autoMatteEnabled: clipEntry.autoMatteEnabled,
                                streams: clipEntry.streams.flatMap(ClipStreams.init(rawValue:)) ?? .videoAndAudio,
                                transitionIn: clipEntry.transitionIn?.transition,
                                transitionOut: clipEntry.transitionOut?.transition,
                                anchorPoint: clipEntry.anchorPoint?.property(default: .zero) {
                                    $0.count == 2 ? Vector2(x: $0[0], y: $0[1]) : nil
                                } ?? AnimatedValue(Vector2.zero),
                                effects: (clipEntry.effects ?? []).compactMap(\.effect).filter { !$0.kind.isAudio },
                                audioEffects: (clipEntry.audioEffects ?? []).compactMap(\.effect).filter(\.kind.isAudio),
                                volume: clipEntry.volume?.property(default: 0.0) { AudioLevel.clamped($0) } ?? AnimatedValue(0.0),
                                pan: clipEntry.pan?.property(default: 0.0) { AudioPan.clamped($0) } ?? AnimatedValue(0.0),
                                passThrough: clipEntry.passThrough ?? false,
                                page: max(1, clipEntry.page ?? 1),
                                afterItsEnd: clipEntry.afterItsEnd.flatMap(AfterItsEnd.init).flatMap { $0 == .loop ? nil : $0 },
                                loop: clipEntry.loop?.loop,
                                time: clipEntry.time?.time ?? ClipTime(),
                                shutter: clipEntry.shutter?.shutter ?? ClipShutter(),
                                // A reach that names no layer of this timeline
                                // reaches every layer below. Older projects
                                // kept one reach for the whole layer.
                                reach: source == .adjustment
                                    ? (clipEntry.reach ?? layerEntry.reach).flatMap { layerIDs.contains($0) ? $0 : nil } : nil,
                                enabled: clipEntry.enabled ?? true,
                                soundMuted: clipEntry.soundMuted ?? false,
                                music: clipEntry.followsMusic == false ? nil : clipEntry.music?.attachment,
                                followsMusic: clipEntry.followsMusic ?? true,
                                color: clipEntry.color.flatMap(BarColor.init(hex:)),
                                markers: ProjectFile.MarkerEntry.markers(clipEntry.markers),
                                splitFrom: clipEntry.splitFrom
                            )
                        }, of: layerEntry.clips),
                        volume: layerEntry.volume?.property(default: 0.0) { AudioLevel.clamped($0) } ?? AnimatedValue(0.0),
                        pan: layerEntry.pan?.property(default: 0.0) { AudioPan.clamped($0) } ?? AnimatedValue(0.0),
                        audioEffects: (layerEntry.audioEffects ?? []).compactMap(\.effect).filter(\.kind.isAudio),
                        isAdjustment: layerEntry.adjustment ?? false,
                        isHidden: (layerEntry.hidden ?? false) && (LayerKind(rawValue: layerEntry.kind) ?? .video) == .video,
                        // A mask that names no layer of this timeline cuts
                        // nothing.
                        mask: (LayerKind(rawValue: layerEntry.kind) ?? .video) == .video
                            ? layerEntry.mask.flatMap { $0.layer.map(layerIDs.contains) == false ? nil : $0.mask } : nil,
                        showsAsMask: layerEntry.showsAsMask ?? false,
                        cellReach: layerEntry.cellReach.flatMap(CellReach.init) ?? .overhangs,
                        keepsColors: layerEntry.keepsColors ?? false,
                        holdsStill: layerEntry.holdsStill ?? false
                    )
                },
                frameSize: CGSize(width: entry.width, height: entry.height),
                frameRate: entry.frameRate,
                colorSpace: ProjectColorSpace(rawValue: entry.colorSpace) ?? .rec709,
                sections: (entry.sections ?? [])
                    .map {
                        TimelineSection(
                            id: $0.id, name: $0.name, start: $0.start.time, end: $0.end.time,
                            color: $0.color.flatMap(BarColor.init(hex:)), markers: ProjectFile.MarkerEntry.markers($0.markers),
                            followsMusic: $0.followsMusic ?? false, music: $0.followsMusic == true ? $0.music?.attachment : nil
                        )
                    }
                    .filter { $0.end > $0.start }
                    .sorted { $0.start < $1.start },
                previewBackground: entry.previewBackground.map { $0.map { $0.clamped(between: 0, and: 1) } },
                dithers: entry.dithers ?? false,
                guides: (entry.guides ?? []).compactMap { guide in
                    TimelineGuide.Axis(rawValue: guide.axis).map { TimelineGuide(id: guide.id, axis: $0, position: guide.position) }
                },
                markers: ProjectFile.MarkerEntry.markers(entry.markers),
                pattern: entry.pattern?.pattern
            )
        }

        guard let first = timelines.first else {
            throw ProjectStoreError.noTimelines
        }
        // A layer that masks itself, as only a hand edit makes, can't be
        // drawn.
        for timeline in timelines {
            guard let layer = timeline.layerMaskingItself else { continue }
            let name = EditingProject.empty.displayName(of: layer, in: timeline)
            throw ProjectStoreError.invalidFile(
                "The layer \u{201C}\(name)\u{201D} of the timeline \u{201C}\(timeline.name)\u{201D} (\(layer.id.uuidString.lowercased())) masks itself, directly or through other masks."
            )
        }
        let rootID = timelineIDs.contains(file.rootTimelineID) ? file.rootTimelineID : first.id

        var project = EditingProject(
            id: file.id,
            name: file.name,
            clips: orderedIDs.compactMap { importedClips[$0] },
            timelines: timelines,
            rootTimelineID: rootID,
            defaultSensitivity: file.defaultSensitivity ?? EditingProject.balancedSensitivity,
            copiesMediaOnImport: file.copiesMediaOnImport ?? true,
            canvasMargin: file.canvasMargin ?? EditingProject.defaultCanvasMargin,
            jointAudioCrossfade: file.jointAudioCrossfade.flatMap(AudioCrossfade.init(rawValue:)) ?? .sCurve,
            beatFraming: file.beatFrameThreshold.map { BeatFraming(threshold: $0) } ?? BeatFraming()
        )
        // The list as saved, tidied as if typed, and whatever the clips
        // have that it doesn't (a project saved before it was kept).
        for name in (file.keywords ?? []) + project.keywordNames { project.createKeyword(name) }
        try restoreClipBin(file.clipBin ?? [], to: &project)
        // A timeline holding itself is refused here rather than only when
        // drawn (code-review-notes.md, F50).
        let nesting = project.deepestNesting()
        if nesting == nil, let looped = project.timelineContainingItself() {
            throw ProjectStoreError.invalidFile(
                "The timeline \u{201C}\(looped.name)\u{201D} contains itself, through a nested timeline or an effect\u{2019}s input."
            )
        }
        // One past `NestingLimit.deepest` opens, to be taken apart; this far
        // past it, as only a hand edit goes, looking through it at all could
        // run out of stack (F125).
        if let nesting, nesting > Self.deepestNesting {
            throw ProjectStoreError.invalidFile("Its timelines are nested \(nesting) deep; no project has more than \(Self.deepestNesting).")
        }
        project.settlePatternClips()
        // Clips saved off their timeline's frames go onto them: starts a
        // ripple left between frames (F163) first, then lengths, as retimed
        // ones were before they were exact (F140). Each change is logged
        // with how far it moved the clip.
        for aligned in project.alignClipStartsToFrames() {
            let delta = CMTimeSubtract(aligned.after, aligned.before).seconds
            projectLog.notice("""
                Opening moved clip \(aligned.clipID.uuidString, privacy: .public)'s start onto a frame: \
                \(aligned.before.seconds, format: .fixed(precision: 9)) s to \(aligned.after.seconds, format: .fixed(precision: 9)) s \
                (\(delta * 1e3, format: .fixed(precision: 6)) ms)
                """)
        }
        for aligned in project.alignClipLengthsToFrames() {
            let delta = CMTimeSubtract(aligned.after, aligned.before).seconds
            projectLog.notice("""
                Opening moved clip \(aligned.clipID.uuidString, privacy: .public)'s end onto a frame: \
                \(aligned.before.seconds, format: .fixed(precision: 9)) s to \(aligned.after.seconds, format: .fixed(precision: 9)) s \
                (\(delta * 1e3, format: .fixed(precision: 6)) ms)
                """)
        }
        let musicConversion = project.convertMusicToProject()
        var scores: [UUID: ChangeScoreTrack] = [:]
        var references: [UUID: AssetReference] = [:]
        var beats: [UUID: BeatTrack] = [:]
        var sources = AnalysisSources()
        var original: [UUID: ChangeScoreTrack] = [:]
        var rejected: [UUID: [AnalysisKind: AnalysisRejection]] = [:]
        var thumbnailed: Set<UUID> = []
        for id in orderedIDs {
            // Results describe the file the asset has now, so they are used
            // only when their record matches the file the project accepted.
            let identity = importedClips[id]?.acceptedStamp
            switch readVerifiedBeats(for: id, in: packageURL, identity: identity) {
            case .valid(let track, let source): beats[id] = track; sources.beats[id] = source
            case .rejected(let reason): rejected[id, default: [:]][.beats] = reason
            case .absent: break
            }
            switch readVerifiedChangeScores(for: id, in: packageURL, identity: identity) {
            case .valid(let track, let source): scores[id] = track; sources.scores[id] = source
            case .rejected(let reason): rejected[id, default: [:]][.scores] = reason
            case .absent: break
            }
            // Left behind only if saving stopped partway; it is deleted at the next save.
            guard importedClips[id]?.referenceForgotten != true else { continue }
            if hasThumbnails(for: id, in: packageURL) { thumbnailed.insert(id) }
            references[id] = readReference(for: id, in: packageURL)
            switch readVerifiedOriginalScores(for: id, in: packageURL) {
            case .valid(let track, let source): original[id] = track; sources.originalScores[id] = source
            case .rejected(let reason): rejected[id, default: [:]][.originalScores] = reason
            case .absent: break
            }
        }
        // Reference movies of files since moved, changed or removed.
        MatroskaMedia.removeUnused(in: packageURL, keeping: Set(project.clips.compactMap { clip in
            clip.kind == .image ? nil : clip.url.flatMap { MatroskaMedia.needsMovie($0) ? MatroskaMedia.movieName(for: $0) : nil }
        }))
        return ProjectLoadResult(project: project, missingMedia: missingMedia, offlineMedia: offlineMedia, changedMedia: changedMedia, changeScores: scores, beats: beats, references: references, assetsWithThumbnails: thumbnailed, analysisSources: sources, originalScores: original, rejectedAnalysis: rejected, musicConversion: musicConversion)
    }

    /// What a project's clips say about a media file of it.
    fileprivate struct AssetUse {
        /// The furthest into the file any clip plays.
        var longest = CMTime.zero
        var isOnVideoLayer = false
        /// Whether a clip plays only its sound.
        var playsSoundAlone = false

        static func all(in timelines: [ProjectFile.TimelineEntry]) -> [UUID: AssetUse] {
            var uses: [UUID: AssetUse] = [:]
            for layer in timelines.lazy.flatMap(\.layers) {
                let isVideo = layer.kind != LayerKind.sound.rawValue && layer.kind != LayerKind.music.rawValue
                for clip in layer.clips {
                    guard clip.source.kind == .media, let id = clip.source.id else { continue }
                    var use = uses[id] ?? AssetUse()
                    // A looped clip's trims run on past what it plays.
                    use.longest = max(use.longest, clip.loop?.loop?.range.end ?? clip.trimEnd.time)
                    if isVideo { use.isOnVideoLayer = true }
                    if clip.streams == ClipStreams.audio.rawValue { use.playsSoundAlone = true }
                    uses[id] = use
                }
            }
            return uses
        }
    }

    /// An asset whose file couldn't be opened, described from what the
    /// project saved about it; for files saved before that, from the
    /// original's reference data (unless the asset has since been
    /// replaced), and failing that from how its clips use it. Its length
    /// always covers its clips, so their trims stay valid.
    fileprivate static func offlineClip(
        for asset: ProjectFile.AssetEntry,
        at url: URL,
        in packageURL: URL,
        use: AssetUse
    ) -> MediaClip {
        let replaced = !(asset.previousPaths ?? []).isEmpty || asset.alignmentOffset != nil
        let reference = asset.referenceForgotten == true || replaced
            ? nil : readReference(for: asset.id, in: packageURL)?.metadata
        let kind = asset.kind.flatMap(MediaKind.init(rawValue:))
            ?? reference.map { $0.isVideo ? MediaKind.video : .audio }
            ?? (use.isOnVideoLayer ? .video : .audio)
        let duration = asset.duration?.time ?? reference?.duration ?? use.longest
        return MediaClip(
            name: asset.name,
            kind: kind,
            url: url,
            duration: CMTimeMaximum(duration, use.longest),
            frameRate: asset.frameRate ?? reference?.frameRate ?? 0,
            colorSpace: asset.colorSpace.flatMap(ProjectColorSpace.init(rawValue:)) ?? .rec709,
            codecName: asset.codec ?? reference?.codecName ?? "Offline",
            hasAudio: asset.hasAudio ?? reference?.hasAudio ?? (kind == .audio || use.playsSoundAlone)
        )
    }

    /// Puts the saved clip bin back. A clip of a media file the project
    /// doesn't have refuses the file, as one on a timeline does; one that
    /// is no stretch at all, or there twice, is left out, since only a
    /// hand edit makes either and nothing could be shown for it.
    fileprivate static func restoreClipBin(_ entries: [ProjectFile.BinClipEntry], to project: inout EditingProject) throws {
        for clip in entries.map(\.clip) {
            guard project.mediaClip(id: clip.assetID) != nil else {
                throw ProjectStoreError.invalidFile(
                    "A clip of the clip bin (\(clip.id.uuidString.lowercased())) uses a media file the project doesn\u{2019}t have."
                )
            }
            guard project.canStow(clip.piece), project.binClip(matching: clip.piece) == nil else { continue }
            project.clipBin.append(clip)
        }
    }

    /// Refuses a file that gives two things one ID, as only a hand edit
    /// can (IDs are read without regard to case, too). The app takes an ID
    /// for one thing: two media files with one crashed the browser, two
    /// layers of a timeline the timeline, and two sections the first edit
    /// of one.
    static func refuseRepeatedIDs(in file: ProjectFile) throws {
        func once(_ ids: [UUID], _ what: String) throws {
            var seen = Set<UUID>()
            for id in ids where !seen.insert(id).inserted {
                throw ProjectStoreError.invalidFile("Two \(what) have the ID \(id.uuidString.lowercased()).")
            }
        }
        try once(file.assets.map(\.id), "media files")
        try once(file.timelines.map(\.id), "timelines")
        try once(file.clipBin?.map(\.id) ?? [], "clips of the clip bin")
        for timeline in file.timelines {
            try once(timeline.layers.map(\.id), "layers of the timeline \u{201C}\(timeline.name)\u{201D}")
            try once(timeline.sections?.map(\.id) ?? [], "sections of the timeline \u{201C}\(timeline.name)\u{201D}")
            // A marker's ID is its own only among those of what it is on.
            let marked = [timeline.markers] + (timeline.sections ?? []).map(\.markers) + timeline.layers.flatMap(\.clips).map(\.markers)
            for markers in marked {
                try once(markers?.map(\.id) ?? [], "markers of the timeline \u{201C}\(timeline.name)\u{201D}")
            }
        }
    }

    /// Refuses numbers that are valid JSON but that no project has, and
    /// that the app's arithmetic doesn't survive: a frame 10^19 pixels wide
    /// trapped turning into an Int, a frame rate of 10^19 trapped in
    /// timecode, and a beat at position Int64.min numbering its measure.
    /// (Times are bounded where they are read, `TimeEntry`.)
    static func refuseOutOfRange(in file: ProjectFile) throws {
        func refuse(_ what: String) throws { throw ProjectStoreError.invalidFile(what) }
        for timeline in file.timelines {
            let name = "\u{201C}\(timeline.name)\u{201D}"
            guard [timeline.width, timeline.height].allSatisfy({ $0.isFinite && $0 >= 1 && $0 <= Self.largestFrameSide }) else {
                return try refuse("The timeline \(name) has a frame size no timeline has (\(timeline.width) × \(timeline.height)).")
            }
            guard timeline.frameRate.isFinite, timeline.frameRate >= 0, timeline.frameRate <= Self.fastestFrameRate else {
                return try refuse("The timeline \(name) has a frame rate no timeline has (\(timeline.frameRate)).")
            }
        }
        for asset in file.assets {
            if let rate = asset.frameRate, !(rate.isFinite && rate >= 0 && rate <= Self.fastestFrameRate) {
                return try refuse("The media file \u{201C}\(asset.name)\u{201D} has a frame rate no file has (\(rate)).")
            }
            if asset.beatMap?.isInRange == false {
                return try refuse("The beats of \u{201C}\(asset.name)\u{201D} are numbered out of range.")
            }
        }
    }

    /// Nesting deeper than anyone makes, and shallow enough to look through.
    static let deepestNesting = 200
    /// Sides of a frame past any Metal texture.
    static let largestFrameSide = 16_384.0
    static let fastestFrameRate = 1_000.0
    static let farthestBeatPosition = 1 << 20

    /// Clips of a layer as older versions saved them, whose `copyOf` was the
    /// same for a copy as for a piece, with the pieces told apart: those that
    /// still meet where they were cut. The rest are shapes of their own.
    private static func linkingPieces(_ clips: [TimelineClip], of entries: [ProjectFile.ClipEntry]) -> [TimelineClip] {
        let origins = Dictionary(entries.compactMap { entry in entry.copyOf.map { (entry.id, $0) } }, uniquingKeysWith: { first, _ in first })
        guard !origins.isEmpty else { return clips }
        var clips = clips
        let order = clips.indices.sorted { clips[$0].startOffset < clips[$1].startOffset }
        for (first, second) in zip(order, order.dropFirst()) {
            let a = clips[first], b = clips[second]
            guard a.source == .graphic, b.source == .graphic, a.isReversed == b.isReversed, b.splitFrom == nil,
                  (origins[a.id] ?? a.id) == (origins[b.id] ?? b.id), a.endOffset == b.startOffset,
                  a.isReversed ? a.trimStart == b.trimEnd : a.trimEnd == b.trimStart
            else { continue }
            clips[second].splitFrom = a.splitFrom ?? a.id
        }
        return clips
    }
}
