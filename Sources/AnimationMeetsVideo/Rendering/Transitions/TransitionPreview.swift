import CoreGraphics
import CoreImage
import CoreMedia
import Foundation

/// Small pictures of transitions, drawn by what draws them in the viewer
/// and the export (`EdgeTransitions`, `TransitionRenderer`) from the two
/// pictures one goes between: what the Transition Designer shows of each
/// kind (docs/transition-designer.md, "The kinds").
enum TransitionPreview {
    /// How wide they are, in pixels; the timeline's shape gives the height.
    static let width = 176

    /// Red, green, blue and alpha multiplied by it, rows from the top.
    struct Picture: Sendable, Equatable {
        let width: Int
        let height: Int
        let pixels: [UInt8]

        var image: CGImage? { CGImage.fromBytes(pixels, width: width, height: height) }

        /// Red, green, blue and alpha at a spot in fractions of it.
        func color(x: Double, y: Double) -> [Double] {
            let column = min(Int(x * Double(width)), width - 1), row = min(Int(y * Double(height)), height - 1)
            return (0..<4).map { Double(pixels[(row * width + column) * 4 + $0]) / 255 }
        }
    }

    /// The two pictures a transition goes between, at the previews' size.
    struct Pair: Sendable, Equatable {
        let id = UUID()
        let width: Int
        let height: Int
        /// Red, green, blue and alpha, rows from the top.
        let before: [Float]
        let after: [Float]

        /// `before` and `after` made small; nil for black.
        init(before: SubjectPicture?, after: SubjectPicture?, frameSize: CGSize) {
            width = TransitionPreview.width
            let shape = frameSize.width > 0 ? frameSize.height / frameSize.width : 9.0 / 16
            height = max(Int((Double(width) * shape).rounded()), 8)
            self.before = Self.small(before, width, height)
            self.after = Self.small(after, width, height)
        }

        static func == (a: Pair, b: Pair) -> Bool { a.id == b.id }

        /// Each point the average of up to sixteen under it.
        private static func small(_ picture: SubjectPicture?, _ width: Int, _ height: Int) -> [Float] {
            var out = [Float](repeating: 0, count: width * height * 4)
            guard let picture, picture.width > 0, picture.height > 0 else {
                for index in stride(from: 3, to: out.count, by: 4) { out[index] = 1 }
                return out
            }
            let taken = 4
            picture.pixels.withUnsafeBufferPointer { pixels in
                for y in 0..<height {
                    for x in 0..<width {
                        var sum = SIMD4<Float>.zero
                        for v in 0..<taken {
                            let row = min((y * taken + v) * picture.height / (height * taken), picture.height - 1)
                            for u in 0..<taken {
                                let column = min((x * taken + u) * picture.width / (width * taken), picture.width - 1)
                                let at = (row * picture.width + column) * 4
                                sum += SIMD4(Float(pixels[at + 2]), Float(pixels[at + 1]), Float(pixels[at]), Float(pixels[at + 3]))
                            }
                        }
                        let color = sum / Float(taken * taken * 255), at = (y * width + x) * 4
                        for channel in 0..<4 { out[at + channel] = color[channel] }
                    }
                }
            }
            return out
        }
    }

    /// A transition of `kind` with `progress` (0 to 1) of the way gone, on
    /// a way in from `pair.before` under the clip to the clip over it, and
    /// on a way out the other way round.
    static func picture(_ kind: TransitionKind, _ options: TransitionOptions, at edge: TransitionEdge, progress: Double, of pair: Pair) -> Picture {
        let before = FloatBitmap.image(pair.before, width: pair.width, height: pair.height)
        let after = FloatBitmap.image(pair.after, width: pair.width, height: pair.height)
        return picture(kind, options, at: edge, progress: progress, from: before, to: after, width: pair.width, height: pair.height)
    }

    private static func picture(
        _ kind: TransitionKind, _ options: TransitionOptions, at edge: TransitionEdge, progress: Double, from before: CIImage, to after: CIImage,
        width: Int, height: Int
    ) -> Picture {
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let drawn = draw(kind, options, at: edge, progress: progress, from: before, to: after, in: bounds)
            .composited(over: CIImage(color: .black)).cropped(to: bounds)
        let values = FloatBitmap.read(drawn, width: width, height: height)
        return Picture(width: width, height: height, pixels: values.map { UInt8(max(0, min(1, $0)) * 255 + 0.5) })
    }

    /// The transition of a clip of a second that is all transition, so
    /// that what it does is worked out where it is for a real one.
    private static func draw(
        _ kind: TransitionKind, _ options: TransitionOptions, at edge: TransitionEdge, progress: Double, from before: CIImage, to after: CIImage, in bounds: CGRect
    ) -> CIImage {
        let second = CMTime(value: 60_000, timescale: 60_000)
        var clip = TimelineClip(source: .graphic, startOffset: .zero, trimStart: .zero, trimEnd: second)
        clip.setTransition(ClipTransition(kind: kind, duration: second, options: options), at: edge)
        let time = CMTime(value: CMTimeValue((progress.clamped(between: 0, and: 1) * 60_000).rounded()), timescale: 60_000)
        let shown = edge == .leading ? after : before, under = edge == .leading ? before : after
        guard let edges = EdgeTransitions(clip: clip, frameSize: bounds.size) else { return shown }
        if let frame = edges.transitionFrame(at: time) {
            return TransitionRenderer.draw(frame, from: before, to: after, in: bounds)
        }
        // As `LayeredCompositor.finishedPicture` puts them on a clip, whose
        // frame measures y downward and the output upward.
        let effect = edges.effect(at: time)
        let turned = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: bounds.height)
        var picture = shown.transformed(by: turned.concatenating(effect.transform).concatenating(turned))
        if let visible = effect.visibleRect {
            picture = picture.cropped(to: CGRect(x: visible.minX, y: bounds.height - visible.maxY, width: visible.width, height: visible.height))
        }
        if effect.opacity != 1 {
            picture = picture.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(effect.opacity))])
        }
        if let reveal = effect.lumaReveal {
            var mask = LayeredCompositor.revealMask(of: reveal.keysIncoming ? picture : under, reveal)
            if !reveal.keysIncoming { mask = mask.applyingFilter("CIColorInvert") }
            picture = picture.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: CIImage.empty(),
                kCIInputMaskImageKey: mask,
            ])
        }
        return picture.composited(over: under)
    }

    // MARK: Every kind, and one moving

    /// What the pictures of the kinds are made from.
    struct Request: Sendable, Equatable {
        var pair: Pair
        var edge: TransitionEdge
        /// The transition there now, whose settings a kind keeps where it
        /// has them too.
        var transition: ClipTransition
    }

    /// The kinds it draws, in the panel's order: those of pictures.
    static let kinds = TransitionKind.allCases.filter { !$0.isAudio }

    /// How far a still of `kind` has got: to where both pictures show.
    static func stillProgress(_ kind: TransitionKind) -> Double {
        // Its color is all there is in the middle.
        kind == .dipToColor ? 0.3 : 0.42
    }

    /// Every kind partway through.
    static func stills(_ request: Request) -> [TransitionKind: Picture] {
        let pair = request.pair
        let before = FloatBitmap.image(pair.before, width: pair.width, height: pair.height)
        let after = FloatBitmap.image(pair.after, width: pair.width, height: pair.height)
        return Dictionary(uniqueKeysWithValues: kinds.map { kind in
            (kind, picture(
                kind, kind.options(replacing: request.transition), at: request.edge, progress: stillProgress(kind), from: before, to: after,
                width: pair.width, height: pair.height
            ))
        })
    }

    struct StripRequest: Sendable, Equatable {
        var request: Request
        var kind: TransitionKind
    }

    /// One kind from start to end, a picture for each of equal steps of
    /// how far it has got.
    struct Strip: Sendable {
        let kind: TransitionKind
        let pictures: [Picture]

        static let count = 25

        init(_ asked: StripRequest) {
            kind = asked.kind
            let pair = asked.request.pair, options = asked.kind.options(replacing: asked.request.transition)
            let before = FloatBitmap.image(pair.before, width: pair.width, height: pair.height)
            let after = FloatBitmap.image(pair.after, width: pair.width, height: pair.height)
            pictures = (0..<Self.count).map { step in
                TransitionPreview.picture(
                    asked.kind, options, at: asked.request.edge, progress: Double(step) / Double(Self.count - 1), from: before, to: after,
                    width: pair.width, height: pair.height
                )
            }
        }

        func picture(at progress: Double) -> Picture {
            pictures[Int((progress.clamped(between: 0, and: 1) * Double(pictures.count - 1)).rounded())]
        }
    }

    // MARK: The two pictures

    /// The pictures the transition at `edge` of a clip goes between, read
    /// from the timeline: at a cut, the frames beside the transition, and
    /// at an open end the timeline halfway through it, without the clip and
    /// with all of it.
    static func pair(
        at edge: TransitionEdge, of clipID: UUID, in timelineID: UUID, of project: EditingProject, copies: ViewerCopyIndex? = nil
    ) async -> Pair? {
        guard let span = project.transitionSpan(at: edge, of: clipID, in: timelineID), let timeline = project.timeline(id: timelineID) else { return nil }
        let frame = timeline.frameDuration
        let project = project.keepingPictures(around: span.start, span.end, in: timelineID)
        func read(_ project: EditingProject, at time: CMTime) async -> SubjectPicture? {
            guard time >= .zero, time < timeline.duration else { return nil }
            return await MaskPicture(ofTimeline: timelineID, of: project, copies: copies).image(at: timeline.snappedToFrame(time))
        }
        let before: SubjectPicture?, after: SubjectPicture?
        if span.cut != nil {
            before = await read(project, at: CMTimeSubtract(span.start, frame))
            after = await read(project, at: span.end)
        } else {
            let at = CMTimeMinimum(span.middle, CMTimeSubtract(timeline.duration, frame))
            var without = project, with = project
            without.editClip(clipID, in: timelineID) { $0.enabled = false }
            with.editClip(clipID, in: timelineID) { $0.setTransition(nil, at: edge) }
            let under = await read(without, at: at), clip = await read(with, at: at)
            before = edge == .leading ? under : clip
            after = edge == .leading ? clip : under
        }
        guard !Task.isCancelled else { return nil }
        return Pair(before: before, after: after, frameSize: timeline.frameSize)
    }
}

private extension EditingProject {
    /// The timeline with no more clips than its pictures from `start` to
    /// `end` need, so that two are soon read from a long one: on each layer
    /// those there, and the one before and after them, whose footage a
    /// transition may play on.
    func keepingPictures(around start: CMTime, _ end: CMTime, in timelineID: UUID) -> EditingProject {
        var project = self
        project.updateTimeline(timelineID) { timeline in
            // Sound may draw a picture too, a Waveform's.
            for index in timeline.layers.indices where timeline.layers[index].kind == .video {
                let clips = timeline.layers[index].clips.sorted { $0.startOffset < $1.startOffset }
                let near = clips.indices.filter { clips[$0].startOffset <= end && clips[$0].endOffset >= start }
                guard let first = near.first, let last = near.last else {
                    timeline.layers[index].clips = []
                    continue
                }
                timeline.layers[index].clips = Array(clips[max(first - 1, 0)...min(last + 1, clips.count - 1)])
            }
        }
        return project
    }
}
