import AVFoundation
import CoreImage
import CoreMedia
import Foundation
import os
import QuartzCore

/// One stretch of a timeline for `LayeredCompositor`: the clips drawn in
/// it, top first, as a tree (see `DrawClip`).
final class LayeredInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    /// The track whose frames are the stretch's frames as they are, for one
    /// picture that needs no drawing; invalid otherwise.
    let passthroughTrackID: CMPersistentTrackID
    let clips: [DrawClip]
    /// The timeline's frame size. The player may draw smaller than this.
    let renderSize: CGSize
    let colorSpace: ProjectColorSpace
    /// How far past the frame, as a fraction of its size on each side,
    /// pictures that are moved off it are kept for later steps.
    let canvasMargin: Double
    /// Told how long each frame took, when the viewer is watching; how
    /// heavy playing frames are sets how much the viewer draws.
    let meter: RenderMeter?
    /// What the viewer asks of drawing while it plays; nil to draw everything
    /// at full quality, as export does.
    let options: DrawingOptions?
    /// Where the frames it is drawn from are kept, for the viewer to draw
    /// the frame again with new values without decoding (see
    /// `LiveFrameRenderer`); nil to keep nothing.
    let capture: SourceCapture?
    /// Which clips' finished pictures are kept for later frames (see
    /// `ClipPictureCache`).
    let keeping: ClipPictureCache.Keeping
    /// The viewer's background (`Timeline.previewBackground`): the frame is
    /// drawn over transparency and then over this color, so it shows where
    /// export shows black, never blending with the clips. Nil over black.
    let background: [Double]?
    /// Whether the frame is left over transparency, neither black nor a
    /// background under it: a ProRes 4444 export asked to keep
    /// transparency (`CompositionExporter.keepsTransparency`).
    let keepsTransparency: Bool
    /// Tracks asked of the player though nothing in the stretch draws them,
    /// so their decoding runs on through it. A stretch played from its
    /// render asks for the footage the stretch after it draws: decoding
    /// that from cold where the render ends took up to a third of a second
    /// with keyframes seconds apart, and the viewer stood still.
    let decodedOnly: [CMPersistentTrackID]
    /// The matte wipe maps of the build it is part of
    /// (`MatteMaps.load`).
    let mattes: MatteMapSet
    /// Whether the finished frame is dithered (`OutputDither`).
    let dithers: Bool

    init(
        timeRange: CMTimeRange, clips: [DrawClip], passthrough: CMPersistentTrackID = kCMPersistentTrackID_Invalid,
        renderSize: CGSize, colorSpace: ProjectColorSpace, canvasMargin: Double = EditingProject.defaultCanvasMargin,
        meter: RenderMeter? = nil, options: DrawingOptions? = nil, capture: SourceCapture? = nil,
        keeping: ClipPictureCache.Keeping = .trails, background: [Double]? = nil, keepsTransparency: Bool = false,
        decodedOnly: [CMPersistentTrackID] = [], mattes: MatteMapSet = MatteMapSet(), dithers: Bool = false
    ) {
        self.timeRange = timeRange
        self.clips = clips
        self.background = background
        self.keepsTransparency = keepsTransparency
        // A picture passed through as it is would cover the background,
        // and a gap's blank frame the transparency.
        passthroughTrackID = background == nil && !keepsTransparency ? passthrough : kCMPersistentTrackID_Invalid
        self.renderSize = renderSize
        self.colorSpace = colorSpace
        self.canvasMargin = canvasMargin
        self.meter = meter
        self.options = options
        self.capture = capture
        self.keeping = keeping
        self.decodedOnly = decodedOnly
        self.mattes = mattes
        self.dithers = dithers
        requiredSourceTrackIDs = Set(clips.flatMap(\.allTrackIDs) + decodedOnly).sorted().map { NSNumber(value: $0) }
    }

    /// The same stretch drawing `clips` instead, keeping pictures as
    /// `keeping` says, or as this one does.
    func drawing(_ clips: [DrawClip], capture: SourceCapture? = nil, keeping: ClipPictureCache.Keeping? = nil) -> LayeredInstruction {
        LayeredInstruction(
            timeRange: timeRange, clips: clips, passthrough: passthroughTrackID, renderSize: renderSize,
            colorSpace: colorSpace, canvasMargin: canvasMargin, meter: meter, options: options, capture: capture,
            keeping: keeping ?? self.keeping, background: background, keepsTransparency: keepsTransparency, decodedOnly: decodedOnly,
            mattes: mattes, dithers: dithers
        )
    }

    /// The same stretch drawn as a viewer asks for it by `options`, not at
    /// full quality, and its frames measured by `meter`.
    func viewed(with options: DrawingOptions, meter: RenderMeter) -> LayeredInstruction {
        LayeredInstruction(
            timeRange: timeRange, clips: clips, passthrough: passthroughTrackID, renderSize: renderSize,
            colorSpace: colorSpace, canvasMargin: canvasMargin, meter: meter, options: options, capture: capture,
            keeping: keeping, background: background, keepsTransparency: keepsTransparency, decodedOnly: decodedOnly,
            mattes: mattes, dithers: dithers
        )
    }
}

/// The decoded frames one frame of the viewer was drawn from, by track, with
/// the stretch's instruction, its time, and the size and pixel format it was
/// drawn in, kept so the frame can be drawn again with new values
/// (`FrameRedrawer`). Written by the compositor's queue, read after the
/// frame is done.
///
/// Only the frame at the time it is armed for is kept: a paused player
/// draws the frames after it ahead (prerolling), which would otherwise
/// take its place, and a playing one has no use for any.
final class SourceCapture: @unchecked Sendable {
    struct Recorded {
        var instruction: LayeredInstruction
        var frames: [CMPersistentTrackID: CVPixelBuffer]
        var size: CGSize
        /// The composition time the frame was drawn for.
        var time: CMTime
        /// The format the compositor drew into, which a frame drawn again
        /// is drawn into too, so the two are the same picture.
        var pixelFormat: OSType
    }

    private let lock = NSLock()
    private var drawn: Recorded?
    private var armed: CMTime?
    /// Bumped each time it is armed, so a frame asked for before then isn't
    /// taken for the one armed for now.
    private var arming = 0
    /// The compositor's requests for the armed frame not yet finished, and
    /// when the last one was.
    private var open = 0
    private var finished: ContinuousClock.Instant?

    /// Keeps the frame showing `time` once it is drawn, and lets go of what
    /// was kept for another time; nil keeps nothing.
    func arm(at time: CMTime?) {
        lock.withLock {
            armed = time
            arming += 1
            open = 0
            finished = nil
            if let drawn, let time, drawn.time == time { return }
            drawn = nil
        }
    }

    /// Whether the frame drawn for `time`, `frameDuration` long, is the one
    /// armed for.
    func wants(_ time: CMTime, frameDuration: CMTime) -> Bool {
        lock.withLock { isArmed(for: time, frameDuration: frameDuration) }
    }

    private func isArmed(for time: CMTime, frameDuration: CMTime) -> Bool {
        guard let armed else { return false }
        let end = frameDuration.isNumeric && frameDuration > .zero ? CMTimeAdd(time, frameDuration) : time
        return CMTimeCompare(time, armed) <= 0 && (CMTimeCompare(armed, end) < 0 || time == armed)
    }

    /// The compositor was asked for the frame at `time`: what to give
    /// `finish` once it has drawn or dropped it, nil when it isn't the one
    /// armed for.
    func begin(_ time: CMTime, frameDuration: CMTime) -> Int? {
        lock.withLock {
            guard isArmed(for: time, frameDuration: frameDuration) else { return nil }
            open += 1
            return arming
        }
    }

    func finish(_ begun: Int?) {
        lock.withLock {
            guard let begun, begun == arming else { return }
            open -= 1
            finished = .now
        }
    }

    /// Whether the armed frame is being drawn or waits its turn, or was
    /// finished so lately that the player may not have handed it over.
    var isUnderWay: Bool {
        lock.withLock { open > 0 || finished.map { .now - $0 < Self.handover } ?? false }
    }

    /// How long a finished frame may take to reach the viewer, which looks
    /// for it at each refresh of the screen.
    static let handover: Duration = .milliseconds(100)

    func record(_ instruction: LayeredInstruction, frames: [CMPersistentTrackID: CVPixelBuffer], size: CGSize, time: CMTime, pixelFormat: OSType) {
        lock.withLock { drawn = Recorded(instruction: instruction, frames: frames, size: size, time: time, pixelFormat: pixelFormat) }
    }

    var recorded: Recorded? { lock.withLock { drawn } }
}

/// Draws a timeline with Core Image on the GPU through Metal, for the viewer
/// and for export alike. Each clip goes through its stack and then its
/// transitions and is drawn over the clips below it; a nested timeline is
/// drawn first on transparency, as one picture, unless it passes through.
///
/// Geometry is worked out in each timeline's frame, in pixels with the
/// origin at the top left and y down, as AVFoundation does; Core Image's
/// origin is at the bottom left, so each picture is flipped into that space
/// and back out. The viewer may ask for a smaller size: every picture is
/// then drawn straight to it, rather than drawing full size and scaling.
///
/// It works on the frames' encoded values, without color management, so
/// the film dissolve keys on brightness as it looks rather than as light.
class LayeredCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    private let context = FrameContext()
    /// The viewer's frames, drawn one at a time in the order asked for, so
    /// the newest is never held up behind a later one and a seek lets go of
    /// everything after the frame being drawn.
    private let queue = DispatchQueue(label: "LayeredCompositor", qos: .userInitiated)
    /// Export's and renders' frames (drawn without `DrawingOptions`), a few
    /// at once, so one frame's work on the processor (building its picture,
    /// measuring motion) overlaps another's on the GPU. AVFoundation takes
    /// frames finished in any order and writes them in order.
    private let exportQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "LayeredCompositor.export"
        queue.maxConcurrentOperationCount = LayeredCompositor.exportConcurrency
        queue.qualityOfService = .userInitiated
        return queue
    }()
    /// How many frames export draws at once. Two took a 96-frame 1080p
    /// export of three blurred, motion-blurred layers from 1.39 s to 1.00 s;
    /// three and four were no faster, and hold more frames in memory.
    static let exportConcurrency = 2
    /// Optical Flow's motion between pairs of frames, measured once for every
    /// moment drawn between them.
    private let flows = FlowFieldCache()
    /// Export's and renders' finished pictures of clips with trails, for
    /// their copies in later frames; the viewer's are its options'.
    private let pictures = ClipPictureCache(budget: 512 << 20)
    /// Bumped when the player gives up on the requests it has made, as on
    /// a seek: those still queued are let go undrawn.
    private let generation = OSAllocatedUnfairLock(initialState: 0)

    /// The format frames are decoded into and drawn in. Half floats keep
    /// HDR sources and timelines intact.
    class var pixelFormat: OSType { kCVPixelFormatType_64RGBAHalf }

    var sourcePixelBufferAttributes: [String: any Sendable]? {
        [kCVPixelBufferPixelFormatTypeKey as String: [Self.pixelFormat]]
    }
    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
        [kCVPixelBufferPixelFormatTypeKey as String: [Self.pixelFormat]]
    }
    var supportsWideColorSourceFrames: Bool { Self.pixelFormat == kCVPixelFormatType_64RGBAHalf }
    var supportsHDRSourceFrames: Bool { Self.pixelFormat == kCVPixelFormatType_64RGBAHalf }

    override init() {
        super.init()
        CompositorCensus.born(self)
    }

    deinit {
        CompositorCensus.died(self)
    }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        CompositorCensus.started(self)
        let requestedIn = generation.withLock { $0 }
        let instruction = request.videoCompositionInstruction as? LayeredInstruction
        let begun = instruction?.capture?.begin(
            request.compositionTime, frameDuration: request.renderContext.videoComposition.frameDuration
        )
        if let instruction, instruction.options == nil {
            let work: @Sendable () -> Void = { [self] in
                drawWhole(request, instruction, requestedIn: requestedIn)
                instruction.capture?.finish(begun)
            }
            // Frames that take much of the Mac's memory one at a time.
            if FrameMemory.estimate(instruction, at: request.compositionTime) > FrameMemory.sharedLimit {
                exportQueue.addBarrierBlock(work)
            } else {
                exportQueue.addOperation(work)
            }
        } else {
            queue.async { [self] in
                drawWhole(request, instruction, requestedIn: requestedIn)
                instruction?.capture?.finish(begun)
            }
        }
    }

    /// `draw`, whole where the frame allows it (`FrameContext`).
    private func drawWhole(_ request: AVAsynchronousVideoCompositionRequest, _ instruction: LayeredInstruction?, requestedIn: Int) {
        let fits = instruction?.fitsTexture(outputSize: request.renderContext.size) ?? false
        FrameContext.$fits.withValue(fits) { draw(request, instruction, requestedIn: requestedIn) }
    }

    private func draw(_ request: AVAsynchronousVideoCompositionRequest, _ instruction: LayeredInstruction?, requestedIn: Int) {
        guard generation.withLock({ $0 }) == requestedIn else {
            CompositorCensus.finished(self, .cancelled)
            request.finishCancelledRequest()
            return
        }
        autoreleasepool {
            guard let instruction, let made = try? request.renderContext.makeMutablePixelBuffer() else {
                CompositorCensus.finished(self, .failed)
                request.finish(with: CompositionError.exportFailed("A frame couldn't be drawn."))
                return
            }
            // Made for this frame, and written here alone until it is
            // handed over.
            let frame = CVReadOnlyPixelBuffer(made)
            let output = frame.unsafeBuffer
            let started = CACurrentMediaTime()
            let size = request.renderContext.size
            if let capture = instruction.capture,
               capture.wants(request.compositionTime, frameDuration: request.renderContext.videoComposition.frameDuration) {
                // Every frame it may draw, kept for drawing it again.
                var frames: [CMPersistentTrackID: CVPixelBuffer] = [:]
                for value in instruction.requiredSourceTrackIDs ?? [] {
                    guard let id = (value as? NSNumber)?.int32Value else { continue }
                    frames[id] = request.sourceReadOnlyPixelBuffer(byTrackID: id)?.unsafeBuffer
                }
                capture.record(
                    instruction, frames: frames, size: size, time: request.compositionTime,
                    pixelFormat: CVPixelBufferGetPixelFormatType(output)
                )
            }
            // A value drag held to one side of the project is seen as the
            // viewer plays (see `LiveValues`).
            let drawn = instruction.followingHeldValues(instruction.options?.liveValues.clips)
            let image = Self.compose(
                drawn, at: request.compositionTime, outputSize: size, flows: flows, pictures: instruction.options?.pictures ?? pictures
            ) {
                request.sourceReadOnlyPixelBuffer(byTrackID: $0)?.unsafeBuffer
            }
            do {
                try context.draw(instruction.finished(image), into: output)
            } catch {
                NSLog("A frame at %.3f s couldn't be drawn: %@", request.compositionTime.seconds, "\(error)")
                // The viewer goes on to the next; a file isn't written
                // with a frame missing from it.
                if instruction.options == nil {
                    CompositorCensus.finished(self, .failed)
                    request.finish(with: CompositionError.exportFailed("A frame couldn't be drawn."))
                    return
                }
            }
            instruction.colorSpace.attach(to: output)
            // A playing frame is measured against how long it is on screen,
            // and the viewer draws later ones more or less by that.
            let playing = instruction.options?.isPlaying == true
            let frameSeconds = request.renderContext.videoComposition.frameDuration.seconds
            if let meter = instruction.meter {
                meter.record(renderSeconds: CACurrentMediaTime() - started, frameSeconds: playing ? frameSeconds : nil)
                if playing { instruction.options?.adapt(to: meter) }
            }
            CompositorCensus.finished(self, .drawn)
            request.finish(withComposedPixelBuffer: frame)
        }
    }

    /// Lets go of the queued requests rather than drawing them first; the
    /// one being drawn finishes as usual.
    func cancelAllPendingVideoCompositionRequests() {
        CompositorCensus.cancelledAll(self)
        generation.withLock { $0 += 1 }
    }

    /// The frame at `time`: the instruction's clips from the bottom up over
    /// black. `flows` keeps Optical Flow's motion for other frames, and
    /// `pictures` clips' finished pictures, as the instruction's `keeping`
    /// says.
    static func compose(
        _ instruction: LayeredInstruction,
        at time: CMTime,
        outputSize: CGSize,
        flows: FlowFieldCache? = nil,
        pictures: ClipPictureCache? = nil,
        frame: @escaping (CMPersistentTrackID) -> CVPixelBuffer?
    ) -> CIImage {
        let renderSize = instruction.renderSize
        let bounds = CGRect(origin: .zero, size: outputSize)
        // The render context may be smaller than the timeline's frame, as
        // when the player draws at a reduced size.
        let scale = renderSize.width > 0 ? outputSize.width / renderSize.width : 1
        let drawing = Drawing(
            time: time,
            frameTime: time,
            scale: CGSize(width: scale, height: renderSize.height > 0 ? outputSize.height / renderSize.height : 1),
            canvasMargin: instruction.canvasMargin,
            options: instruction.options,
            // Drawn ahead for playback, it is drawn as playing will draw it.
            isPlaying: instruction.keeping == .all || instruction.options?.isPlaying == true,
            flows: flows,
            pictures: pictures,
            keeping: instruction.keeping,
            mattes: instruction.mattes,
            source: frame
        )
        let clips = drawing.followingArt(instruction.clips, frame: renderSize)
        if instruction.keepsTransparency {
            let clear = CIImage(color: .clear).cropped(to: bounds)
            return drawing.draw(clips, frame: renderSize, over: clear, outer: .identity).cropped(to: bounds)
        }
        guard let rgb = instruction.background, rgb.count == 3 else {
            let black = CIImage(color: .black).cropped(to: bounds)
            return drawing.draw(clips, frame: renderSize, over: black, outer: .identity).cropped(to: bounds)
        }
        // In the timeline's encoded values, as fills are: the context
        // converts nothing.
        let background = CIImage(color: CIColor(red: rgb[0], green: rgb[1], blue: rgb[2])).cropped(to: bounds)
        let clear = CIImage(color: .clear).cropped(to: bounds)
        return drawing.draw(clips, frame: renderSize, over: clear, outer: .identity)
            .composited(over: background).cropped(to: bounds)
    }

    /// White where the picture is bright enough to show through by now,
    /// black where it isn't, with a soft edge between.
    static func revealMask(of image: CIImage, _ reveal: LumaReveal) -> CIImage {
        let (gain, bias) = reveal.gainAndBias
        let weights = CIVector(x: 0.2126 * gain, y: 0.7152 * gain, z: 0.0722 * gain, w: 0)
        return image
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": weights,
                "inputGVector": weights,
                "inputBVector": weights,
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: bias, y: bias, z: bias, w: 1),
            ])
            .applyingFilter("CIColorClamp", parameters: [
                "inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1),
            ])
    }
}

/// How the clips of a pass-through nested timeline are placed in the
/// timeline it passes through to: from their own frame into that one.
struct OuterPlacement {
    var matrix = CGAffineTransform.identity
    var opacity = 1.0
    /// Whether the clips are those of a pass-through nested timeline,
    /// drawn straight into the timeline above. An adjustment layer in one
    /// reaches no further than that nested timeline's own layers.
    var passesThrough = false

    static let identity = OuterPlacement()
}

/// The finished pictures of the layers masking others in one frame. Used by
/// the one thread drawing it.
final class MaskPictures {
    struct Key: Hashable {
        var mask: UUID
        var time: CMTime
        var matrix: [CGFloat]

        init(mask: UUID, time: CMTime, matrix: CGAffineTransform) {
            self.mask = mask
            self.time = time
            self.matrix = [matrix.a, matrix.b, matrix.c, matrix.d, matrix.tx, matrix.ty]
        }
    }

    private var made: [Key: CIImage] = [:]

    func picture(for key: Key, make: () -> CIImage) -> CIImage {
        if let picture = made[key] { return picture }
        let picture = make()
        made[key] = picture
        return picture
    }
}

/// Draws one frame: the clips of a timeline, then those of the timelines
/// nested in them.
struct Drawing {
    var time: CMTime
    /// The moment of the frame being drawn, whose footage `source` gives,
    /// whatever moment `time` is moved to.
    let frameTime: CMTime
    /// Output pixels per frame pixel, in each direction.
    var scale: CGSize
    /// How far past a frame's edges pictures are kept, as a fraction of its
    /// size.
    var canvasMargin: Double
    /// Set to keep pictures in another rectangle, for a pattern's.
    var canvasLimit: CGRect?
    /// For a pattern's art drawn to be repeated: the cell whose edges its
    /// own go on past.
    @Boxed var carry: PatternCarry? = nil
    /// What the viewer asks of drawing while it plays, if it is the viewer.
    var options: DrawingOptions?
    /// Whether it is drawn as the viewer plays, read once for the frame.
    var isPlaying: Bool
    /// Where Optical Flow's motion between two frames is kept, if anywhere.
    var flows: FlowFieldCache?
    /// Where clips' finished pictures are kept, if anywhere, and which.
    var pictures: ClipPictureCache?
    var keeping: ClipPictureCache.Keeping = .trails
    /// The maps matte wipes draw with.
    var mattes = MatteMapSet()
    /// The pictures of layers that mask several, made once for the frame.
    let maskPictures = MaskPictures()
    /// The decoded frame of a composition track at `time`.
    let source: (CMPersistentTrackID) -> CVPixelBuffer?

    /// The same drawing at another moment.
    func at(_ time: CMTime) -> Drawing {
        var moved = self
        moved.time = time
        return moved
    }

    /// `clips` (top first) drawn bottom first over `output`, which holds
    /// the timeline whose frame is `frameSize`, in output pixels with the
    /// origin at the bottom left. Clips of a nested timeline that passes
    /// through are drawn here too, `outer` placing them.
    func draw(_ clips: [DrawClip], frame frameSize: CGSize, over output: CIImage, outer: OuterPlacement) -> CIImage {
        var output = output
        // What was drawn before the layer being drawn, which has two clips
        // at once only at a joined cut.
        var beneath = output
        for index in clips.indices.reversed() {
            if Self.startsLayer(index, of: clips) { beneath = output }
            output = draw(clips[index], frame: frameSize, over: output, beneath: beneath, outer: outer)
        }
        return output
    }

    /// Whether the clip at `index` is the first of its layer's drawn. Apart
    /// from `draw`, which would hold a copy of each clip it looks at while
    /// all that is nested in them is drawn.
    @inline(never)
    private static func startsLayer(_ index: Int, of clips: [DrawClip]) -> Bool {
        index == clips.count - 1 || clips[index].layerID != clips[index + 1].layerID
    }

    /// `clip` over `output`, which is `beneath` with the clip it joins, at a
    /// joined cut, over that.
    private func draw(_ clip: DrawClip, frame frameSize: CGSize, over output: CIImage, beneath: CIImage, outer: OuterPlacement) -> CIImage {
        if let drawn = drawHolding(clip, frame: frameSize, over: output, outer: outer) { return drawn }
        let under = backdrop(of: clip, over: output, beneath: beneath)
        // Which moment a nested timeline's pictures are drawn at is the
        // drawing's own time; so a group is drawn through `at`.
        if under !== output, let mixed = passingThroughJoint(clip, frame: frameSize, over: under, replacing: output, outer: outer) { return mixed }
        guard let picture = keptOrFinished(clip, at: time, frame: frameSize, over: under, replacing: output, outer: outer) else { return output }
        return placed(picture, of: clip, frame: frameSize, over: under, replacing: output, outer: outer)
    }

    /// What `clip` is drawn over. A transition goes from one clip to the
    /// other, so neither shows through the other's picture, however
    /// see-through that is: the clip is drawn over what is beneath both.
    /// Apart from `draw`, as `placed` is.
    @inline(never)
    private func backdrop(of clip: DrawClip, over output: CIImage, beneath: CIImage) -> CIImage {
        clip.stack.playsTwoPictures(atRoot: time) || clip.stack.playsOnPicture(atRoot: time) ? beneath : output
    }

    /// A nested timeline that passes through, at a joined cut with a
    /// transition on its own picture: its layers over `output`, without the
    /// clip it joins, mixed with `whole`, which has it, by how far the
    /// transition has got. Nil for anything else. Its picture holds what is
    /// under it, so how much of that is its own can't be told afterwards.
    @inline(never)
    private func passingThroughJoint(
        _ clip: DrawClip, frame frameSize: CGSize, over output: CIImage, replacing whole: CIImage, outer: OuterPlacement
    ) -> CIImage? {
        guard case .group(let group) = clip.content, group.passThrough, !group.isPattern, !clip.stack.playsTwoPictures(atRoot: time),
              let effect = clip.stack.resolve(atRoot: time).transition
        else { return nil }
        let layers = draw(
            group.children, frame: frameSize, over: output, outer: Self.placement(of: group, in: clip, at: time, outer: outer, fading: false)
        )
        // Wipes and film dissolves do nothing to it, here as elsewhere.
        let moved = EdgeTransitions.Effect(opacity: effect.opacity, transform: effect.transform)
        guard let covered = cover(of: layers, clip, moved, frame: frameSize, over: whole, outer: outer) else { return nil }
        return JointMix.mix(.empty(), cover: covered, beneath: layers, whole: whole)
    }

    /// Where the layers of `group`, which passes through, are placed: as
    /// the group is, its transition's move included, and its fade when
    /// `fading`.
    @inline(never)
    private static func placement(of group: GroupDraw, in clip: DrawClip, at time: CMTime, outer: OuterPlacement, fading: Bool) -> OuterPlacement {
        let resolved = clip.stack.resolve(atRoot: time)
        let placement = resolved.placement
        return OuterPlacement(
            matrix: group.toOuter
                .concatenating(placement.matrix)
                .concatenating(resolved.transition?.transform ?? .identity)
                .concatenating(outer.matrix),
            opacity: placement.opacity * (fading ? resolved.transition?.opacity ?? 1 : 1) * outer.opacity,
            passesThrough: true
        )
    }

    /// How far each pixel has gone over to `clip`, in alpha: a white frame
    /// put through its transition's `effect`. `picture` is the clip so far,
    /// which a film dissolve keys on; `whole` has the clip it joins.
    @inline(never)
    private func cover(
        of picture: CIImage, _ clip: DrawClip, _ effect: EdgeTransitions.Effect?, frame frameSize: CGSize, over whole: CIImage, outer: OuterPlacement
    ) -> CIImage? {
        guard let edges = clip.stack.edges else { return nil }
        let effect = effect ?? EdgeTransitions.Effect()
        let toOutput = Self.flip(height: frameSize.height).concatenating(CGAffineTransform(scaleX: scale.width, y: scale.height))
        var cover = CIImage(color: CIColor(red: 1, green: 1, blue: 1, alpha: effect.opacity))
            .cropped(to: CGRect(origin: .zero, size: edges.frameSize))
            .transformed(by: effect.transform.concatenating(outer.matrix).concatenating(toOutput))
        if let visible = effect.visibleRect { cover = cover.cropped(to: outputRect(visible, frame: frameSize, outer: outer)) }
        if let reveal = effect.lumaReveal {
            // The picture's colors are the same through the mask it has, and
            // where that leaves nothing, black keys as nothing too.
            let keyed = (reveal.keysIncoming ? picture : whole).composited(over: CIImage(color: .clear))
            let share = LayeredCompositor.revealMask(of: keyed, reveal).applyingFilter("CIColorMatrix", parameters: [
                "inputAVector": CIVector(x: reveal.keysIncoming ? 1 : -1, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: reveal.keysIncoming ? 0 : 1),
            ])
            cover = cover.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: share])
        }
        return cover
    }

    /// A rectangle of a clip's own frame, which a pass-through nested
    /// timeline places in the frame it passes to, in output pixels.
    private func outputRect(_ rect: CGRect, frame frameSize: CGSize, outer: OuterPlacement) -> CGRect {
        let rect = rect.applying(outer.matrix)
        return CGRect(
            x: rect.minX * scale.width, y: (frameSize.height - rect.maxY) * scale.height,
            width: rect.width * scale.width, height: rect.height * scale.height
        )
    }

    /// A clip's finished picture over `output`, with its motion blur, trails
    /// and transition, which goes between that and `whole`, what is there
    /// without the clip. Apart from `draw` for the stack it takes, which a
    /// timeline nested in others needn't hold while they are drawn.
    @inline(never)
    private func placed(
        _ finished: CIImage, of clip: DrawClip, frame frameSize: CGSize, over output: CIImage, replacing whole: CIImage, outer: OuterPlacement
    ) -> CIImage {
        var picture = finished
        let shutter = clip.stack.shutter
        // At a joined cut, with a transition on the clip's own picture.
        let mixes = whole !== output && !clip.stack.playsTwoPictures(atRoot: time)
        func coverNow(of picture: CIImage, at moment: CMTime) -> CIImage? {
            cover(of: picture, clip, clip.stack.resolve(atRoot: moment).transition, frame: frameSize, over: whole, outer: outer)
        }
        var covered = mixes ? coverNow(of: finished, at: time) : nil

        // Motion blur: the finished clip drawn at moments across the shutter
        // and averaged. The viewer draws fewer while playing.
        if let blur = shutter.motionBlur?.clamped {
            let samples = options.map { $0.motionBlurSamples(wanted: blur.samples, asPlaying: keeping == .all) } ?? blur.samples
            let open = clip.stack.frameDuration.seconds > 0 ? clip.stack.frameDuration.seconds : 1.0 / 24
            let shutterSeconds = open * blur.angle / 360
            if samples > 1, shutterSeconds > 0 {
                let weight = CGFloat(1) / CGFloat(samples)
                var sum: CIImage?, coveredSum: CIImage?
                func added(_ picture: CIImage, to sum: CIImage?) -> CIImage {
                    // The matrix works on colors before they are multiplied by
                    // alpha, so scaling alpha alone scales the picture.
                    let scaled = picture.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: weight)])
                    return sum.map { scaled.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: $0]) } ?? scaled
                }
                for index in 0..<samples {
                    let moment = CMTimeAdd(time, CMTime(seconds: shutterSeconds * ((Double(index) + 0.5) / Double(samples) - 0.5), preferredTimescale: 240_000))
                    guard let sample = keptOrFinished(clip, at: moment, frame: frameSize, over: output, replacing: whole, outer: outer) else { continue }
                    sum = added(sample, to: sum)
                    // Blurred as the clip is, so that its edges stay the clip's.
                    if mixes, let share = coverNow(of: sample, at: moment) { coveredSum = added(share, to: coveredSum) }
                }
                if let sum { picture = sum }
                if let coveredSum { covered = coveredSum }
            }
        }

        // Trails: copies of the finished clip from earlier moments, under it,
        // the furthest first.
        if case .media(let media) = clip.content, !media.trails.isEmpty {
            var under: CIImage?
            for trail in media.trails.reversed() {
                let moment = clip.stack.moment(trail.delay, before: time)
                guard let copy = keptOrFinished(clip, at: moment, frame: frameSize, over: output, replacing: whole, outer: outer, trail: trail) else { continue }
                let faded = trail.strength == 1 ? copy : copy.applyingFilter("CIColorMatrix", parameters: [
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(trail.strength)),
                ])
                under = under.map { faded.composited(over: $0) } ?? faded
            }
            if let under { picture = picture.composited(over: under) }
        }
        if let covered { return JointMix.mix(picture, cover: covered, beneath: output, whole: whole) }
        let together = picture.composited(over: output)
        guard let transition = clip.stack.transitionFrame(atRoot: time) else { return together }
        return TransitionRenderer.draw(
            transition,
            from: transition.entering ? whole : together,
            to: transition.entering ? together : whole,
            in: CGRect(x: 0, y: 0, width: frameSize.width * scale.width, height: frameSize.height * scale.height),
            mattes: mattes
        )
    }

    /// An adjustment clip, or a masked layer's, each of which draws the
    /// clips it holds; nil for one with a picture of its own. Apart from
    /// `draw`, which every level of nesting is inside: what it unpacks here
    /// took stack there, and timelines nested to the limit ran out of it.
    @inline(never)
    private func drawHolding(_ clip: DrawClip, frame frameSize: CGSize, over output: CIImage, outer: OuterPlacement) -> CIImage? {
        switch clip.content {
        case .adjustment(let adjustment):
            drawAdjustment(
                clip, adjustment, resolved: clip.stack.resolve(atRoot: time), frame: frameSize, over: output, outer: outer
            )
        case .masked(let masked):
            drawMasked(masked, frame: frameSize, over: output, outer: outer)
        case .media, .group, .graphic:
            nil
        }
    }

    /// `finishedPicture`, taken from `pictures` when it was kept there, and
    /// kept there when `keeping` says to.
    private func keptOrFinished(
        _ clip: DrawClip,
        at time: CMTime,
        frame frameSize: CGSize,
        over output: CIImage,
        replacing whole: CIImage,
        outer: OuterPlacement,
        trail: TrackCopy? = nil
    ) -> CIImage? {
        func drawn() -> CIImage? { finishedPicture(clip, at: time, frame: frameSize, over: output, replacing: whole, outer: outer, trail: trail) }
        guard let pictures, let recipe = recipe(for: clip, at: time, frame: frameSize, outer: outer, trail: trail) else { return drawn() }
        if let kept = pictures.picture(for: recipe) { return kept }
        guard let picture = drawn() else { return nil }
        let keeps: Bool
        switch keeping {
        case .all:
            keeps = true
        case .steady:
            keeps = pictures.drawnAgain(recipe) || Self.keepsForTrails(clip, at: time, frameTime: frameTime, trail: trail)
        case .trails:
            keeps = Self.keepsForTrails(clip, at: time, frameTime: frameTime, trail: trail)
        }
        guard keeps else { return picture }
        return pictures.keep(picture, for: recipe, within: canvasRect(of: frameSize)) ?? picture
    }

    /// Whether this is the picture of a clip with trails at the frame being
    /// drawn, which its copies in later frames are.
    private static func keepsForTrails(_ clip: DrawClip, at time: CMTime, frameTime: CMTime, trail: TrackCopy?) -> Bool {
        guard trail == nil, time == frameTime, case .media(let media) = clip.content else { return false }
        return !media.trails.isEmpty
    }

    /// Everything that decides the clip's finished picture at root time
    /// `time` (see `finishedPicture`); nil when more decides it, or when it
    /// is cheap enough to draw that keeping it gains nothing:
    ///
    /// - A nested timeline, an adjustment layer, or a clip taking another
    ///   picture (an input, other moments of its footage, a motion field).
    /// - One blending with what is below it, or whose transition shows
    ///   what is below through it, which change with the layers under it.
    /// - One whose stack only moves it, with no frame blend or echo.
    private func recipe(
        for clip: DrawClip, at time: CMTime, frame frameSize: CGSize, outer: OuterPlacement, trail: TrackCopy?
    ) -> ClipPictureCache.Recipe? {
        guard clip.inputs.isEmpty else { return nil }
        let media: MediaDraw?
        switch clip.content {
        case .media(let drawn):
            guard drawn.moments.isEmpty, drawn.ahead == nil else { return nil }
            media = drawn
        case .graphic:
            media = nil
        case .group, .adjustment, .masked:
            return nil
        }
        let resolved = clip.stack.resolve(atRoot: time)
        for step in resolved.steps {
            switch step {
            case .blend(_, _, let against) where against == nil:
                return nil
            case .subjectMask:
                // Its matte may be made while the clip is kept.
                return nil
            case .combinedMask(let mask) where mask.readsOtherPictures:
                return nil
            case .look(let look):
                if let package = look.kind.definition.package,
                   package.pictures.contains(where: { $0.source != .against }) { return nil }
            default:
                break
            }
        }
        if let reveal = resolved.transition?.lumaReveal, !reveal.keysIncoming { return nil }
        // A trail copy is the footage alone, without the frame blend or echo.
        let mixes = trail == nil && media.map { $0.still == nil && ($0.nextFrame != nil || !$0.echoes.isEmpty) } == true
        guard resolved.changesPixels || mixes || resolved.transition?.lumaReveal != nil else { return nil }

        var footage: CMTime?
        if let media, media.still == nil {
            let at = trail.map { clip.stack.moment($0.delay, before: frameTime) } ?? frameTime
            footage = clip.stack.sourceTime(atLocal: clip.stack.localTime(atRoot: at))
        }
        return ClipPictureCache.Recipe(
            clipID: clip.stack.clipID, owner: clip.owner, layerID: clip.layerID,
            url: media?.url ?? URL(fileURLWithPath: "/"), still: media?.still.map(ObjectIdentifier.init),
            base: media?.base ?? .identity, footage: footage,
            blendMoment: mixes && media?.nextFrame != nil ? time : nil,
            nextFrame: mixes ? media?.nextFrame : nil, echoes: mixes ? media?.echoes ?? [] : [],
            opticalFlow: media?.opticalFlow ?? false,
            resolved: resolved,
            outerMatrix: outer.matrix, outerOpacity: outer.opacity, passesThrough: outer.passesThrough,
            frameSize: frameSize, scale: scale, canvasMargin: canvasMargin, colorSpace: clip.stack.colorSpace,
            playing: isPlaying, fullQuality: options == nil
        )
    }

    /// The clip as it finishes, at root time `time`: its picture put into the
    /// frame, run through its stack and its transitions, before it is drawn
    /// over what is below. With `trail` the footage is that copy's. `whole`
    /// is `output`, or at a joined cut that with the clip it joins over it.
    private func finishedPicture(
        _ clip: DrawClip,
        at time: CMTime,
        frame frameSize: CGSize,
        over output: CIImage,
        replacing whole: CIImage,
        outer: OuterPlacement,
        trail: TrackCopy? = nil
    ) -> CIImage? {
        let resolved = clip.stack.resolve(atRoot: time)
        let transition = resolved.transition
        // From the frame's pixels (origin top left) to output pixels.
        let toOutput = Self.flip(height: frameSize.height).concatenating(CGAffineTransform(scaleX: scale.width, y: scale.height))
        /// A transform of the frame's pixels as one of output pixels.
        func inOutput(_ matrix: CGAffineTransform) -> CGAffineTransform {
            toOutput.inverted().concatenating(matrix).concatenating(toOutput)
        }

        // What places the clip's own frame in the one it is drawn into (a
        // pass-through or pushed nested timeline) is applied to the picture
        // first, and each move after it is turned to work in the placed
        // frame. That is the same picture as applying it last, and it means
        // blending and grading work at the size the picture ends up. A
        // placement that can't be undone is applied last.
        let start = outer.matrix.isInvertibleMatrix ? outer.matrix : .identity
        let startInverse = start.inverted()
        func placed(_ matrix: CGAffineTransform) -> CGAffineTransform {
            start == .identity ? matrix : startInverse.concatenating(matrix).concatenating(start)
        }

        // The stack, which a nested timeline's leading move is taken out of
        // when it is pushed into the layers inside.
        var steps = resolved.steps
        var opacity = 1.0
        // Whether the transition's move is already part of the matrix pushed
        // into a nested timeline's layers.
        var transitionPushed = false

        // The picture, put into the frame.
        var picture: CIImage
        switch clip.content {
        case .adjustment, .masked:
            return nil
        case .graphic:
            // Transparency, for the stack's shapes to draw on.
            picture = .empty()
        case .media(let media):
            guard let image = sourcePicture(of: media, clip: clip, at: time, trail: trail) else { return nil }
            picture = placedInOutput(
                carried(image, base: media.base, start: start, frame: frameSize, through: steps, inOutput: inOutput),
                by: Self.flip(height: image.extent.height).concatenating(media.base).concatenating(start).concatenating(toOutput),
                frame: frameSize
            )
        case .group(let group) where group.isPattern:
            guard let drawn = patternPicture(of: group, in: clip.stack, resolved, at: time, frame: frameSize, start: start) else { return nil }
            picture = drawn.picture
            opacity = drawn.opacity
            steps.removeFirst(drawn.stepsTaken)
            transitionPushed = drawn.tookTransition
        case .group(let group):
            if group.passThrough {
                // The nested layers go straight into this timeline, each
                // placed as the group is. Only what works layer by layer
                // applies: wipes and the film dissolve need one picture.
                let combined = Self.placement(of: group, in: clip, at: time, outer: outer, fading: true)
                return at(time).draw(group.children, frame: frameSize, over: output, outer: combined)
            }
            if group.pushesTransforms, resolved.placement.matrix.isInvertibleMatrix {
                // The nested layers are drawn at the size they end up, with
                // the group's move applied to each of them over
                // transparency, rather than drawn at the nested frame's size
                // and enlarged. That is the same picture where every step
                // inside is per pixel, and keeps detail a smaller nested
                // frame would lose. Opacity stays on the whole.
                var geometry = group.toOuter
                if case .place(let matrix, let factor)? = steps.first {
                    geometry = geometry.concatenating(matrix)
                    opacity *= factor
                    steps.removeFirst()
                }
                if steps.isEmpty, let transition {
                    geometry = geometry.concatenating(transition.transform)
                    transitionPushed = true
                }
                geometry = geometry.concatenating(start)
                let layers = at(time).draw(group.children, frame: frameSize, over: .empty(), outer: OuterPlacement(matrix: geometry, opacity: 1))
                picture = Self.limited(layers, toNestedFrame: group.frameSize, through: geometry.concatenating(toOutput))
            } else {
                let nestedBounds = CGRect(x: 0, y: 0, width: group.frameSize.width * scale.width, height: group.frameSize.height * scale.height)
                let nested = at(time).draw(group.children, frame: group.frameSize, over: .empty(), outer: .identity).cropped(to: nestedBounds)
                let toFrame = CGAffineTransform(scaleX: 1 / scale.width, y: 1 / scale.height)
                    .concatenating(Self.flip(height: group.frameSize.height))
                    .concatenating(group.toOuter)
                picture = nested.transformed(by: toFrame.concatenating(start).concatenating(toOutput))
            }
        }

        // The steps above a look drawn from other moments (Feedback,
        // Slit-Scan, Flow Smear), from a copy of the footage at `moment`:
        // the stack resolved then, up to that look. A shape clip's are its
        // shapes then; a still's, its picture. Nested timelines have none.
        func stepsAbove(_ effectID: UUID, at moment: CMTime, copy: TrackCopy?) -> CIImage? {
            var image: CIImage
            switch clip.content {
            case .graphic:
                image = .empty()
            case .media(let media):
                guard media.still != nil || copy != nil, let raw = sourcePicture(of: media, clip: clip, at: moment, trail: copy) else { return nil }
                image = placedInOutput(
                    raw, by: Self.flip(height: raw.extent.height).concatenating(media.base).concatenating(start).concatenating(toOutput),
                    frame: frameSize
                )
            case .group, .adjustment, .masked:
                return nil
            }
            let above = clip.stack.resolve(atRoot: moment).steps.prefix { step in
                if case .look(let look) = step, look.effectID == effectID { return false }
                return true
            }
            var fade = 1.0
            var drawn = runStack(
                Array(above), on: image, at: moment, opacity: &fade, backdrop: output, clip: clip, frame: frameSize,
                start: start, inOutput: inOutput, placed: placed
            )
            if fade != 1 {
                drawn = drawn.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(fade))])
            }
            return drawn
        }
        // The copy of the footage `delay` earlier, within half a frame.
        func momentCopy(_ delay: CMTime) -> TrackCopy? {
            guard case .media(let media) = clip.content, media.still == nil else { return nil }
            let tolerance = max(clip.stack.frameDuration.seconds / 2, 0.001)
            let nearest = media.moments.min { abs($0.delay.seconds - delay.seconds) < abs($1.delay.seconds - delay.seconds) }
            return nearest.flatMap { abs($0.delay.seconds - delay.seconds) <= tolerance ? $0 : nil }
        }

        // The stack. Opacity waits until something needs the picture's own
        // alpha, so consecutive moves stay one transform.
        picture = runStack(
            steps, on: picture, at: time, opacity: &opacity, backdrop: output, clip: clip, frame: frameSize,
            start: start, inOutput: inOutput, placed: placed,
            earlier: { delay, effectID in
                let copy = momentCopy(delay)
                if case .media(let media) = clip.content, media.still == nil, copy == nil { return nil }
                return stepsAbove(effectID, at: clip.stack.moment(delay, before: time), copy: copy)
            },
            ahead: { effectID in
                guard case .media(let media) = clip.content, let copy = media.ahead else { return nil }
                return stepsAbove(effectID, at: time, copy: copy)
            }
        )
        func settleOpacity() {
            guard opacity != 1 else { return }
            picture = picture.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(opacity))])
            opacity = 1
        }

        // Then the transitions, then, for a placement that couldn't be
        // applied first, the placement.
        if let transition {
            if !transitionPushed { picture = picture.transformed(by: inOutput(placed(transition.transform))) }
            opacity *= transition.opacity
        }
        if start == .identity, outer.matrix != .identity { picture = picture.transformed(by: inOutput(outer.matrix)) }
        opacity *= outer.opacity

        if let visible = transition?.visibleRect { picture = picture.cropped(to: outputRect(visible, frame: frameSize, outer: outer)) }
        settleOpacity()
        if let reveal = transition?.lumaReveal {
            // On the way in the clip is the following picture; on the way
            // out it is what's underneath, and the clip stays where that
            // hasn't come through yet.
            var mask = LayeredCompositor.revealMask(of: reveal.keysIncoming ? picture : whole, reveal)
            if !reveal.keysIncoming { mask = mask.applyingFilter("CIColorInvert") }
            picture = picture.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: CIImage.empty(),
                kCIInputMaskImageKey: mask,
            ])
        }
        return picture
    }

    // These are functions of their own to keep their values out of
    // `finishedPicture`'s part of the stack, which is taken again for every
    // timeline nested in another (`NestingLimit`).

    /// A pattern, with what of its clip's stack joined its geometry: its
    /// moves do, so that it is drawn once, at the size and angle it ends up.
    @inline(never)
    private func patternPicture(
        of group: GroupDraw, in stack: ClipStack, _ resolved: ResolvedClip, at time: CMTime, frame: CGSize, start: CGAffineTransform
    ) -> (picture: CIImage, opacity: Double, stepsTaken: Int, tookTransition: Bool)? {
        guard let pattern = group.pattern?.drawn(atRoot: time, in: stack, sizing: { followedCell($0, group, at: time) }) else { return nil }
        var group = group
        if pattern.follows != nil { group.children = group.children.map { $0.joined(to: pattern.cell) } }
        var moves = CGAffineTransform.identity, opacity = 1.0, taken = 0
        if case .place(let matrix, let factor)? = resolved.steps.first {
            (moves, opacity, taken) = (matrix, factor, 1)
        }
        let transition = taken == resolved.steps.count ? resolved.transition : nil
        if let transition { moves = moves.concatenating(transition.transform) }
        guard let drawn = patternPicture(group, pattern, at: time, frame: frame, movedBy: moves.concatenating(start)) else { return nil }
        return (drawn, opacity, taken, transition != nil)
    }

    /// `image` going on past the cell a pattern's art is drawn for, where
    /// the stack's moves leave its sides on it.
    @inline(never)
    private func carried(
        _ image: CIImage, base: CGAffineTransform, start: CGAffineTransform, frame: CGSize, through steps: [ResolvedStep],
        inOutput: (CGAffineTransform) -> CGAffineTransform
    ) -> CIImage {
        guard let carry = carry(through: steps, inOutput: inOutput) else { return image }
        let place = Self.flip(height: image.extent.height).concatenating(base).concatenating(start)
            .concatenating(Self.flip(height: frame.height)).concatenating(CGAffineTransform(scaleX: scale.width, y: scale.height))
        return carry.carried(image, placedBy: place)
    }

    /// `carry` for a clip whose stack is `steps`.
    private func carry(through steps: [ResolvedStep], inOutput: (CGAffineTransform) -> CGAffineTransform) -> PatternCarry? {
        guard var carry else { return nil }
        for case .place(let matrix, _) in steps { carry.moves = carry.moves.concatenating(inOutput(matrix)) }
        return carry
    }

    /// A decoded frame as the compositor reads it, its values unmanaged, in
    /// the colors of the timeline it is drawn in (`space`): converted from
    /// its source's (`MediaTrackInfo.colors`), not from the frame's own
    /// tags, which are its timeline's (F153, F157, `declareFootage`).
    static func picture(of buffer: CVPixelBuffer, from colors: SourceColors?, in space: ProjectColorSpace) -> CIImage {
        ColorConform.conform(CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()]), from: colors, to: space)
    }

    /// A source's picture put into the output by `matrix`. A small one in a
    /// large frame is drawn there first: where Core Image draws a frame in
    /// tiles (`FrameContext`), it drew a source 640 pixels wide or less
    /// with parts of it repeated and others missing, in exports too, and
    /// never one 720 wide (F195 in docs/code-review-notes.md). Frames up
    /// to 2,560 wide weren't seen drawn so.
    private func placedInOutput(_ image: CIImage, by matrix: CGAffineTransform, frame frameSize: CGSize) -> CIImage {
        let placed = image.transformed(by: matrix)
        let output = max(frameSize.width * scale.width, frameSize.height * scale.height)
        guard output >= 2560, max(image.extent.width, image.extent.height) < 1280 else { return placed }
        return DrawnPicture.drawn(placed, within: canvasRect(of: frameSize)) ?? placed
    }

    /// A media clip's picture at root time `time`, before anything is done
    /// to it: the frame it is at, mixed with the next by how far between
    /// the two the moment falls (Blend), with earlier frames layered under
    /// it (Echo). With `trail`, that copy's footage as it is.
    func sourcePicture(of media: MediaDraw, clip: DrawClip, at time: CMTime, trail: TrackCopy?) -> CIImage? {
        func frame(_ trackID: CMPersistentTrackID) -> CIImage? {
            source(trackID).map { Self.picture(of: $0, from: media.colors, in: clip.stack.colorSpace) }
        }
        /// The two frames' pixels, which a kept flow field must have been
        /// measured from.
        func fingerprint(_ first: CMPersistentTrackID, _ second: CMPersistentTrackID) -> FlowFieldCache.Fingerprint? {
            guard let a = source(first), let b = source(second) else { return nil }
            return FlowFieldCache.Fingerprint(a, b)
        }
        func scaled(_ image: CIImage, by strength: Double) -> CIImage {
            guard strength < 1 else { return image }
            return image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(strength))])
        }
        // A still is the same picture at every moment, and has no other
        // frames to mix in.
        if let still = media.still { return still.image }
        guard var image = frame(trail?.trackID ?? media.trackID) else { return nil }
        if trail != nil { return image }

        if let next = media.nextFrame, media.frameDuration.seconds > 0, let later = frame(next.trackID) {
            // How far past the frame the moment is in the file.
            let local = clip.stack.localTime(atRoot: time)
            let position = media.fileSeconds(at: clip.stack.sourceTime(atLocal: local)) / media.frameDuration.seconds
            let fraction = position - (position + 1e-6).rounded(.down)
            // The next frame's start in the file, against the trim's end there.
            let nextStart = ((position + 1e-6).rounded(.down) + 1) * media.frameDuration.seconds
            let withinTrim = media.trimEnd.map { nextStart < $0.seconds + media.alignmentOffset.seconds - 1e-6 } ?? true
            if fraction > 0.01, withinTrim {
                // Optical Flow moves the frames along the motion between
                // them. It costs too much to do while the viewer plays or
                // is drawing for display; renders and export do (they draw
                // without options). Where it can't be done, it fades.
                let pair = FlowFieldCache.Pair(
                    url: media.url, frame: Int64((position + 1e-6).rounded(.down)), frameSeconds: media.frameDuration.seconds,
                    alignmentSeconds: media.alignmentOffset.seconds, nextDelaySeconds: next.delay.seconds,
                    width: image.extent.width, height: image.extent.height
                )
                if media.opticalFlow, options == nil,
                   let moved = OpticalFlow.between(
                       image, later, fraction: fraction, flows: flows, pair: pair,
                       fingerprint: flows == nil ? nil : fingerprint(media.trackID, next.trackID)
                   ) {
                    image = moved
                } else {
                    image = scaled(later, by: fraction).composited(over: image)
                }
            }
        }
        var under: CIImage?
        for echo in media.echoes.reversed() {
            guard let earlier = frame(echo.trackID) else { continue }
            let faded = scaled(earlier, by: echo.strength)
            under = under.map { faded.composited(over: $0) } ?? faded
        }
        if let under { image = image.composited(over: under) }
        return image
    }

    /// An adjustment clip: its stack is run on the layers it reaches drawn
    /// together over what is below them (`output`), and the result is mixed
    /// into what is below by how much the reached layers cover:
    ///
    /// 1. Below: `output`, the layers under the reach.
    /// 2. With: the reached layers drawn over it, as usual.
    /// 3. Adjusted: the stack run on With. A Blending step's backdrop is With.
    /// 4. Coverage: the alpha of the reached layers alone over transparency;
    ///    the whole frame when it reaches every layer below.
    /// 5. Result: Below mixed toward Adjusted by Coverage.
    ///
    /// A lower adjustment it reaches holds the layers it reaches in turn,
    /// some of them past this one's reach. Those are drawn, through that
    /// adjustment, into Below rather than With's share, and Coverage is
    /// only the layers this one reaches, as that adjustment draws them
    /// (`DrawClip.limited`), so it stops at its own layer (F168).
    ///
    /// Inside a pass-through nested timeline it reaches no further than that
    /// timeline's own layers, so only they are adjusted, and drawn over
    /// `output` as they are.
    ///
    /// What it draws, `AdjustmentDraw.drawn` lists, for the limits to count.
    private func drawAdjustment(
        _ clip: DrawClip,
        _ adjustment: AdjustmentDraw,
        resolved: ResolvedClip,
        frame frameSize: CGSize,
        over output: CIImage,
        outer: OuterPlacement
    ) -> CIImage {
        let passes = outer.passesThrough
        let transition = resolved.transition
        guard !resolved.steps.isEmpty || transition != nil else {
            return draw(adjustment.reached, frame: frameSize, over: output, outer: outer)
        }
        let toOutput = Self.flip(height: frameSize.height).concatenating(CGAffineTransform(scaleX: scale.width, y: scale.height))
        func inOutput(_ matrix: CGAffineTransform) -> CGAffineTransform {
            toOutput.inverted().concatenating(matrix).concatenating(toOutput)
        }
        let start = outer.matrix.isInvertibleMatrix ? outer.matrix : .identity
        let startInverse = start.inverted()
        func placed(_ matrix: CGAffineTransform) -> CGAffineTransform {
            start == .identity ? matrix : startInverse.concatenating(matrix).concatenating(start)
        }

        let with = draw(adjustment.reached, frame: frameSize, over: passes ? .empty() : output, outer: outer)
        var opacity = 1.0
        var adjusted = runStack(
            resolved.steps, on: with, at: time, opacity: &opacity, backdrop: with, clip: clip, frame: frameSize,
            start: start, inOutput: inOutput, placed: placed
        )
        if let transition {
            adjusted = adjusted.transformed(by: inOutput(placed(transition.transform)))
            opacity *= transition.opacity
        }
        opacity *= outer.opacity

        let bounds = CGRect(x: 0, y: 0, width: frameSize.width * scale.width, height: frameSize.height * scale.height)
        if passes {
            if opacity != 1 {
                adjusted = adjusted.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(opacity))])
            }
            return adjusted.composited(over: output)
        }
        // Below, with whatever a lower adjustment holds past the reach.
        var below = output
        var reachedAlone = adjustment.reached
        // Over nothing, With is already the reached layers alone. Drawn
        // again, adjustments under adjustments drew what is below them
        // twice as often each: a 1080p frame under ten took 7 GB (F125).
        var alone = output.extent.isEmpty ? with : nil
        if !adjustment.reachesAll {
            let inReach = { (layer: UUID) in adjustment.reachedLayerIDs.contains(layer) }
            let past = DrawClip.limited(adjustment.reached, to: { !inReach($0) })
            if !past.isEmpty {
                below = draw(past, frame: frameSize, over: output, outer: outer)
                reachedAlone = DrawClip.limited(adjustment.reached, to: inReach)
                alone = nil
            }
        }
        var coverage = adjustment.reachesAll
            ? CIImage(color: .white).cropped(to: bounds)
            : alone ?? draw(reachedAlone, frame: frameSize, over: .empty(), outer: outer)
        if var visible = transition?.visibleRect {
            visible = visible.applying(outer.matrix)
            coverage = coverage.cropped(to: CGRect(
                x: visible.minX * scale.width, y: (frameSize.height - visible.maxY) * scale.height,
                width: visible.width * scale.width, height: visible.height * scale.height
            ))
        }
        if opacity != 1 {
            coverage = coverage.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(opacity))])
        }
        return adjusted.applyingFilter("CIBlendWithAlphaMask", parameters: [
            kCIInputBackgroundImageKey: below,
            kCIInputMaskImageKey: coverage,
        ]).cropped(to: bounds.union(output.extent.isInfinite ? bounds : output.extent))
    }

    /// A masked layer over `output`: its clips drawn as if there were no
    /// mask, then mixed with what was below by the mask, the finished
    /// picture of its layer drawn alone over nothing. So a Blending step,
    /// an adjustment and a transition drawn from two pictures read what is
    /// below as they do unmasked.
    private func drawMasked(_ masked: MaskedDraw, frame frameSize: CGSize, over output: CIImage, outer: OuterPlacement) -> CIImage {
        let below = masked.under.isEmpty ? output : draw(masked.under, frame: frameSize, over: output, outer: outer)
        let with = draw(masked.clips, frame: frameSize, over: output, outer: outer)
        // The mask is placed as the layer is, but a nested timeline's
        // opacity is the layer's already.
        let placement = OuterPlacement(matrix: outer.matrix)
        let key = MaskPictures.Key(mask: masked.maskID, time: time, matrix: outer.matrix)
        let mask = maskPictures.picture(for: key) {
            let drawn = draw(masked.mask, frame: frameSize, over: .empty(), outer: placement)
            return masked.isShared ? drawn.insertingIntermediate() : drawn
        }
        let canvas = canvasRect(of: frameSize)
        // Under a see-through frame `with` reaches past `below`, and the
        // filter ends where its image does.
        return with.composited(over: CIImage(color: .clear).cropped(to: canvas)).cropped(to: canvas)
            .applyingFilter("CIBlendWithAlphaMask", parameters: [
                kCIInputBackgroundImageKey: below,
                kCIInputMaskImageKey: coverage(of: mask, mode: masked.mode, amount: 1, over: canvas),
            ])
    }

    /// The steps of a clip's stack run on `picture`, in output pixels.
    /// Opacity the steps ask for is left in `opacity` for the caller.
    ///
    /// Shapes stay outlines while only moves follow them: each move is
    /// applied to their outlines as well as to the picture, and they are
    /// drawn, over the picture, when a step needs pixels or the stack ends.
    /// So a shape scaled up is drawn at the size it ends up, not enlarged.
    /// Their edges are kept after they are drawn, for a Stroke step to
    /// follow, until a Matte or Blending step changes what they cover.
    func runStack(
        _ steps: [ResolvedStep],
        on initial: CIImage,
        at time: CMTime,
        opacity: inout Double,
        backdrop: CIImage,
        clip: DrawClip,
        frame frameSize: CGSize,
        start: CGAffineTransform,
        inOutput: (CGAffineTransform) -> CGAffineTransform,
        placed: (CGAffineTransform) -> CGAffineTransform,
        earlier: ((CMTime, UUID) -> CIImage?)? = nil,
        ahead: ((UUID) -> CIImage?)? = nil,
        keeping marked: [UUID: CIImage] = [:]
    ) -> CIImage {
        var picture = initial
        var kept = marked
        // Shapes not yet drawn, over the picture, bottom first.
        var shapes: [ShapeRendering.Paint] = []
        // The edges of the shapes drawn so far, strokes included; kept only
        // when a Stroke step follows them, since working one out can take
        // a union of many areas (a drawing's, text's).
        var edges: [ShapeRendering.Edge] = []
        let keepsEdges = steps.contains { if case .outlineStroke = $0 { true } else { false } }
        // The outline of the last shape drawn, other than text, for text on
        // a path to follow where the moves since have put it.
        var pathOutline: ShapeRendering.Edge?
        // The moves so far, in output pixels, which a subject's matte takes
        // as the footage does.
        var moved = CGAffineTransform.identity
        // From the frame's pixels to output pixels, where the clip's own
        // frame is placed: where a shape added now is drawn from.
        let frameToOutput = start
            .concatenating(Self.flip(height: frameSize.height))
            .concatenating(CGAffineTransform(scaleX: scale.width, y: scale.height))
        func settleOpacity() {
            guard opacity != 1 else { return }
            picture = picture.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(opacity))])
            for index in shapes.indices { shapes[index].alpha *= opacity }
            opacity = 1
        }
        func drawShapes() {
            guard !shapes.isEmpty else { return }
            if carry != nil, let carry = carry(through: steps, inOutput: inOutput) {
                shapes = shapes.map { carry.carried($0, after: moved) }
            }
            if let drawn = ShapeRendering.draw(shapes, within: canvasRect(of: frameSize)) {
                picture = drawn.composited(over: picture)
            }
            shapes = []
        }
        for step in steps {
            switch step {
            case .place(let matrix, let factor):
                let move = inOutput(placed(matrix))
                picture = picture.transformed(by: move)
                for index in shapes.indices { shapes[index].transform = shapes[index].transform.concatenating(move) }
                for index in edges.indices { edges[index].transform = edges[index].transform.concatenating(move) }
                if let outline = pathOutline { pathOutline?.transform = outline.transform.concatenating(move) }
                moved = moved.concatenating(move)
                opacity *= factor
            case .shape(let folded):
                // Over the picture as the steps above left it, opacity and
                // all; the steps below act on both.
                settleOpacity()
                let shape = ShapeRendering.following(folded, outline: pathOutline, current: frameToOutput)
                if case .text = shape.outline {} else {
                    pathOutline = ShapeRendering.Edge(area: shape.path, transform: frameToOutput)
                }
                for paint in shape.paints {
                    shapes.append(ShapeRendering.Paint(area: paint.area, color: paint.color, gradient: paint.gradient, transform: frameToOutput))
                }
                if keepsEdges { edges.append(ShapeRendering.Edge(area: shape.edge, transform: frameToOutput)) }
            case .waveform(let folded):
                // Drawn as a shape is, over the picture as the steps above
                // left it; its marks are edges for a Stroke below.
                settleOpacity()
                let wave = ShapeRendering.following(folded, outline: pathOutline, current: frameToOutput)
                let paints = WaveformDrawing.paints(wave, sound: clip.stack.sounds[wave.effectID], frame: CGRect(origin: .zero, size: frameSize))
                for paint in paints {
                    shapes.append(ShapeRendering.Paint(area: paint.area, color: paint.color, gradient: paint.gradient, transform: frameToOutput))
                    edges.append(ShapeRendering.Edge(area: paint.area, transform: frameToOutput))
                }
            case .outlineStroke(let style):
                // Around everything the shapes above drew, strokes and all,
                // where those shapes now are.
                settleOpacity()
                guard let outline = ShapeRendering.union(of: edges, current: frameToOutput) else {
                    // No shapes reach it: round the edge of what the
                    // picture covers, as a mask or a key left it. A
                    // gradient lies over the frame.
                    drawShapes()
                    let frame = CGRect(origin: .zero, size: frameSize)
                    let gradient = style.gradient?.placed(item: frame, frame: frame)
                    let toFrame = frameToOutput.inverted()
                    picture = AlphaStroke.stroke(picture, style, scale: scale.width, canvas: canvasRect(of: frameSize)) { region in
                        let area = CGPath(rect: region.applying(toFrame), transform: nil)
                        return ShapeRendering.draw(
                            [ShapeRendering.Paint(area: area, color: style.color, gradient: gradient, transform: frameToOutput)], within: region
                        )
                    }
                    continue
                }
                let area = style.area(around: outline)
                // A gradient lies over what it outlines, or the frame.
                let gradient = style.gradient?.placed(item: outline.boundingBoxOfPath, frame: CGRect(origin: .zero, size: frameSize))
                shapes.append(ShapeRendering.Paint(area: area, color: style.color, gradient: gradient, transform: frameToOutput))
                edges.append(ShapeRendering.Edge(area: area, transform: frameToOutput))
            case .mark(let id):
                settleOpacity()
                drawShapes()
                kept[id] = picture
            case .color(let ops):
                drawShapes()
                // Grading doesn't depend on where a pixel is, so it doesn't
                // wait for the opacity either.
                let canvas = canvasRect(of: frameSize)
                if let graded = ColorProcessor.grade(picture, ops, in: clip.stack.colorSpace, over: picture.extent.intersection(canvas)) {
                    picture = graded
                }
            case .look(let look):
                // The opacity above is settled first: even a look that works
                // pixel by pixel needn't scale with alpha (Alpha Tools sets
                // it, Strobe and Light Leak add light where there is none),
                // and a package's kernel can't be told apart (F169). Shapes
                // above it are drawn first, to be part of the picture it
                // changes.
                let canvas = canvasRect(of: frameSize)
                let frame = CGRect(x: 0, y: 0, width: frameSize.width * scale.width, height: frameSize.height * scale.height)
                settleOpacity()
                drawShapes()
                // A key changes what the shapes cover: a Stroke below
                // follows the alpha it leaves.
                if look.kind.endsShapeOutlines { edges = [] }
                // A package's other pictures: its input, and the picture
                // before the step Against names. One not set is transparent;
                // one set but not to be had (a missing file, a step not above
                // this one) leaves the picture as it is.
                let package = look.kind.definition.package
                var pictures: [String: CIImage] = [:], flags: [String: Double] = [:], unavailable = false
                for wanted in package?.pictures ?? [] {
                    switch wanted.source {
                    case .input:
                        guard let input = clip.inputs[look.effectID] else {
                            flags["hasInput"] = 0
                            continue
                        }
                        guard let image = matteImage(input, frame: frameSize, start: start, space: clip.stack.colorSpace) else { unavailable = true; break }
                        pictures[wanted.id] = image
                        flags["hasInput"] = 1
                    case .against:
                        guard let against = look.against else {
                            flags["hasAgainst"] = 0
                            continue
                        }
                        guard let earlier = kept[against] else { unavailable = true; break }
                        pictures[wanted.id] = earlier
                        flags["hasAgainst"] = 1
                    case .moment, .curve:
                        // Fetched for each pass as it is drawn; a curve's
                        // table made from the step's own numbers.
                        break
                    case .motion:
                        // To the frame ahead in the footage, as the morph
                        // measures it; not while playing, as it is costly.
                        guard !isPlaying, let later = ahead?(look.effectID),
                              let field = BlockMatchFlow.field(from: picture, to: later, progress: 0, in: frame.integral, reach: 1.0 / 6)
                        else {
                            flags["hasMotion"] = 0
                            continue
                        }
                        pictures[wanted.id] = field
                        flags["hasMotion"] = 1
                    }
                }
                let flagValues = PictureFlags(
                    hasInput: flags["hasInput"] == 1, hasAgainst: flags["hasAgainst"] == 1, hasMotion: flags["hasMotion"] == 1
                )
                if unavailable || package?.drawsWhen.map({ $0.number(flagValues) == 0 }) == true { continue }
                // Other moments, from the steps above at other times; those
                // drawn again from a copy can't reach further back.
                let moments = PackageLookRenderer.Moments(
                    earlier: { delay in earlier?(delay, look.effectID) },
                    frameDuration: clip.stack.frameDuration > .zero ? clip.stack.frameDuration : CMTime(value: 1, timescale: 24),
                    isPlaying: isPlaying
                )
                picture = LookRenderer.apply(
                    look, to: picture, over: picture.extent.intersection(canvas), canvas: canvas, frame: frame, scale: scale.width,
                    space: clip.stack.colorSpace, pictures: pictures, flags: flags, moments: moments
                )
            case .matte(let effectID, let mode, let amount):
                settleOpacity()
                drawShapes()
                edges = []
                guard let input = clip.inputs[effectID], let matte = matteImage(input, frame: frameSize, start: start, space: clip.stack.colorSpace) else { continue }
                picture = cut(picture, by: matte, mode: mode, amount: amount, frame: frameSize)
            case .pathMask(let mask):
                // Needs pixels: shapes above it are drawn first, then cut.
                settleOpacity()
                drawShapes()
                edges = []
                picture = cut(picture, by: mask, frameToOutput: frameToOutput, frame: frameSize)
            case .subjectMask(let mask):
                settleOpacity()
                drawShapes()
                edges = []
                // Until its matte is made, nothing is cut.
                guard let matte = subjectMatte(mask, of: clip, at: time, frame: frameSize, frameToOutput: frameToOutput, moved: moved, inOutput: inOutput, placed: placed)
                else { continue }
                switch mask.view {
                case .result:
                    picture = cut(picture, by: matte, mode: mask.keepsOutside ? .invertedLuma : .luma, amount: mask.amount, frame: frameSize)
                case .matte, .overlay:
                    picture = showing(matte, keepsOutside: mask.keepsOutside, view: mask.view, over: picture, frame: frameSize)
                }
            case .combinedMask(let mask):
                settleOpacity()
                drawShapes()
                edges = []
                let canvas = canvasRect(of: frameSize)
                // Keys see the picture whole: what another part would cut
                // of it is no matter to them.
                let opaque = picture.composited(over: CIImage(color: .clear).cropped(to: canvas)).cropped(to: canvas)
                    .applyingFilter("CIColorMatrix", parameters: [
                        "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                    ]).cropped(to: canvas)
                func coverage(of step: ResolvedStep) -> CIImage? {
                    switch step {
                    case .subjectMask(let subject):
                        guard let matte = subjectMatte(
                            subject, of: clip, at: time, frame: frameSize, frameToOutput: frameToOutput, moved: moved, inOutput: inOutput, placed: placed
                        ) else { return nil }
                        let cut = cut(opaque, by: matte, mode: subject.keepsOutside ? .invertedLuma : .luma, amount: 1, frame: frameSize)
                        return MaskCoverage.alpha(of: cut, over: canvas)
                    case .matte(let effectID, _, _):
                        guard let input = clip.inputs[effectID], matteImage(input, frame: frameSize, start: start, space: clip.stack.colorSpace) != nil
                        else { return nil }
                    case .look(let look) where look.kind.definition.package?.pictures.contains(where: { $0.source == .input }) == true:
                        guard let input = clip.inputs[look.effectID],
                              matteImage(input, frame: frameSize, start: start, space: clip.stack.colorSpace) != nil
                        else { return nil }
                    default:
                        break
                    }
                    var whole = 1.0
                    let cut = runStack(
                        [step], on: opaque, at: time, opacity: &whole, backdrop: .empty(), clip: clip, frame: frameSize, start: start,
                        inOutput: inOutput, placed: placed
                    )
                    return MaskCoverage.alpha(of: cut, over: canvas)
                }
                guard var matte = MaskCoverage.combined(mask.parts, over: canvas, of: coverage) else { continue }
                matte = grown(matte, by: mask.expand, feathered: mask.feather, over: canvas)
                if mask.view == .result {
                    picture = cut(picture, by: matte, mode: mask.keepsOutside ? .invertedLuma : .luma, amount: mask.amount, frame: frameSize)
                } else {
                    picture = showing(matte, keepsOutside: mask.keepsOutside, view: mask.view, over: picture, frame: frameSize)
                }
            case .blend(let mode, let amount, let against):
                settleOpacity()
                drawShapes()
                edges = []
                let other: CIImage
                if let against {
                    guard let earlier = kept[against] else { continue }
                    other = earlier
                } else {
                    other = backdrop
                }
                let canvas = canvasRect(of: frameSize)
                var region = picture.extent.intersection(canvas)
                if against != nil { region = region.union(other.extent.intersection(canvas)) }
                if let blended = BlendProcessor.blend(
                    picture, with: other, mode: mode, amount: amount, keepsBackdrop: against != nil, over: region
                ) {
                    picture = blended
                }
            }
        }
        drawShapes()
        return picture
    }

    /// An effect's input as a picture in the clip's frame, in output pixels:
    /// fitted into the frame and left there, whatever later steps do.
    private func matteImage(_ input: InputDraw, frame frameSize: CGSize, start: CGAffineTransform, space: ProjectColorSpace) -> CIImage? {
        let toOutput = Self.flip(height: frameSize.height).concatenating(CGAffineTransform(scaleX: scale.width, y: scale.height))
        switch input {
        case .track(let copy, let base):
            guard let buffer = source(copy.trackID) else { return nil }
            let image = Self.picture(of: buffer, from: copy.colors, in: space)
            return placedInOutput(
                image, by: Self.flip(height: image.extent.height).concatenating(base).concatenating(start).concatenating(toOutput),
                frame: frameSize
            )
        case .group(let group):
            let bounds = CGRect(x: 0, y: 0, width: group.frameSize.width * scale.width, height: group.frameSize.height * scale.height)
            let nested = draw(group.children, frame: group.frameSize, over: .empty(), outer: .identity).cropped(to: bounds)
            let toFrame = CGAffineTransform(scaleX: 1 / scale.width, y: 1 / scale.height)
                .concatenating(Self.flip(height: group.frameSize.height))
                .concatenating(group.toOuter)
            return nested.transformed(by: toFrame.concatenating(start).concatenating(toOutput))
        }
    }

    /// `picture` cut to a Path Mask: its area filled white with Core
    /// Graphics at the size it ends up (`ShapeRendering.draw`), softened
    /// across its feather by a Gaussian blur, whose ramp is centered on
    /// the edge, then cut as a Matte's alpha cuts.
    private func cut(_ picture: CIImage, by mask: PathMaskStep, frameToOutput: CGAffineTransform, frame frameSize: CGSize) -> CIImage {
        let canvas = canvasRect(of: frameSize)
        let paint = ShapeRendering.Paint(area: mask.area, color: [1, 1, 1, 1], transform: frameToOutput)
        var matte = ShapeRendering.draw([paint], within: canvas) ?? CIImage.empty()
        if mask.feather > 0 {
            // A blurred hard edge is half covered at the edge; across
            // ±2σ it goes from nearly all to nearly nothing.
            let sigma = mask.feather * Double(scale.width) / 4
            matte = matte.composited(over: CIImage(color: .clear).cropped(to: canvas))
                .applyingGaussianBlur(sigma: sigma)
                .cropped(to: canvas)
        }
        return cut(picture, by: matte, mode: mask.keepsOutside ? .invertedAlpha : .alpha, amount: mask.amount, frame: frameSize)
    }

    /// The matte a Subject Mask cuts with at `time`, in output pixels: the
    /// subject of the footage `clip` follows, placed as that footage is,
    /// grown or shrunk and feathered. Nil until it is made.
    private func subjectMatte(
        _ mask: SubjectMaskStep, of clip: DrawClip, at time: CMTime, frame frameSize: CGSize, frameToOutput: CGAffineTransform, moved: CGAffineTransform,
        inOutput: (CGAffineTransform) -> CGAffineTransform, placed: (CGAffineTransform) -> CGAffineTransform
    ) -> CIImage? {
        guard let followed = SubjectMaskFollowing.followed(by: clip, at: time, follows: mask.follows),
              let picture = SubjectMaskStore.shared.matte(of: followed.url, frame: followed.frame)
        else { return nil }
        // The footage's own moves, when it is another clip's, reached by
        // an adjustment: the adjustment's own are in `moved`, and both
        // share the placement of the timeline they are in.
        var footageMoves = CGAffineTransform.identity
        if case .adjustment = clip.content {
            for case .place(let matrix, _) in followed.clip.stack.resolve(atRoot: time).steps {
                footageMoves = footageMoves.concatenating(inOutput(placed(matrix)))
            }
        }
        var matte = CIImage(cgImage: picture, options: [.colorSpace: NSNull()]).transformed(
            by: Self.flip(height: CGFloat(picture.height))
                .concatenating(followed.base)
                .concatenating(frameToOutput)
                .concatenating(footageMoves)
                .concatenating(moved)
        )
        if let adds = mask.adds {
            // What its path encloses is the subject too, where the path is
            // at the effect's place, as a Path Mask's.
            let frame = canvasRect(of: frameSize)
            let paint = ShapeRendering.Paint(area: adds.area, color: [1, 1, 1, 1], transform: frameToOutput)
            if let drawn = ShapeRendering.draw([paint], within: frame) {
                let black = CIImage(color: .black).cropped(to: frame.union(matte.extent))
                matte = drawn.composited(over: black)
                    .applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: matte.composited(over: black)])
            }
        }
        return grown(matte, by: mask.expand, feathered: mask.feather, over: canvasRect(of: frameSize).union(matte.extent))
    }

    /// `matte`, white on black, grown by `expand` of the frame's pixels
    /// (shrunk when negative) and softened across `feather`.
    private func grown(_ matte: CIImage, by expand: Double, feathered feather: Double, over canvas: CGRect) -> CIImage {
        var matte = matte
        let grow = expand * Double(scale.width)
        if abs(grow) >= 0.5 {
            matte = matte.composited(over: CIImage(color: .black).cropped(to: canvas.insetBy(dx: -abs(grow) - 2, dy: -abs(grow) - 2)))
                .applyingFilter(grow > 0 ? "CIMorphologyMaximum" : "CIMorphologyMinimum", parameters: [kCIInputRadiusKey: abs(grow)])
                .cropped(to: matte.extent.insetBy(dx: -max(grow, 0), dy: -max(grow, 0)))
        }
        if feather > 0 {
            // As Path Mask's: half covered at the edge.
            matte = matte.clampedToExtent().applyingGaussianBlur(sigma: feather * Double(scale.width) / 4).cropped(to: matte.extent)
        }
        return matte
    }

    /// A Subject or Combined Mask's matte to judge it by: white where it keeps, black
    /// where it cuts, over the whole frame; or `picture` uncut, tinted
    /// red where it would be cut.
    private func showing(_ matte: CIImage, keepsOutside: Bool, view: SubjectMaskView, over picture: CIImage, frame frameSize: CGSize) -> CIImage {
        let canvas = canvasRect(of: frameSize)
        var kept = matte.composited(over: CIImage(color: .black).cropped(to: canvas)).cropped(to: canvas)
        if keepsOutside { kept = kept.applyingFilter("CIColorInvert") }
        guard view == .overlay else { return kept }
        let tint = CIImage(color: CIColor(red: 1, green: 0.15, blue: 0.1, alpha: 0.55)).cropped(to: canvas)
        let where_ = kept.applyingFilter("CIColorInvert")
        let tinted = tint.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: where_,
        ])
        return tinted.composited(over: picture)
    }

    /// `picture` shown only where `matte` says: its alpha or its brightness,
    /// inverted for the inverted modes, and mixed in by `amount`.
    private func cut(_ picture: CIImage, by matte: CIImage, mode: MatteMode, amount: Double, frame frameSize: CGSize) -> CIImage {
        let canvas = canvasRect(of: frameSize)
        return picture.applyingFilter("CIBlendWithAlphaMask", parameters: [
            kCIInputBackgroundImageKey: CIImage.empty(),
            kCIInputMaskImageKey: coverage(of: matte, mode: mode, amount: amount, over: canvas),
        ])
    }

    /// How much of a picture `matte` keeps across `canvas`, as alpha:
    /// `amount` of what it covers, or of its brightness over black.
    func coverage(of matte: CIImage, mode: MatteMode, amount: Double, over canvas: CGRect) -> CIImage {
        // Outside the matte's own picture it is empty.
        var mask = matte.composited(over: CIImage(color: .clear).cropped(to: canvas)).cropped(to: canvas)
        let weight = CGFloat(amount) * (mode.isInverted ? -1 : 1)
        let bias = mode.isInverted ? 1 : 1 - CGFloat(amount)
        let alphaVector: CIVector
        if mode.usesLuma {
            // Brightness is what is left of the picture over black.
            mask = mask.composited(over: CIImage(color: .black).cropped(to: canvas))
            alphaVector = CIVector(x: 0.2126 * weight, y: 0.7152 * weight, z: 0.0722 * weight, w: 0)
        } else {
            alphaVector = CIVector(x: 0, y: 0, z: 0, w: weight)
        }
        return mask.applyingFilter("CIColorMatrix", parameters: [
            "inputAVector": alphaVector,
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: bias),
        ])
    }

    /// The frame and the margin round it that pictures are kept in, in
    /// output pixels.
    func canvasRect(of frameSize: CGSize) -> CGRect {
        if let canvasLimit { return canvasLimit }
        return CGRect(x: 0, y: 0, width: frameSize.width * scale.width, height: frameSize.height * scale.height)
            .insetBy(dx: -frameSize.width * scale.width * canvasMargin, dy: -frameSize.height * scale.height * canvasMargin)
    }

    /// `image` kept to the nested timeline's frame (`nested`, in its own
    /// pixels from the top left) as it lies after `matrix`, which takes
    /// those pixels to output pixels: cropped when the frame stays upright,
    /// masked when it is turned.
    static func limited(_ image: CIImage, toNestedFrame nested: CGSize, through matrix: CGAffineTransform) -> CIImage {
        let frame = CGRect(origin: .zero, size: nested)
        if abs(matrix.b) < 1e-6, abs(matrix.c) < 1e-6 {
            return image.cropped(to: frame.applying(matrix))
        }
        let mask = CIImage(color: .white).cropped(to: frame).transformed(by: matrix)
        return image.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: mask])
    }

    /// Flips between top-left and bottom-left origins in a frame
    /// `height` high.
    static func flip(height: CGFloat) -> CGAffineTransform {
        CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: height)
    }
}

private extension CGAffineTransform {
    var isInvertibleMatrix: Bool { abs(a * d - b * c) > 1e-9 }
}

/// The viewer's compositor for SDR timelines. Frames are decoded into 8-bit
/// BGRA, half the size of half floats and with no conversion to float, so
/// each frame costs less memory traffic; SDR pictures have no more
/// precision to keep. Export and HDR timelines use `LayeredCompositor`.
final class SDRLayeredCompositor: LayeredCompositor, @unchecked Sendable {
    override class var pixelFormat: OSType { kCVPixelFormatType_32BGRA }
}

extension ProjectColorSpace {
    /// The color tags of a frame in this space.
    var tags: (primaries: CFString, transfer: CFString, matrix: CFString) {
        switch self {
        case .rec709:
            (kCVImageBufferColorPrimaries_ITU_R_709_2, kCVImageBufferTransferFunction_ITU_R_709_2, kCVImageBufferYCbCrMatrix_ITU_R_709_2)
        case .rec2020PQ:
            (kCVImageBufferColorPrimaries_ITU_R_2020, kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ, kCVImageBufferYCbCrMatrix_ITU_R_2020)
        case .rec2020HLG:
            (kCVImageBufferColorPrimaries_ITU_R_2020, kCVImageBufferTransferFunction_ITU_R_2100_HLG, kCVImageBufferYCbCrMatrix_ITU_R_2020)
        }
    }

    /// Tags a rendered frame so the player and the exporter read its colors
    /// as the timeline's.
    func attach(to buffer: CVPixelBuffer) {
        let (primaries, transfer, matrix) = tags
        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, primaries, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, transfer, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, matrix, .shouldPropagate)
    }
}
