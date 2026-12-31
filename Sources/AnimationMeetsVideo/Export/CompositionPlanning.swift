import AVFoundation
import CoreMedia
import CryptoKit
import Foundation

// Splitting a resolved timeline into stretches, keying them for the render
// cache, and building the video composition that draws them.
extension CompositionExporter {
    /// Splits the timeline where any picture starts or ends, and each
    /// stretch draws the clips whose pictures cover all of it (top first).
    /// Stretches that need rendering are cut into pieces of at most
    /// `RenderSegment.maxFrames` frames.
    static func planRanges(
        tree: [DrawClip],
        overallDuration: CMTime,
        allowsPassthrough: Bool,
        frameSize: CGSize,
        frameRate: Double,
        colorSpace: ProjectColorSpace,
        canvasMargin: Double,
        dithers: Bool = false,
        mattes: MatteMapSet = MatteMapSet()
    ) throws -> [PlannedRange] {
        var breakpoints: [CMTime] = [.zero]
        // Wherever a picture, a nested timeline or an adjustment starts or
        // ends, something about the drawing changes.
        func collect(_ clips: [DrawClip]) {
            for clip in clips {
                breakpoints.append(clip.range.start)
                breakpoints.append(clip.range.end)
                switch clip.content {
                case .group(let group):
                    collect(group.children)
                case .media(let media):
                    // Where its other tracks start and end, so each stretch
                    // has them throughout or not at all: a copy that started
                    // inside a stretch would be dropped from all of it
                    // (`MediaDraw.covering`).
                    for copy in [media.nextFrame, media.ahead].compactMap({ $0 }) + media.echoes + media.trails + media.moments {
                        breakpoints.append(copy.range.start)
                        breakpoints.append(copy.range.end)
                    }
                case .masked(let masked):
                    collect(masked.clips)
                    collect(masked.mask)
                case .adjustment, .graphic:
                    break
                }
                for input in clip.inputs.values {
                    switch input {
                    case .track(let copy, _):
                        breakpoints.append(copy.range.start)
                        breakpoints.append(copy.range.end)
                    case .group(let group):
                        collect(group.children)
                    }
                }
            }
        }
        collect(tree)
        breakpoints = breakpoints.filter { $0 > .zero && $0 < overallDuration }
        breakpoints.append(.zero)
        breakpoints.sort()
        breakpoints.append(overallDuration)

        let frame = frameDuration(for: frameRate)
        let piece = CMTimeMultiply(frame, multiplier: Int32(RenderSegment.maxFrames))
        let grid = instructionTimescale(for: frame)
        let last = breakpoints.count - 1
        var plan: [PlannedRange] = []
        /// The pieces to be rendered, by index in `plan`, still to be keyed.
        var unkeyed: [Int] = []
        var covering = CoveringRanges(tree.map(\.range))
        for index in 0..<last {
            let whole = CMTimeRange(start: breakpoints[index], end: breakpoints[index + 1])
            guard whole.duration > .zero else { continue }
            // What AVFoundation is given: the stretch on one grid, so it ends
            // exactly where the next begins (see `instructionTimescale`). The
            // last covers all of the composition. A stretch shorter than the
            // grid holds no frame and goes; the ones beside it still meet.
            let span = CMTimeRange(
                start: CMTimeConvertScale(whole.start, timescale: grid, method: .roundHalfAwayFromZero),
                end: CMTimeConvertScale(whole.end, timescale: grid, method: index + 1 == last ? .roundAwayFromZero : .roundHalfAwayFromZero)
            )
            guard span.duration > .zero else { continue }
            let assembled = try DrawClip.assembled(covering.places(over: whole).compactMap { try tree[$0].pruned(to: whole) })
            // Before anything else looks through them.
            guard !DrawClip.isDeep(assembled, past: NestingLimit.deepestDrawing) else { throw CompositionError.stackedTooDeep }
            var drawings = NestingLimit.mostDrawings
            DrawClip.countDrawn(assembled, overNothing: false, left: &drawings)
            guard drawings > 0 else { throw CompositionError.stackedTooDeep }
            let clips = assembled.withoutHidden(in: frameSize, over: whole, frame: frame)
            let leaves = clips.flatMap(\.leaves)
            let owners = clips.reduce(into: Set<UUID>()) { $0.formUnion($1.owners) }

            // One picture drawn the same way throughout plays from its file;
            // stacking it with others, or anything changing over time, is
            // rendered.
            let animated = clips.contains { clip in
                clip.animatedRanges.contains { range in
                    let overlap = range.intersection(whole)
                    return overlap.isValid && overlap.duration > .zero
                }
            }
            let changesPixels = clips.contains { clip in clip.everyClip.contains { $0.stack.resolve(atRoot: whole.start).changesPixels } }
            // Frames mixed from several, earlier copies, and motion blur
            // draw a clip more than once.
            let drawsTwice = clips.contains { clip in
                clip.everyClip.contains { clip in
                    if case .media(let media) = clip.content,
                       media.nextFrame != nil || !media.echoes.isEmpty || !media.trails.isEmpty || !media.moments.isEmpty || media.ahead != nil {
                        return true
                    }
                    return clip.stack.shutter.motionBlur != nil
                }
            }
            let needsRender = whole.duration >= frame && (leaves.count > 1 || animated || changesPixels || drawsTwice || clips.contains(where: \.hasLayerMask) || clips.contains(where: \.hasPattern))

            // A single picture with nothing done to it, no fitting, and
            // tagged as its timeline's colors is the stretch's frames as
            // they are. Any other is converted as it is drawn: passed
            // through, a clip in other colors kept them, and an untagged one
            // the colors the decoder takes it to be (F153, F157). Dithered,
            // it is drawn too.
            var straight: CMPersistentTrackID?
            if allowsPassthrough, !dithers, !needsRender, clips.count == 1, case .media(let media) = clips[0].content,
               media.still == nil, media.base == .identity, media.colors == SourceColors(clips[0].stack.colorSpace),
               clips[0].stack.isNoOp(over: whole, frame: frame) {
                straight = media.trackID
            }
            guard needsRender else {
                plan.append(PlannedRange(
                    range: span, clips: clips,
                    segment: RenderSegment(range: span, key: "", needsRender: false, clipIDs: owners),
                    passthrough: straight
                ))
                continue
            }
            var start = span.start
            while start < span.end {
                let range = CMTimeRange(start: start, end: CMTimeMinimum(CMTimeAdd(start, piece), span.end))
                unkeyed.append(plan.count)
                plan.append(PlannedRange(
                    range: range, clips: clips,
                    segment: RenderSegment(range: range, key: "", needsRender: true, clipIDs: owners),
                    passthrough: nil
                ))
                start = range.end
            }
        }
        // Each piece's key reads only its own clips, so they are worked out
        // side by side.
        let planned = plan
        // (Task locals don't reach the threads the keys are worked out on.)
        let skipsStillFrames = keysSkipStillFrames
        let pieces = unkeyed
        var keys = [String](repeating: "", count: pieces.count)
        keys.withUnsafeMutableBufferPointer { buffer in
            // Each iteration writes only its own slot, so sharing the
            // buffer across threads is safe.
            nonisolated(unsafe) let keys = buffer
            DispatchQueue.concurrentPerform(iterations: pieces.count) { index in
                let piece = planned[pieces[index]]
                keys[index] = renderKey(
                    for: piece.range, clips: piece.clips, frame: frame,
                    frameSize: frameSize, frameRate: frameRate, colorSpace: colorSpace, canvasMargin: canvasMargin, dithers: dithers,
                    reusingStillFrames: skipsStillFrames, mattes: mattes
                )
            }
        }
        for (index, key) in zip(unkeyed, keys) {
            plan[index].segment.key = key
        }
        return plan
    }

    /// A hash of everything that decides a stretch's frames: each picture's
    /// file, its version on disk and the file time it starts at, and what
    /// is done to it on every frame, in the structure the clips are nested
    /// in. Where the stretch sits in the timeline is left out, so moving it
    /// keeps its render.
    static func renderKey(
        for range: CMTimeRange,
        clips: [DrawClip],
        frame: CMTime,
        frameSize: CGSize,
        frameRate: Double,
        colorSpace: ProjectColorSpace,
        canvasMargin: Double,
        dithers: Bool = false,
        reusingStillFrames: Bool = true,
        mattes: MatteMapSet = MatteMapSet()
    ) -> String {
        func number(_ value: Double) -> String { String(format: "%.5f", value) }
        func matrix(_ t: CGAffineTransform) -> String { [t.a, t.b, t.c, t.d, t.tx, t.ty].map(number).joined(separator: " ") }
        let frames = Int((range.duration.seconds / frame.seconds).rounded(.up))
        var text = "v\(RenderSegment.formatVersion) \(number(frameSize.width))x\(number(frameSize.height)) \(number(frameRate)) \(colorSpace.rawValue) \(number(canvasMargin)) \(frames)\n"
        // Only where it does, so other timelines keep their renders.
        if dithers { text += "dithers\n" }

        func describe(_ clip: DrawClip) {
            if case .masked(let masked) = clip.content {
                // Its clips, then what cuts them; what its adjustments
                // reach is in theirs.
                text += "M \(masked.mode.rawValue)\n(\n"
                masked.clips.forEach(describe)
                text += ")\n(\n"
                masked.mask.forEach(describe)
                text += ")\n"
                return
            }
            switch clip.content {
            case .media(let media) where media.still != nil:
                // The same picture throughout, so no file time: moving it
                // keeps its render.
                let stamp = FileStamp(url: media.url)
                let page = media.still.map { $0.page == 1 ? "" : " page:\($0.page)" } ?? ""
                text += "I \(media.url.path)\(page) \(stamp?.byteCount ?? -1) \(number(stamp?.modified ?? 0)) \(matrix(media.base))"
                text += " trails:" + media.trails.map { "\(number($0.strength))@\(number($0.delay.seconds))" }.joined(separator: ",") + "\n"
            case .media(let media):
                let stamp = FileStamp(url: media.url)
                let fileStart = CMTimeAdd(media.sourceStart, CMTimeSubtract(range.start, media.segmentStart))
                text += "L \(media.url.path) \(stamp?.byteCount ?? -1) \(number(stamp?.modified ?? 0)) \(number(fileStart.seconds)) \(matrix(media.base))"
                // Drawn from ProRes copies, the frames differ from the
                // original's by the codec's loss, so the copies read count.
                text += media.copiesRead.isEmpty ? "\n" : " copies:" + media.copiesRead.joined(separator: ",") + "\n"
                if let fold = media.fold {
                    // Where its restarts fall, which the file time it
                    // starts at doesn't say.
                    let source = clip.stack.sourceTime(atLocal: clip.stack.localTime(atRoot: range.start))
                    let from = fold.mode == .loop ? fold.withinRound(source) ?? source : source
                    text += "E \(fold.mode.rawValue) \(number(from.seconds)) \(number(fold.length.seconds))"
                    if let start = fold.loopStart { text += " loop:\(number(start.seconds))" }
                    if let own = fold.ownEnd { text += " own:\(own.mode.rawValue),\(number(own.length.seconds))" }
                    text += "\n"
                }
                // What is done to the footage's time, which the picture
                // depends on beyond the file time it starts at.
                text += "T \(number(media.frameDuration.seconds)) \(number(media.alignmentOffset.seconds)) next:\(media.nextFrame != nil) flow:\(media.opticalFlow)"
                text += " echo:" + media.echoes.map { "\(number($0.strength))@\(number($0.delay.seconds))" }.joined(separator: ",")
                text += " trails:" + media.trails.map { "\(number($0.strength))@\(number($0.delay.seconds))" }.joined(separator: ",") + "\n"
            case .group(let group):
                text += "G \(number(group.frameSize.width))x\(number(group.frameSize.height)) \(matrix(group.toOuter)) \(group.passThrough ? "pass" : "closed")\n"
                text += cutText(of: group)
            case .adjustment(let adjustment):
                text += "A \(adjustment.reachesAll ? "all" : "some")\n"
            case .graphic:
                text += "S\n"
            case .masked:
                break
            }
            if let blur = clip.stack.shutter.motionBlur {
                text += "B \(number(blur.angle)) \(blur.samples) \(number(clip.stack.frameDuration.seconds))\n"
            }
            text += framesText(of: clip)
            switch clip.content {
            case .group(let group):
                text += "(\n"
                group.children.forEach(describe)
                text += ")\n"
            case .adjustment(let adjustment):
                text += "(\n"
                adjustment.reached.forEach(describe)
                text += ")\n"
            case .media, .graphic, .masked:
                break
            }
            // The pictures its effects take, which the steps above name
            // only by effect: the footage of a file and the times of it
            // this stretch plays, or a nested timeline described as any
            // is. Without them a changed input reused the old render.
            for (effectID, input) in clip.inputs.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
                switch input {
                case .track(let track, let base):
                    text += "i \(effectID.uuidString) \(matrix(base))"
                    if let source = track.source {
                        let stamp = FileStamp(url: source.url)
                        text += " \(source.url.path) \(stamp?.byteCount ?? -1) \(number(stamp?.modified ?? 0))"
                        for piece in source.pieces {
                            let played = CMTimeRange(start: piece.at, duration: piece.duration)
                            guard played.intersection(range).duration > .zero else { continue }
                            text += " \(number(piece.file.start.seconds))@\(number(piece.at.seconds))+\(number(piece.file.duration.seconds))"
                            if piece.duration != piece.file.duration { text += "/\(number(piece.duration.seconds))" }
                        }
                    }
                    text += "\n"
                case .group(let group):
                    text += "i \(effectID.uuidString) G \(number(group.frameSize.width))x\(number(group.frameSize.height)) \(matrix(group.toOuter))\n(\n"
                    group.children.forEach(describe)
                    text += ")\n"
                }
            }
        }
        /// Each of the clip's frames as drawn. Kept out of `describe`,
        /// which calls itself at every level of nesting: what this holds
        /// would take room on the stack for each.
        func framesText(of clip: DrawClip) -> String {
            var text = ""
            // Between the ranges where its values change a clip is drawn
            // the same way at every moment, so a frame with none of them
            // since the last one resolved reads the same: its text is
            // repeated rather than resolved again. Resolving every frame of
            // titles that hold still between a fade in and out was nearly
            // all of the time building a timeline nesting many took. The
            // key comes out the same either way.
            let changing = reusingStillFrames ? clip.stack.changingRanges : []
            let pattern: PatternPlan? = if case .group(let group) = clip.content { group.pattern } else { nil }
            var lastResolved: (time: CMTime, text: String)?
            for index in 0..<frames {
                let time = CMTimeAdd(range.start, CMTimeMultiply(frame, multiplier: Int32(index)))
                // Retimed, the file time each frame comes from isn't a
                // straight line from where the stretch starts.
                if clip.stack.retimed != nil || !clip.stack.nesting.isEmpty {
                    text += "s \(number(clip.stack.sourceTime(atLocal: clip.stack.localTime(atRoot: time)).seconds)) "
                }
                if reusingStillFrames, let last = lastResolved,
                   !changing.contains(where: { $0.start <= time && $0.end >= last.time }) {
                    text += last.text
                } else {
                    let resolvedText = frameText(clip.stack.resolve(atRoot: time), of: clip)
                    text += resolvedText
                    if reusingStillFrames { lastResolved = (time, resolvedText) }
                }
                // Where its instances are, and what is round them.
                if let pattern { text += pattern.drawn(atRoot: time, in: clip.stack).keyText }
                // Which matte it cuts with, and whether it is made yet: a
                // render drawn before it was is drawn again once it is.
                text += SubjectMaskFollowing.keyText(of: clip, at: time)
                if let drawn = clip.stack.transitionFrame(atRoot: time) {
                    text += " x \(drawn.key)"
                    // " even": noise and ripples were drawn otherwise once
                    // (F256).
                    switch (drawn.kind, drawn.options.matte) {
                    case (.matteWipe, .clip(let id)): text += " \(mattes.stamps[id] ?? "noise even")"
                    case (.matteWipe, .noise), (.ripple, _): text += " even"
                    default:
                        if let source = drawn.options.fillFootage(on: drawn.kind) { text += " \(mattes.stamps[source.asset] ?? "no footage")" }
                    }
                }
                text += "\n"
            }
            return text
        }
        /// Which of a pattern's clips end at the cell, and which keep their
        /// colors or hold still, in the order they are described in; empty for any other group.
        func cutText(of group: GroupDraw) -> String {
            guard let pattern = group.pattern else { return "" }
            return "cut " + group.children.map { pattern.still.cutLayers.contains($0.layerID) ? "1" : "0" }.joined() + "\n"
                + (pattern.still.plainLayers.isEmpty ? "" : "plain " + group.children.map { pattern.still.plainLayers.contains($0.layerID) ? "1" : "0" }.joined() + "\n")
                + (pattern.still.stillLayers.isEmpty ? "" : "still " + group.children.map { pattern.still.stillLayers.contains($0.layerID) ? "1" : "0" }.joined() + "\n")
        }
        /// One frame's resolved stack and transition, as the key reads them.
        func frameText(_ resolved: ResolvedClip, of clip: DrawClip) -> String {
            var text = ""
            func stepText(_ step: ResolvedStep) -> String {
                switch step {
                case .place(let m, let opacity): return "p \(matrix(m)) \(number(opacity))"
                case .mark(let id): return "m \(id.uuidString)"
                case .matte(let effect, let mode, let amount): return "k \(effect.uuidString) \(mode.rawValue) \(number(amount))"
                case .blend(let mode, let amount, let against): return "b \(mode.rawValue) \(number(amount)) \(against?.uuidString ?? "-")"
                case .color(let ops):
                    return "g \(clip.stack.colorSpace.rawValue) " + ops.map { op in
                        "\(op.kind.rawValue):" + (0..<4).map { number(Double(op.value[$0])) }.joined(separator: ",")
                    }.joined(separator: " ")
                case .shape(let shape):
                    return shape.keyText
                case .outlineStroke(let style):
                    return "o " + style.keyText
                case .pathMask(let mask):
                    return mask.keyText
                case .subjectMask(let mask):
                    return mask.keyText
                case .combinedMask(let mask):
                    return mask.keyText(stepText)
                case .look(let look):
                    return "l \(clip.stack.colorSpace.rawValue) " + look.keyText
                case .waveform(let wave):
                    // What it hears is part of what it draws.
                    return wave.keyText + " " + String(clip.stack.sounds[wave.effectID]?.fingerprint ?? 0, radix: 16)
                }
            }
            for step in resolved.steps { text += stepText(step) + " " }
            if let transition = resolved.transition {
                text += "t \(number(transition.opacity)) \(matrix(transition.transform))"
                if let visible = transition.visibleRect {
                    text += " c" + [visible.minX, visible.minY, visible.width, visible.height].map(number).joined(separator: " ")
                }
                if let reveal = transition.lumaReveal {
                    text += " r\(number(reveal.progress)) \(reveal.keysIncoming)"
                    if reveal.softness != LumaReveal.plain || reveal.darkestFirst { text += " \(number(reveal.softness)) \(reveal.darkestFirst)" }
                }
            }
            return text
        }
        clips.forEach(describe)
        // Once drawn with the clip going showing through the one coming.
        // Only where there are two, so other stretches keep their renders.
        if DrawClip.joinsPictures(clips, where: \.drawsTwoPictures) { text += "joint\n" }
        if DrawClip.joinsPictures(clips, where: \.changesPicture) { text += "mixed joint\n" }
        return SHA256.hash(data: Data(text.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// Puts the cached render of each stretch that has one on a track of
    /// its own, and has the stretch show only that. Returns the keys used.
    ///
    /// A render can come out a little shorter than its stretch: the
    /// stretch's ends are clip edges, which at rates such as 29.97 fall
    /// between the exact frame times, and the render holds whole frames.
    /// One short by less than a frame is stretched to fit, rather than let
    /// go, which left the stretch compositing live although the timeline
    /// showed it rendered.
    ///
    /// With `keepsFootageDecoding` (the viewer), a stretch played from its
    /// render still asks for the footage that the first stretch drawn live
    /// after it draws, where it is under the render too, so the player
    /// keeps decoding it and the live stretch starts without waiting
    /// (`LayeredInstruction.decodedOnly`).
    static func substituteCachedRanges(
        _ plan: inout [PlannedRange],
        from cache: RenderCache,
        into composition: AVMutableComposition,
        frame: CMTime,
        keepsFootageDecoding: Bool = false
    ) async throws -> Set<String> {
        var used: Set<String> = []
        /// The tracks each stretch played from its render drew before.
        var replaced: [Int: Set<CMPersistentTrackID>] = [:]
        var track: AVMutableCompositionTrack?
        for index in plan.indices where plan[index].segment.needsRender {
            let segment = plan[index].segment
            guard let file = cache.file(for: segment.key),
                  let info = try? await MediaTrackCache.shared.info(for: file),
                  let video = info.video,
                  info.videoRange.duration > .zero,
                  CMTimeAdd(info.videoRange.duration, frame) > segment.range.duration
            else {
                continue
            }
            if track == nil {
                track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
            }
            guard let track else { break }
            let source = CMTimeRange(start: info.videoRange.start, duration: CMTimeMinimum(info.videoRange.duration, segment.range.duration))
            try track.insertTimeRange(source, of: video, at: segment.range.start)
            if source.duration < segment.range.duration {
                track.scaleTimeRange(CMTimeRange(start: segment.range.start, duration: source.duration), toDuration: segment.range.duration)
            }
            replaced[index] = Set(plan[index].clips.flatMap(\.allTrackIDs))
            plan[index].clips = [DrawClip(
                content: .media(MediaDraw(
                    trackID: track.trackID, base: .identity, url: file,
                    sourceStart: source.start, segmentStart: segment.range.start
                )),
                stack: .none, range: segment.range, owner: UUID()
            )]
            cache.markUsed(segment.key)
            used.insert(segment.key)
        }
        if keepsFootageDecoding {
            // Back to front, so each knows what the next live stretch draws.
            var next: Set<CMPersistentTrackID> = []
            for index in plan.indices.reversed() {
                if let tracks = replaced[index] {
                    plan[index].decodedOnly = tracks.intersection(next).sorted()
                } else {
                    next = Set(plan[index].clips.flatMap(\.allTrackIDs))
                }
            }
        }
        return used
    }

    /// The per-stretch drawing instructions. Gaps are stretches with
    /// nothing to draw, which render black, or `background` in the viewer,
    /// or transparent with `keepsTransparency`.
    static func buildVideoComposition(
        plan: [PlannedRange],
        hasPictures: Bool,
        renderSize: CGSize,
        frameRate: Double,
        colorSpace: ProjectColorSpace,
        forPreview: Bool,
        canvasMargin: Double,
        meter: RenderMeter?,
        options: DrawingOptions?,
        background: [Double]? = nil,
        keepsTransparency: Bool = false,
        dithers: Bool = false,
        mattes: MatteMapSet = MatteMapSet()
    ) -> AVVideoComposition? {
        guard hasPictures else { return nil }

        // Every frame is in the timeline's colors, so the export is tagged
        // as them, not as its first source (F153).
        let tags = colorSpace.tags
        let configuration = AVVideoComposition.Configuration(
            colorPrimaries: tags.primaries as String,
            colorTransferFunction: tags.transfer as String,
            colorYCbCrMatrix: tags.matrix as String,
            // The viewer draws SDR timelines in 8 bits, which decodes cheaper,
            // but leaves nothing between two levels to dither.
            customVideoCompositorClass: forPreview && colorSpace == .rec709 && !dithers ? SDRLayeredCompositor.self : LayeredCompositor.self,
            frameDuration: frameDuration(for: frameRate),
            instructions: plan.map { planned in
                LayeredInstruction(
                    timeRange: planned.range, clips: planned.clips, passthrough: planned.passthrough ?? kCMPersistentTrackID_Invalid,
                    renderSize: renderSize, colorSpace: colorSpace, canvasMargin: canvasMargin, meter: meter, options: options,
                    background: forPreview ? background : nil, keepsTransparency: keepsTransparency && !forPreview,
                    decodedOnly: planned.decodedOnly, mattes: mattes, dithers: dithers
                )
            },
            renderSize: renderSize
        )
        return AVVideoComposition(configuration: configuration)
    }

    static func frameDuration(for frameRate: Double) -> CMTime {
        Timeline.frameDuration(for: frameRate)
    }

    /// The timescale every stretch's range is put on: a multiple of the
    /// frame's, so frame times stay exact, of about a microsecond.
    ///
    /// The times where pictures start and end come in any timescale (24,
    /// 240 000, 24 000 000, nanoseconds from a retimed clip), and a range
    /// keeps a duration, `end - start`, which CoreMedia rounds when the two
    /// timescales' common multiple overflows its 32 bits. A stretch from
    /// 25145288549/1e9 to 826/24 then ended 0.3 ns into the next one, and
    /// AVFoundation turns down a video composition whose instructions
    /// overlap: renders failed at once (-11800, under it -12120) and the
    /// player never drew the item.
    static func instructionTimescale(for frame: CMTime) -> CMTimeScale {
        let scale = max(frame.timescale, 1)
        return scale * max(1, 1_000_000 / scale)
    }
}

/// Which of a timeline's clips cover each of its stretches, asked for in
/// order: looking at every clip for every stretch took 16,000 clips 18 s
/// (code-review-notes.md, F125).
struct CoveringRanges {
    private let ranges: [CMTimeRange]
    /// Places in `ranges`, by when the range there starts.
    private let byStart: [Int]
    private var next = 0
    /// Places of the ranges that have started and not ended, in order.
    private var open: [Int] = []

    init(_ ranges: [CMTimeRange]) {
        self.ranges = ranges
        byStart = ranges.indices.sorted { ranges[$0].start < ranges[$1].start }
    }

    /// The places of those that hold all of `stretch`, in order. Each
    /// stretch asked for starts where the one before ended, or later.
    mutating func places(over stretch: CMTimeRange) -> [Int] {
        var started = false
        while next < byStart.count, ranges[byStart[next]].start <= stretch.start {
            open.append(byStart[next])
            next += 1
            started = true
        }
        open.removeAll { ranges[$0].end < stretch.end }
        if started { open.sort() }
        return open
    }
}
