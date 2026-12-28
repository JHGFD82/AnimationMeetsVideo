import AVFoundation
import CoreMedia

/// A composition plus the video-compositing instructions needed to stack
/// its layers — shared by both the live preview player and file export, so
/// what you see while editing is exactly what gets rendered out.
/// Not mutated once built, so it can be handed to a background render.
struct ComposedTimeline: @unchecked Sendable {
    var composition: AVMutableComposition
    var videoComposition: AVVideoComposition?
    /// The timeline split where what is drawn changes, in order.
    var segments: [RenderSegment] = []
    /// Keys of the segments drawn from the render cache.
    var cachedKeys: Set<String> = []
    /// Each audio track, with the layers whose volumes it plays through.
    var audioTracks: [ComposedAudioTrack] = []
    /// When `cachedKeys` isn't empty, the video composition drawing every
    /// stretch from its clips instead of its render.
    var unrenderedVideoComposition: AVVideoComposition?
    /// The ProRes copies it was built to read, in the viewer's builds
    /// (`ViewerPipeline`): footage none of them holds is drawn from its
    /// original.
    var viewerCopies: ViewerCopyIndex?
    /// The files whose picture it reads some of from the file itself, no
    /// ProRes copy holding it. ProRes files are among them.
    var originalsRead: Set<URL> = []
    /// The largest scale its frames fit in memory at, for the viewer to
    /// draw no larger (`FrameMemory`): 1 but for extreme projects. The
    /// second is `unrenderedVideoComposition`'s.
    var largestScale = 1.0
    var largestUnrenderedScale = 1.0

    /// A mix that plays each audio track at its layers' volumes, read from
    /// `curves` as it plays, and measures the result into `meter`: through
    /// audio taps, for playback and the scrubbers. Exports mix without
    /// them (`TapFreeMix`).
    func audioMix(curves: MixCurves, meter: MixLevelMeter? = nil) -> AVAudioMix? {
        audioTracks.isEmpty ? nil : AudioLevelTap.audioMix(for: audioTracks, curves: curves, meter: meter)
    }

    /// Whether the composition has a video track to draw. A timeline of
    /// sound alone has none, and asking `AVAssetImageGenerator` for a frame
    /// of it raises an Objective-C exception that ends the app, so every
    /// frame request checks this first.
    var hasPictures: Bool { !composition.tracks(withMediaType: .video).isEmpty }

    /// The same timeline with every stretch keeping the frame `capture` is
    /// armed for (see `SourceCapture`), for the viewer to draw it again
    /// with new values. Both video compositions are copied; this one is
    /// left as it is.
    func capturing(into capture: SourceCapture) -> ComposedTimeline {
        changingInstructions { $0.drawing($0.clips, capture: capture) }
    }

    /// The same timeline drawn as a viewer asks for it by `options`: one
    /// built without any is drawn at full quality, as export draws it.
    func viewed(with options: DrawingOptions, meter: RenderMeter) -> ComposedTimeline {
        changingInstructions { $0.viewed(with: options, meter: meter) }
    }

    private func changingInstructions(_ change: (LayeredInstruction) -> LayeredInstruction) -> ComposedTimeline {
        func copy(_ videoComposition: AVVideoComposition?) -> AVVideoComposition? {
            videoComposition?.changing { configuration in
                configuration.instructions = configuration.instructions.map { instruction in
                    (instruction as? LayeredInstruction).map { change($0) } ?? instruction
                }
            }
        }
        var result = self
        result.videoComposition = copy(videoComposition)
        result.unrenderedVideoComposition = copy(unrenderedVideoComposition)
        return result
    }

    /// The same timeline drawing every stretch from its clips, none from
    /// its renders.
    func withoutRenders() -> ComposedTimeline {
        guard !cachedKeys.isEmpty, let unrenderedVideoComposition else { return self }
        var result = self
        result.videoComposition = unrenderedVideoComposition
        result.unrenderedVideoComposition = nil
        result.largestScale = largestUnrenderedScale
        result.cachedKeys = []
        return result
    }

    /// The pixel format the viewer's compositor draws this timeline in:
    /// 8-bit for SDR timelines that don't dither (`SDRLayeredCompositor`),
    /// half floats otherwise. The viewer's video output asks for the same, so the
    /// frames it hands over are the compositor's own, unconverted, and the
    /// same as a frame drawn again from them (`FrameRedrawer`).
    var viewerPixelFormat: OSType {
        (videoComposition?.customVideoCompositorClass as? LayeredCompositor.Type)?.pixelFormat ?? kCVPixelFormatType_32BGRA
    }

    /// The video composition drawn at `scale` of the timeline's frame size,
    /// for the viewer. Only one built for preview can be drawn smaller: its
    /// instructions keep the frame size and scale into whatever size the
    /// player asks for. Never larger than its frames fit in memory at.
    func videoComposition(scaledBy scale: Double, withoutRenders: Bool = false) -> AVVideoComposition? {
        guard hasPictures else { return nil }
        let drawsClips = withoutRenders && unrenderedVideoComposition != nil
        let scale = min(scale, drawsClips ? largestUnrenderedScale : largestScale)
        let videoComposition = drawsClips ? unrenderedVideoComposition : videoComposition
        guard let videoComposition, scale != 1 else { return videoComposition }
        return videoComposition.changing { configuration in
            configuration.renderSize = Self.reducedSize(configuration.renderSize, scale: scale)
        }
    }

    /// A frame `size` big drawn at `scale`: even sizes, which every pixel
    /// format accepts. Each side is rounded on its own, so the picture can
    /// be up to a pixel off the frame's shape each way; the compositor
    /// stretches the whole frame into it all the same, and the viewer
    /// stretches it back (`ViewerDisplay.gravity`).
    static func reducedSize(_ size: CGSize, scale: Double) -> CGSize {
        func even(_ value: CGFloat) -> CGFloat { max(2, (value * scale / 2).rounded() * 2) }
        return CGSize(width: even(size.width), height: even(size.height))
    }
}

/// One audio track of a composition and how it is mixed.
struct ComposedAudioTrack {
    var track: AVAssetTrack
    /// The volumes, pans, fades and sound effects it plays through,
    /// innermost first.
    var stages: [MixStage]
    /// How retimed sound is played, if it is.
    var pitch: AVAudioTimePitchAlgorithm?
    /// How much earlier than it is heard its sound is placed, in seconds:
    /// the delay of the sound effects it plays through, which put it back.
    var latency: Double = 0
    /// Where its sound ends, if it is retimed: what follows isn't its
    /// sound, but its time-pitch stage ringing on or what drains it
    /// (`RetimedSoundFlush`), and is silenced.
    var soundEnd: CMTime?
    /// Whether the track goes on past its sound, to drain that stage.
    var isDrained = false
    /// The sound it is inserted from, each source once: what a read that
    /// would end inside its sped-up sound drains the stage with
    /// (`MixReading`, F145).
    var sources: [SoundSource] = []
}

/// A source track sound is inserted from, with its asset, held so the
/// track can be inserted from again: a track whose asset is gone can't be.
struct SoundSource {
    var asset: AVURLAsset
    var track: AVAssetTrack

    /// Whether `segment` plays from this source.
    func plays(_ segment: AVCompositionTrackSegment) -> Bool {
        segment.sourceTrackID == track.trackID && segment.sourceURL?.standardizedFileURL == asset.url.standardizedFileURL
    }
}
