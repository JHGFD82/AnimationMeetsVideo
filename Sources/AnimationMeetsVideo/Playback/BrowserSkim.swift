import AVFoundation
import CoreMedia
import Observation

/// Skimming a clip in the browser: the viewer shows the clip's frame under
/// the pointer, or at the keyboard's skim position, with a grain of its
/// sound at each frame (`ScrubAudio`, unless Skim Audio is off), and Space
/// plays the clip from there, as J, K and L do either way and faster
/// (`shuttle`). It plays from the clip's file with a player of its own,
/// shown over the viewer's picture, so the timeline's composition is never
/// rebuilt and nothing on the timeline changes. A timeline in the browser
/// is skimmed the same way, from the composition its preview built
/// (`TimelinePreview`), and so is a shape, from its clip alone. A still is
/// shown, with no time to move through. See docs/browser.md, "Skimming".
@MainActor
@Observable
final class BrowserSkim {
    /// What is skimmed: a stretch of an asset's original time, the whole
    /// asset or one of its scenes, or a stretch of a timeline.
    struct Target: Equatable {
        enum Source: Equatable {
            case media(MediaClip)
            case timeline(TimelinePreview, name: String, frameRate: Double)

            static func == (a: Source, b: Source) -> Bool {
                switch (a, b) {
                case (.media(let x), .media(let y)): x == y
                case (.timeline(let x, let xName, let xRate), .timeline(let y, let yName, let yRate)):
                    x === y && xName == yName && xRate == yRate
                default: false
                }
            }
        }

        /// The browser item it is, so its strip can draw the skim line.
        var item: AnyHashable
        var source: Source
        var start: CMTime
        var duration: CMTime
        /// Skimmed and played without the sound around it.
        var isSilent = false

        init(item: AnyHashable, clip: MediaClip, start: CMTime, duration: CMTime) {
            self.init(item: item, source: .media(clip), start: start, duration: duration)
        }

        init(item: AnyHashable, source: Source, start: CMTime, duration: CMTime) {
            self.item = item
            self.source = source
            self.start = start
            self.duration = duration
        }

        var seconds: Double { duration.seconds }

        /// The asset skimmed; nil for a timeline.
        var clip: MediaClip? {
            if case .media(let clip) = source { clip } else { nil }
        }

        /// A picture that is the same all along, which has no time to skim
        /// or play.
        var isStill: Bool { clip?.kind == .image }

        var name: String {
            switch source {
            case .media(let clip): clip.name
            case .timeline(_, let name, _): name
            }
        }

        /// Frames a second, or 0 for sound.
        var frameRate: Double {
            switch source {
            case .media(let clip): clip.frameRate
            case .timeline(_, _, let rate): rate
            }
        }

        var hasPictures: Bool {
            switch source {
            case .media(let clip): clip.kind.hasPictures
            case .timeline: true
            }
        }

        var hasSound: Bool {
            if isSilent || isStill { return false }
            return switch source {
            case .media(let clip): clip.hasAudio || clip.kind == .audio
            case .timeline: true
            }
        }
    }

    private(set) var target: Target?
    /// Where in the target the viewer is, in seconds into it.
    private(set) var seconds: Double = 0
    /// Playing the clip (Space), with its sound; skimming plays grains.
    private(set) var isPlaying = false

    var isActive: Bool { target != nil }

    /// The clip the browser's keys play while it is the active panel and
    /// nothing is skimmed, and where from: the one last clicked or stepped
    /// to (`ClipsTabInteraction.keyboardEntry`). Set by the Assets tab as
    /// it draws, nil without it.
    @ObservationIgnored var keyboardClip: (@MainActor () -> (target: Target, seconds: Double)?)?

    /// Skims the browser's keyboard clip, silently, if nothing is skimmed;
    /// whether something is skimmed now. So J, K, L and Space play the
    /// clip picked in the active browser rather than the timeline.
    @discardableResult
    func skimKeyboardClip() -> Bool {
        if isActive { return true }
        // A still has nothing to play.
        guard let offer = keyboardClip?(), !offer.target.isStill else { return false }
        skim(offer.target, at: offer.seconds, audible: false)
        return isActive
    }

    /// The time shown, in the asset's original time.
    var sourceTime: CMTime {
        CMTimeAdd(target?.start ?? .zero, CMTime(seconds: seconds, preferredTimescale: 600))
    }

    /// The time the viewer says it shows: the asset's original time, or how
    /// far into a timeline or a shape.
    var shownTime: CMTime {
        target?.clip == nil ? CMTime(seconds: seconds, preferredTimescale: 600) : sourceTime
    }

    @ObservationIgnored let player = AVPlayer()
    /// Whether this skimmer is heard, skimming and playing, whatever the
    /// browser's Skimming settings say; nil follows them. The scene
    /// splitter has a sound switch of its own.
    @ObservationIgnored var soundOverride: Bool?
    /// Grains of the skimmed file's sound, read from the file itself.
    @ObservationIgnored let scrubAudio = ScrubAudio()
    @ObservationIgnored private var soundLoad: Task<Void, Never>?
    /// What the player is playing: a file, or a timeline's preview.
    @ObservationIgnored private var itemURL: URL?
    @ObservationIgnored private var itemPreview: TimelinePreview?
    @ObservationIgnored private var previewLoad: Task<Void, Never>?
    /// What a timeline skimmed is drawn by: less while it plays, as in the
    /// editor's viewer. Its own, so it follows no drag in the editor. Not
    /// its preview's, whose filmstrip draws every picture whole.
    @ObservationIgnored private lazy var drawing = DrawingOptions(
        liveValues: LiveValues(), pictures: ClipPictureCache(budget: 128 << 20)
    )
    /// The longest side a timeline is drawn at here, in pixels: about what
    /// the viewer shows. A 4K timeline drew every frame skimmed over whole
    /// (F39 in docs/code-review-notes.md).
    static let longestSide = 1920.0
    @ObservationIgnored private var pendingSeek: Seek?
    /// Seeks roughly while the pointer moves fast, as the timeline's do.
    @ObservationIgnored private var pacing = ScrubPacing()
    /// The last seek asked for may land off the frame skimmed to, until
    /// `landing` has the player go there exactly. Read by tests.
    @ObservationIgnored private(set) var isRough = false
    @ObservationIgnored private var landing: Task<Void, Never>?
    @ObservationIgnored private var isSeeking = false
    /// Which item the seeks are of: goes up as the player is given another,
    /// so one of the last item's, which the player may never call back
    /// about, doesn't hold up this one's.
    @ObservationIgnored private var seekRound = 0
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    /// What plays on after a target, from the same file: see `skim`.
    @ObservationIgnored private var followers: ((Target) -> [Target])?
    /// What comes before a target, in order, which J plays back through.
    @ObservationIgnored private var leaders: ((Target) -> [Target])?
    /// What is being played, in order: the leaders of the target play
    /// started in, it, then its followers.
    @ObservationIgnored private var run: [Target] = []
    /// Playing backward (J).
    @ObservationIgnored private var isBackward = false

    /// Opens the clip's file, through its reference movie for a Matroska
    /// file. The one place skimming opens media.
    nonisolated static func asset(at url: URL) -> AVURLAsset {
        MediaFile.asset(at: url)
    }

    /// Whether a clip can be skimmed: a still, or one with time to move
    /// through.
    static func canSkim(_ clip: MediaClip) -> Bool {
        clip.url != nil && (clip.kind == .image || clip.duration > .zero)
    }

    static func canSkim(_ target: Target) -> Bool {
        switch target.source {
        case .media(let clip): canSkim(clip)
        case .timeline: target.duration > .zero
        }
    }

    /// Shows `target` at `seconds` into it, stopping play, with a grain of
    /// its sound unless `audible` is false. `followers` gives what play goes
    /// on to after a target, later stretches of the same file in order (a
    /// scene's following scenes); it is asked as play starts. Without it,
    /// play stops at the target's end. `leaders` gives what comes before
    /// it the same way, for playing backward.
    func skim(
        _ target: Target, at seconds: Double, audible: Bool = true, followers: ((Target) -> [Target])? = nil,
        leaders: ((Target) -> [Target])? = nil
    ) {
        guard Self.canSkim(target) else { return }
        if target.isStill { return show(still: target) }
        if followers != nil || target != self.target { self.followers = followers }
        if leaders != nil || target != self.target { self.leaders = leaders }
        switch target.source {
        case .media(let clip):
            guard let url = clip.url else { return }
            if url != itemURL {
                itemURL = url
                itemPreview = nil
                previewLoad?.cancel()
                pacing.reset()
                let asset = Self.asset(at: url)
                replaceItem(with: AVPlayerItem(asset: asset))
                loadSound(of: asset, url: url)
            }
        case .timeline(let preview, _, _):
            if preview !== itemPreview { load(preview) }
        }
        if target != self.target {
            self.target = target
            player.currentItem?.forwardPlaybackEndTime = fileTime(target.seconds)
        }
        if isPlaying { stopPlaying() }
        self.seconds = Self.clamped(seconds, to: target)
        chase(fileTime(self.seconds))
        if audible { playGrain() }
    }

    /// Shows a still, which the viewer draws itself: the player is let go of
    /// what it had.
    private func show(still: Target) {
        guard still != target else { return }
        end()
        target = still
    }

    /// Moves the skim position `frames` frames, a frame being the clip's own
    /// (or a 30th of a second for sound).
    func step(frames: Int) {
        guard let target else { return }
        let rate = target.frameRate > 0 ? target.frameRate : 30
        let frame = ((seconds * rate).rounded() + Double(frames)) / rate
        skim(target, at: frame)
    }

    /// Plays the clip from the skim position, with sound, to its end and on
    /// through its followers, which become the target as play reaches them;
    /// or stops it, staying on the frame reached.
    func togglePlay() {
        guard let target, !target.isStill else { return }
        if isPlaying {
            pause()
        } else {
            startPlaying(at: 1)
        }
    }

    /// L plays forward and J backward, as in the timeline
    /// (`PlaybackModel.shuttle`): again while playing that way, twice as
    /// fast, up to eight times; while playing the other way, it turns
    /// around at normal speed. Only as the file allows. Returns whether it
    /// plays, which it can't backward from the start of the file.
    @discardableResult
    func shuttle(forward: Bool) -> Bool {
        guard let target, let item = player.currentItem else { return false }
        let sameWay = isPlaying && player.rate != 0 && (player.rate > 0) == forward
        var speed: Float = sameWay ? min(abs(player.rate) * 2, PlaybackModel.maxShuttleSpeed) : 1
        if forward {
            if speed > 1, !item.canPlayFastForward { speed = 1 }
        } else {
            guard item.canPlayReverse else { return false }
            if speed > 1, !item.canPlayFastReverse { speed = 1 }
            if !isPlaying, seconds <= 0, (leaders?(target) ?? []).isEmpty { return false }
        }
        let rate = forward ? speed : -speed
        if isPlaying {
            isBackward = !forward
            player.rate = rate
        } else {
            startPlaying(at: rate)
        }
        return true
    }

    /// K: stops playing on the frame shown. False when not playing.
    @discardableResult
    func pause() -> Bool {
        guard isPlaying else { return false }
        catchUp()
        stopPlaying()
        chase(fileTime(seconds), exactly: true)
        return true
    }

    /// While playing, brings the target and the skim position up to the
    /// frame on screen now, on its first instant: play is heard of only
    /// every 30th of a second, and lies between frames. What I and O mark.
    func catchUp() {
        // A seek under way has yet to say where the player is.
        guard isPlaying, !isSeeking else { return }
        let now = player.currentTime()
        guard now.isNumeric else { return }
        followPlay(to: now)
        guard let target, target.frameRate > 0 else { return }
        // A twentieth of a frame's slack, for times a file rounds.
        seconds = Self.clamped((seconds * target.frameRate + 0.05).rounded(.down) / target.frameRate, to: target)
    }

    private func startPlaying(at rate: Float) {
        guard let target else { return }
        let backward = rate < 0
        let after = followers?(target) ?? []
        run = (leaders?(target) ?? []) + [target] + after
        // At the end, with nothing after it, play starts again from the start.
        if !backward, after.isEmpty, seconds >= target.seconds - 1e-3 { skim(target, at: 0) }
        landBeforePlaying()
        if let first = run.first, let last = run.last {
            player.currentItem?.forwardPlaybackEndTime = Self.fileTime(last.seconds, in: last)
            player.currentItem?.reversePlaybackEndTime = Self.fileTime(0, in: first)
        }
        isPlaying = true
        drawing.update(isPlaying: true)
        isBackward = backward
        scrubAudio.stop()
        player.isMuted = soundOverride == false || target.isSilent
        player.rate = rate
        let interval = CMTime(value: 1, timescale: 30)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.followPlay(to: time) }
        }
        // The player stops at the clip's end without a last tick of the
        // time observer, so its end is watched for.
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: player.currentItem, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isPlaying, let end = self.isBackward ? self.run.first : self.run.last else { return }
                self.stopPlaying()
                if self.target != end { self.target = end }
                self.seconds = self.isBackward ? 0 : end.seconds
            }
        }
    }

    /// Ends skimming: the viewer shows the timeline again.
    func end() {
        stopPlaying()
        scrubAudio.stop()
        soundLoad?.cancel()
        soundLoad = nil
        previewLoad?.cancel()
        previewLoad = nil
        scrubAudio.setFile(nil, tracks: [])
        target = nil
        followers = nil
        leaders = nil
        run = []
        seconds = 0
        pendingSeek = nil
        landing?.cancel()
        landing = nil
        isRough = false
        pacing.reset()
        itemURL = nil
        itemPreview = nil
        replaceItem(with: nil)
    }

    /// Plays a timeline's composition once its preview has built it, with
    /// its mix, and seeks to where skimming has got to by then. Until it
    /// is built the viewer shows black.
    private func load(_ preview: TimelinePreview) {
        itemURL = nil
        itemPreview = preview
        soundLoad?.cancel()
        previewLoad?.cancel()
        pacing.reset()
        replaceItem(with: nil)
        scrubAudio.setFile(nil, tracks: [])
        previewLoad = Task { [weak self] in
            guard let composed = await preview.composed(), let self, !Task.isCancelled, self.itemPreview === preview else { return }
            let item = AVPlayerItem(asset: composed.composition)
            item.videoComposition = self.drawn(composed, size: preview.frameSize)
            item.audioMix = composed.audioMix(curves: preview.curves)
            self.replaceItem(with: item)
            if let target = self.target {
                item.forwardPlaybackEndTime = self.fileTime(target.seconds)
            }
            self.scrubAudio.setComposition(composed, curves: preview.curves)
            self.chase(self.fileTime(self.seconds), exactly: true)
        }
    }

    /// How a timeline `size` big is drawn here.
    private func drawn(_ composed: ComposedTimeline, size: CGSize) -> AVVideoComposition? {
        composed.viewed(with: drawing, meter: RenderMeter())
            .videoComposition(scaledBy: min(1, Self.longestSide / Double(max(size.width, size.height, 1))))
    }

    // MARK: Playing

    /// Play has reached `time` in the file: the target is the scene there.
    /// Heard on the main thread, so a pause there longer than a short
    /// scene steps over it. Not private so a test can say where play is.
    func followPlay(to time: CMTime) {
        // The last stretch begun: a hair's slack puts a frame on a cut in
        // the scene it starts.
        guard isPlaying, let playing = run.last(where: { Self.fileTime(0, in: $0).seconds <= time.seconds + 1e-4 }) ?? run.first
        else { return }
        if target != playing { target = playing }
        seconds = Self.clamped(time.seconds - Self.fileTime(0, in: playing).seconds, to: playing)
        if player.timeControlStatus == .paused { stopPlaying() }
    }

    private func stopPlaying() {
        player.pause()
        player.isMuted = true
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        isPlaying = false
        drawing.update(isPlaying: false)
    }

    // MARK: Sound

    /// Hands the file's sound tracks to the grains once they are loaded;
    /// until then, and for a file with none, skimming is silent.
    private func loadSound(of asset: AVURLAsset, url: URL) {
        scrubAudio.setFile(nil, tracks: [])
        soundLoad?.cancel()
        soundLoad = Task { [weak self] in
            let tracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
            guard let self, !Task.isCancelled, self.itemURL == url, !tracks.isEmpty else { return }
            self.scrubAudio.setFile(asset, tracks: tracks)
        }
    }

    /// Plays a grain of the clip's sound from the start of the frame
    /// skimmed to, so each frame is heard once however many moves of the
    /// pointer it takes to cross it. Skim Audio is set under Skimming, so
    /// with skimming off a frame clicked or stepped to is silent too.
    private func playGrain() {
        let defaults = UserDefaults.standard
        guard let target, target.hasSound,
              soundOverride ?? (defaults.object(forKey: Preferences.browserSkimming) as? Bool ?? true
                  && defaults.object(forKey: Preferences.browserSkimAudio) as? Bool ?? true)
        else { return }
        let rate = target.frameRate > 0 ? target.frameRate : 30
        // At the target's end, its last frame's sound, as its picture.
        let seconds = fileTime(max(0, min(self.seconds, target.seconds - 0.25 / rate))).seconds
        scrubAudio.play(at: (seconds * rate + 1e-6).rounded(.down) / rate, deviceUID: AudioDevices.playbackUID)
    }

    // MARK: Seeking

    /// Seeks to the frame that starts at `time`, one seek at a time: moves that arrive while one
    /// is under way wait, and only the newest of them is sought next, so the
    /// picture keeps up with the pointer instead of falling behind it.
    ///
    /// It seeks a quarter of a frame into the frame. Frame times at 23.976
    /// frames a second fall between the 600ths these are counted in, and
    /// some files round their own; a seek a hair early shows the frame
    /// before, so O would have kept the frame seen.
    ///
    /// At the target's end, where the skim position can be so a range can
    /// reach it, it shows the target's last frame: the frame that starts
    /// there is the next scene's.
    ///
    /// While the pointer moves fast the seeks may land a little off, on a
    /// frame that is quicker to get to, unless `exactly`; once it rests,
    /// the player goes to the frame itself (`ScrubPacing`; docs/rendering.md,
    /// "Rough, then exact").
    private func chase(_ time: CMTime, exactly: Bool = false) {
        player.isMuted = true
        landing?.cancel()
        landing = nil
        let rate = target?.frameRate ?? 0
        var seek = Seek(time: time)
        if let target, rate > 0 {
            let quarter = CMTime(seconds: 0.25 / rate, preferredTimescale: 90_000)
            let last = CMTimeSubtract(Self.fileTime(target.seconds, in: target), quarter)
            seek.time = CMTimeMaximum(Self.fileTime(0, in: target), CMTimeMinimum(CMTimeAdd(time, quarter), last))
        }
        let off = exactly ? 0 : pacing.tolerance(forMoveTo: time.seconds, at: ProcessInfo.processInfo.systemUptime)
        if let target, off > 0 {
            seek = seek.landing(within: off, from: Self.fileTime(0, in: target), to: Self.fileTime(target.seconds, in: target), frameRate: rate)
        }
        pendingSeek = seek
        isRough = !seek.isExact
        if isRough {
            landing = Task { [weak self] in
                try? await Task.sleep(for: ScrubPacing.rest)
                guard !Task.isCancelled, let self, !self.isPlaying else { return }
                self.chase(self.fileTime(self.seconds), exactly: true)
            }
        }
        if !isSeeking { seekNext() }
    }

    /// Play starts on the frame skimmed to, not where a rough seek of the
    /// moves before it landed.
    private func landBeforePlaying() {
        guard isRough else { return }
        chase(fileTime(seconds), exactly: true)
        // At once, in place of a rough one still under way.
        if pendingSeek != nil { seekNext() }
    }

    /// Gives the player `item`, with no seek under way: skimming one clip
    /// after another, a seek the last item never answered would have left
    /// every clip after it on its first frame.
    private func replaceItem(with item: AVPlayerItem?) {
        seekRound += 1
        isSeeking = false
        player.replaceCurrentItem(with: item)
    }

    private func seekNext() {
        guard let seek = pendingSeek else {
            isSeeking = false
            return
        }
        // With nothing in the player yet (a timeline still being built)
        // there is nothing to seek, and `load` does once there is.
        guard player.currentItem != nil else {
            isSeeking = false
            return
        }
        pendingSeek = nil
        isSeeking = true
        let round = seekRound
        player.seek(to: seek.time, toleranceBefore: seek.before, toleranceAfter: seek.after) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.seekRound == round else { return }
                self.seekNext()
            }
        }
    }

    /// A seek, and how far off it may land.
    struct Seek: Equatable {
        var time: CMTime
        var before = CMTime.zero
        var after = CMTime.zero

        var isExact: Bool { before == .zero && after == .zero }

        /// The seek landing up to `seconds` off, but on a frame of the
        /// stretch from `start` to `end`: past either is another scene,
        /// which would flash by.
        func landing(within seconds: Double, from start: CMTime, to end: CMTime, frameRate: Double) -> Seek {
            // A quarter of a frame into the first frame, as seeks aim.
            let frame = frameRate > 0 ? 1 / frameRate : 0
            func room(_ room: Double) -> CMTime {
                CMTime(seconds: max(0, min(seconds, room)), preferredTimescale: 90_000)
            }
            return Seek(
                time: time, before: room((time - start).seconds - frame / 4), after: room((end - time).seconds - frame)
            )
        }
    }

    // MARK: Times

    /// Where `seconds` into the target is in the file, or in a timeline's
    /// composition, whose time is the timeline's.
    private func fileTime(_ seconds: Double) -> CMTime {
        target.map { Self.fileTime(seconds, in: $0) } ?? .zero
    }

    private static func fileTime(_ seconds: Double, in target: Target) -> CMTime {
        let source = CMTimeAdd(target.start, CMTime(seconds: seconds, preferredTimescale: 600))
        return target.clip?.fileTime(forSourceTime: source) ?? source
    }

    static func clamped(_ seconds: Double, to target: Target) -> Double {
        seconds.clamped(between: 0, and: max(target.seconds, 0))
    }
}
