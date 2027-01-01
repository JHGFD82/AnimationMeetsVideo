import AppKit
import AVFoundation
import CoreMedia
import Observation
import os
import SwiftUI

/// Shared player so the main viewer and a synced external window stay
/// perfectly in sync — both observe the same model.
@MainActor
@Observable
final class PlaybackModel {
    /// The player that plays now. Another takes its place at a playing
    /// loop's turn (`LoopTurner`), so what watches it follows it over
    /// (`follow`, `playerChanged`), and nothing keeps hold of it.
    private(set) var player: AVPlayer
    /// Told when `player` is another one, with the one before.
    @ObservationIgnored var playerChanged: (_ from: AVPlayer) -> Void = { _ in }
    /// Blips on the timeline's beat markers during playback.
    let beatClicks: BeatClickPlayer
    /// The loop region of the timeline shown, and the turn back at its end.
    let loop: PlaybackLoop
    /// Takes the loop's turns without a pause, where it can.
    @ObservationIgnored let turner: LoopTurner
    private(set) var currentTime: CMTime = .zero
    private(set) var isPlaying = false
    /// Where the pointer skims the timeline while paused: the viewer (and
    /// the scrub sound) are there, and the playhead stays at `currentTime`.
    /// Nil when the timeline isn't skimmed. See docs/audio.md, "Scrubbing".
    private(set) var skimTime: CMTime?
    /// What a designer holds the playhead to, or nil for the whole
    /// timeline.
    @ObservationIgnored private(set) var hold: PlayheadHold?
    /// How many times the player's item was swapped for a new build while
    /// playing, after its seek and play. The playhead that follows the
    /// player binds as the item is replaced, before the seek, and binds
    /// again when this changes.
    private(set) var itemSwaps = 0
    /// How many times the player jumped in time while playing (a loop's
    /// turn back), after its seek. A playhead bound to the item kept
    /// running on as if no seek had happened, as after a swap, so it
    /// binds again when this changes too.
    private(set) var playingJumps = 0
    /// What a playhead following the player (`PlayheadRail.Following`)
    /// binds again on: an item swapped in or a jump, while playing.
    var followGeneration: Int { itemSwaps &+ playingJumps }
    /// The structure (`StructureKey`) of the project the player's item was
    /// built from, and whether any of it plays from a render. An edit that
    /// leaves the key the same is drawn by the item as it is, with the
    /// edit's values (`showValues`); a render, which holds the values it
    /// was made with, gives way to the clips it was made from.
    @ObservationIgnored private(set) var playedKey: StructureKey?
    @ObservationIgnored private(set) var playedUsesRenders = false
    /// The size the viewer is asked to draw at.
    var quality: PreviewQuality {
        didSet {
            UserDefaults.standard.set(quality.rawValue, forKey: Self.qualityKey)
            applyLevel()
        }
    }
    /// Whether the viewer draws motion blur at all. Off, frames are drawn
    /// without it, paused or playing; export and renders never are.
    var motionBlurInPreview: Bool {
        didSet {
            UserDefaults.standard.set(motionBlurInPreview, forKey: Self.motionBlurKey)
            drawingOptions.update(motionBlurInPreview: motionBlurInPreview)
        }
    }
    /// What the compositor is asked while it plays (see `DrawingOptions`).
    let drawingOptions = DrawingOptions(liveValues: LiveValues())
    /// The size it is drawing at now, which Auto changes while playing.
    private(set) var level: PreviewLevel = .full
    /// The largest scale the timeline's frames fit in memory at
    /// (`FrameMemory`), which the viewer draws no larger than; 1 but for
    /// extreme projects.
    private(set) var memoryScale = 1.0
    /// Hears from the compositor how long each frame took.
    let meter = RenderMeter()
    /// The layers' volumes, which the player's audio taps read as they
    /// play; the editor replaces them as volumes are edited.
    let mixCurves = MixCurves()
    /// How loud the mix is, measured by the same taps, for the meter.
    let mixMeter = MixLevelMeter()
    /// Plays the mix under the playhead as it is moved while paused.
    let scrubAudio = ScrubAudio()
    /// Plays the mix at the Tape Scrubber's speed while its window is open.
    let tapeScrub = TapeScrub()
    /// True while the tape scrubber moves the playhead, which the
    /// timeline's parked playhead then follows.
    private(set) var isTapeScrubbing = false
    @ObservationIgnored private var tapeFollower: Task<Void, Never>?
    @ObservationIgnored private var isHoldingTape = false
    /// The device the sound plays out of, as last routed.
    @ObservationIgnored private var outputUID: String?
    /// The viewer's picture, its one painter (see `ViewerDisplay`).
    let display = ViewerDisplay()
    /// The project's values, which the compositor draws every frame with,
    /// paused or playing (see `LiveValues`); this player's own, so another
    /// window's player can follow another project.
    var liveValues: LiveValues { drawingOptions.liveValues }
    /// What the paused frame was drawn from, for drawing it again with new
    /// values, or at full size while Auto plays smaller.
    @ObservationIgnored let capture = SourceCapture()
    @ObservationIgnored private let redrawer = FrameRedrawer()
    /// Bumped whenever a frame being drawn again stops being wanted (a
    /// seek, play, a new item), so it isn't shown when it is done.
    @ObservationIgnored private var redrawToken = 0
    /// The first frame of an item swapped in while playing fades in.
    @ObservationIgnored private var fadesNextFrame = false
    /// Whether the viewer is black in place of the picture: while a pattern
    /// opens in its designer, until its own picture is ready, rather than
    /// the last frame of the timeline before.
    var isBlackedOut = false

    /// Set while an item is swapped in while playing, which pauses the
    /// player for a moment that isn't a pause.
    @ObservationIgnored private var isSwapping = false

    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var itemObservation: NSKeyValueObservation?
    @ObservationIgnored private var itemStatusObservation: NSKeyValueObservation?
    @ObservationIgnored private var governor = PreviewGovernor()
    /// The current item's composition at full size; each level is drawn
    /// from a scaled copy of it.
    @ObservationIgnored private var composed: ComposedTimeline?
    @ObservationIgnored private var frameRate: Double = 0
    @ObservationIgnored private var sampling: Task<Void, Never>?
    /// Draws the paused playhead's neighborhood ahead of playback.
    @ObservationIgnored private let prerenderer = PlayheadPrerenderer()
    /// The frames around where the playhead last rested, which fast
    /// scrubbing shows without seeking (`ScrubCache`).
    @ObservationIgnored let scrubCache = ScrubCache()
    /// Whether the picture is a frame of the scrub cache, the player
    /// elsewhere until it lands exactly: its frames don't replace it.
    @ObservationIgnored private var showsKept = false
    /// The last paused picture shown as sharp as it gets, and its moment:
    /// over a freeze frame every other moment's is the same
    /// (`LayeredInstruction.showsOnePicture`), and it is shown for them.
    /// Let go of whenever what the timeline shows may have changed.
    @ObservationIgnored private var sharp: ViewerFrame?
    /// The move sought exactly though the moves go fast, over a still.
    /// Moves after it to the same picture seek nothing.
    @ObservationIgnored private var stillSought: CMTime?
    /// Whether the player is on its way to a moment of the picture already
    /// on screen, whose own frame needn't be shown.
    @ObservationIgnored private var landsOnSharp = false
    @ObservationIgnored private var preferencesTask: Task<Void, Never>?
    @ObservationIgnored private var deviceObservation: DeviceListObservation?

    private static let qualityKey = Preferences.previewQuality
    private static let motionBlurKey = Preferences.motionBlurInPreview

    /// `level` is the size Auto starts at, for tests of a smaller one.
    init(level: PreviewLevel = .full) {
        self.level = level
        governor = PreviewGovernor(level: level)
        let player = AVPlayer()
        // Media is local, so there's no network to wait on: play starts at
        // once from what `prerollIfPaused` has already decoded, instead of
        // waiting for the player to judge its buffer full enough.
        player.automaticallyWaitsToMinimizeStalling = false
        self.player = player
        quality = UserDefaults.standard.string(forKey: Self.qualityKey).flatMap(PreviewQuality.init(rawValue:)) ?? .auto
        let blur = UserDefaults.standard.object(forKey: Self.motionBlurKey) as? Bool ?? true
        motionBlurInPreview = blur
        drawingOptions.update(motionBlurInPreview: blur)
        beatClicks = BeatClickPlayer(player: player)
        loop = PlaybackLoop(player: player)
        turner = LoopTurner(player: player)
        loop.jump = { [weak self] time in self?.jump(to: time) }
        loop.stretchChanged = { [turner] range in turner.loop(over: range) }
        loop.turnsItself = { [turner] in turner.takesTurn() }
        turner.makeItem = { [weak self] in self?.makeTurnItem() }
        turner.failed = { [weak loop] in loop?.turnBack() }
        turner.turned = { [weak self] player in self?.loopTurned(to: player) }
        turner.armedChanged = { [beatClicks] range in beatClicks.turn = range }
        redrawer.onFrame = { [weak self] buffer, token in self?.receiveRedrawn(buffer, token: token) }
        display.onOutputFrame = { [weak self] buffer, time in self?.receiveOutputFrame(buffer, at: time) }
        follow(player)
        // The Settings window writes the same defaults; follow it.
        preferencesTask = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: UserDefaults.didChangeNotification) {
                guard let self else { return }
                self.readPreferences()
            }
        }
        // A chosen device plugged in or out moves the sound to it or back
        // to the system's default.
        routeSound()
        deviceObservation = AudioDevices.observe { [weak self] in self?.routeSound() }
    }

    /// Watches `player`'s time, status and item.
    private func follow(_ player: AVPlayer) {
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 30),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                // A seek is a jump of time too: while the player is off
                // showing a skim, or near the playhead after a rough seek,
                // its time isn't the playhead's.
                guard let self, self.isPlaying || (!self.playerIsSkimmed && !self.playerIsRough) else { return }
                // Nor is a new item's while it goes in: its clock says 0
                // until it is ready.
                guard !self.isSwapping else { return }
                // Stopping is told here too, at the player's own time,
                // after the playhead has gone to the start of that frame.
                if !self.isPlaying, !self.isTapeScrubbing, self.isInPlayheadsFrame(time) { return }
                if self.isPlaying, self.stopAtHold() { return }
                // Stopped, and on the way to where the playhead already is: the
                // tick of stopping put it back where the player still was.
                if self.isSeeking, self.player.rate == 0, !self.isTapeScrubbing { return }
                self.currentTime = time
            }
        }
        // The state as it is when this runs, not when it was observed: a
        // swap while playing pauses for a moment, which is over by then.
        statusObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in
                guard let self else { return }
                self.playStateChanged(self.player.timeControlStatus != .paused)
            }
        }
        // Each new item is prerolled once it can be, and shown.
        itemObservation = player.observe(\.currentItem, options: [.initial, .new]) { [weak self] player, _ in
            let item = player.currentItem
            Task { @MainActor in
                // First, so a loop's turn misses no refresh of the screen.
                self?.display.follow(item)
                self?.turner.itemChanged()
                self?.watchStatus(of: item)
            }
        }
    }

    /// Sends the sound and the beat tick to the devices chosen in Settings.
    /// Setting only what differs keeps playback from stopping to reroute
    /// on every unrelated change.
    private func routeSound() {
        let playback = AudioDevices.playbackUID
        outputUID = playback
        if player.audioOutputDeviceUniqueID != playback { player.audioOutputDeviceUniqueID = playback }
        turner.matchSound()
        beatClicks.outputDeviceUID = AudioDevices.clicksUID
        tapeScrub.route(deviceUID: playback)
    }

    /// Takes up a quality or motion blur set elsewhere, such as in the
    /// Settings window. Setting only what differs keeps this from writing
    /// the defaults back, and from redrawing on every unrelated change.
    private func readPreferences() {
        let defaults = UserDefaults.standard
        if let stored = defaults.string(forKey: Self.qualityKey).flatMap(PreviewQuality.init(rawValue:)), stored != quality {
            quality = stored
        }
        if let stored = defaults.object(forKey: Self.motionBlurKey) as? Bool, stored != motionBlurInPreview {
            motionBlurInPreview = stored
        }
        routeSound()
    }

    private func watchStatus(of item: AVPlayerItem?) {
        itemStatusObservation = item?.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            guard item.status == .readyToPlay else { return }
            Task { @MainActor in await self?.prerollOnceDrawn(item) }
        }
    }

    /// Prerolls a new item once its first picture is here. Prerolled while
    /// the frame it was sent to is still being decoded, AVFoundation can
    /// hand that frame over half decoded, parts of other frames in it, and
    /// a paused viewer keeps it: the same few frames of a long-GOP file
    /// every time (F209). Not waited for longer than `firstPictureWait`,
    /// since a paused player may hold a picture back until it is prerolled
    /// (`swap`).
    private func prerollOnceDrawn(_ item: AVPlayerItem) async {
        guard player.currentItem === item else { return }
        if !isPlaying, await !display.firstFrame(of: item, within: Self.firstPictureWait) { latePictures += 1 }
        // Sent elsewhere meanwhile, it is prerolled once it rests there.
        guard player.currentItem === item, restingPreroll == nil else { return }
        prerollIfPaused(new: true)
    }

    /// How long a new item's first picture is waited for before the item is
    /// prerolled without it.
    static let firstPictureWait: Duration = .milliseconds(250)
    /// How many new items were prerolled without their picture, for tests.
    @ObservationIgnored private(set) var latePictures = 0

    /// Fills the player's pipeline from the paused position, so pressing
    /// play shows frames at once. Done after every pause and new item, and
    /// once the playhead rests after a seek (`prerollRest`); any seek or
    /// play cancels it.
    ///
    /// Not while the paused frame is being drawn: a preroll has the player
    /// let go of it, and it is never handed over, so a frame that took
    /// longer to draw than the playhead rests for, as a heavy look's at 4K
    /// does, never showed (F193). Once it is done, then. A frame the
    /// player hasn't asked for isn't waited for: now and then it doesn't
    /// after a seek, until it is prerolled. A `new` item's first has been
    /// waited for already (`prerollOnceDrawn`).
    private func prerollIfPaused(new: Bool = false) {
        heldPreroll?.cancel()
        heldPreroll = nil
        guard !isPlaying, !isSeeking, player.rate == 0,
              player.status == .readyToPlay, player.currentItem?.status == .readyToPlay
        else { return }
        if !new, capture.isUnderWay {
            let next = paceClock.deadline(after: .milliseconds(20))
            heldPreroll = Task { [weak self, paceClock] in
                try? await paceClock.sleep(next)
                guard !Task.isCancelled else { return }
                self?.prerollIfPaused()
            }
            return
        }
        prerolls += 1
        player.cancelPendingPrerolls()
        player.preroll(atRate: 1)
        if let item = player.currentItem, let composition = item.asset as? AVComposition, let videoComposition = item.videoComposition {
            prerenderer.start(composition: composition, videoComposition: videoComposition, around: player.currentTime())
            fillScrubCache(composition: composition)
        }
    }

    /// A preroll waiting for the paused frame to be drawn.
    @ObservationIgnored private var heldPreroll: Task<Void, Never>?

    /// Reads the frames around the paused playhead into the scrub cache,
    /// at its smaller size, from the item's own drawing.
    private func fillScrubCache(composition: AVComposition) {
        guard let composed, let full = composed.videoComposition else { return }
        let scale = ScrubCache.scale(for: full.renderSize)
        guard let drawing = composed.videoComposition(scaledBy: scale, withoutRenders: !playedUsesRenders) else { return }
        // Beside the pass drawn ahead of the playhead, not after it: that
        // seeks for each frame, and nothing was kept for scrubbing until it
        // was done (F244).
        scrubCache.fill(composition: composition, videoComposition: drawing, pixelFormat: composed.viewerPixelFormat, around: player.currentTime())
    }

    /// Gives `item` the composition at the current level, and keeps
    /// `composed` to draw the other levels from.
    /// Has the playing item draw every stretch from its clips, not from
    /// its renders, which hold the values they were made with and can't
    /// follow a drag (`LiveValues`). Only the item's video composition
    /// changes, so the sound plays on and the picture doesn't blink. False
    /// when there is nothing to change.
    @discardableResult
    func playWithoutRenders() -> Bool {
        guard playedUsesRenders, let composed, let item = player.currentItem,
              composed.unrenderedVideoComposition != nil
        else { return false }
        playedUsesRenders = false
        if memoryScale != composed.largestUnrenderedScale { memoryScale = composed.largestUnrenderedScale }
        item.videoComposition = composed.videoComposition(scaledBy: level.scale, withoutRenders: true)
        turner.draw(with: item.videoComposition)
        // Paused, the player draws its frame again from the clips.
        if !isPlaying { display.wake() }
        return true
    }

    /// Readies `item`, built from `composed`, to be swapped in (`swap`):
    /// its compositions at the current level, keeping what the paused frame
    /// is drawn from (`SourceCapture`), and the video output the viewer
    /// shows its frames through, in the compositor's own format.
    func prepare(_ item: AVPlayerItem, with composed: ComposedTimeline, key: StructureKey, frameRate: Double) {
        let composed = composed.capturing(into: capture)
        self.composed = composed
        stretches = (composed.unrenderedVideoComposition ?? composed.videoComposition)?.instructions.compactMap { $0 as? LayeredInstruction } ?? []
        if memoryScale != composed.largestScale { memoryScale = composed.largestScale }
        item.add(Self.viewerOutput(for: composed))
        prerenderer.cancel()
        scrubCache.reset(frameRate: frameRate)
        showsKept = false
        dropSharp()
        // Pictures kept for a project of another structure are found by
        // values that no longer say everything about them (a replaced
        // file, a changed package); an edit of values alone keeps them.
        if playedKey != key { drawingOptions.pictures.removeAll() }
        playedKey = key
        playedUsesRenders = !composed.cachedKeys.isEmpty
        self.frameRate = frameRate
        item.videoComposition = composed.videoComposition(scaledBy: level.scale)
        item.audioMix = composed.audioMix(curves: mixCurves, meter: mixMeter)
        mixMeter.reset()
        scrubAudio.setComposition(composed, curves: mixCurves)
        tapeScrub.setComposition(composed, curves: mixCurves)
    }

    /// The output the viewer shows an item's frames through.
    private static func viewerOutput(for composed: ComposedTimeline) -> AVPlayerItemVideoOutput {
        AVPlayerItemVideoOutput(pixelBufferAttributes: CVPixelBufferAttributes(rawAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: composed.viewerPixelFormat,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: any Sendable],
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]))
    }

    /// Another item playing just what the player's does, for the loop's
    /// next turn. Nil where a second one costs too much: a timeline whose
    /// frames only just fit in memory, or one with so many sound tracks
    /// that their threads, about two a track, would add up (F223 in
    /// docs/code-review-notes.md).
    private func makeTurnItem() -> AVPlayerItem? {
        guard !isSwapping, let composed, let playing = player.currentItem, memoryScale >= 1,
              composed.audioTracks.count <= Self.mostTurnTracks
        else { return nil }
        let item = AVPlayerItem(asset: composed.composition)
        item.add(Self.viewerOutput(for: composed))
        item.videoComposition = playing.videoComposition
        // Taps of its own: one can't serve two items.
        item.audioMix = composed.audioMix(curves: mixCurves, meter: mixMeter)
        return item
    }

    /// The most sound tracks a timeline looped without a pause has.
    static let mostTurnTracks = 128

    /// The loop turned back by going on to another player: everything that
    /// watched the last one watches it from now on, and the playhead that
    /// follows the player binds to its item, as after a jump.
    private func loopTurned(to next: AVPlayer) {
        let last = player
        if let timeObserver { last.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player = next
        // First, so the turn misses no refresh of the screen.
        display.follow(next.currentItem)
        follow(next)
        loop.follow(next)
        beatClicks.turned(to: next)
        let time = next.currentTime()
        if time.isNumeric { currentTime = time }
        playingJumps += 1
        playerChanged(last)
    }

    // MARK: The paused frame

    /// The project's values changed while its structure didn't: the
    /// compositor draws every frame with `clips` (see `LiveValues`), playing
    /// or paused, so nothing is built. Paused, the frame on screen is drawn
    /// again from what it was drawn from, in a few milliseconds; where that
    /// can't take values (a render under the playhead, which holds the
    /// values it was made with) the item draws from its clips instead,
    /// which the player shows in a moment. Until then the last picture
    /// stays.
    func showValues(_ clips: [UUID: TimelineClip]) {
        liveValues.clips = clips
        prerenderer.cancel()
        scrubCache.reset(frameRate: frameRate)
        dropSharp()
        if isPlaying {
            playWithoutRenders()
            turner.redrawWaiting()
            return
        }
        if redrawPausedFrame() || playWithoutRenders() { return }
        refreshPlayerFrame()
    }

    /// Draws the paused frame again from what it was drawn from, with the
    /// project's values, at the timeline's full size. False when there is
    /// nothing to draw it from (it wasn't drawn since the player paused
    /// there) or a picture in it can't take the values. `forSize` draws it
    /// again for its size alone, with nothing edited since: a render in it
    /// then stays. Refused, a rendered stretch stayed at the smaller size
    /// for as long as the playhead was on it.
    @discardableResult
    private func redrawPausedFrame(forSize: Bool = false) -> Bool {
        guard !isPlaying, player.currentItem != nil, let recorded = capture.recorded else { return false }
        let values = liveValues.clips
        guard FrameRedrawer.canDraw(recorded, values: values, keepsRenders: forSize) else { return false }
        redrawToken += 1
        let size = recorded.instruction.renderSize
        return redrawer.redraw(.init(
            recorded: recorded, values: values, keepsRenders: forSize,
            size: memoryScale < 1 ? ComposedTimeline.reducedSize(size, scale: memoryScale) : size, token: redrawToken
        ))
    }

    /// Has the paused player draw its frame again, through its compositor,
    /// which draws it with the project's values and keeps what it drew it
    /// from for the next edit. A seek under way is let finish first: until
    /// then the player's time is the frame it is leaving, which was drawn
    /// and kept instead, and the one it was sent to might not show (F213).
    private func refreshPlayerFrame() {
        dropSharp()
        refreshesAfterSeek = isSeeking
        guard !isSeeking else { return }
        guard !isPlaying, let item = player.currentItem, let videoComposition = item.videoComposition else { return }
        capture.arm(at: player.currentTime())
        item.videoComposition = videoComposition.mutableCopy() as? AVVideoComposition
        display.wake()
    }

    /// Whether the paused frame is to be drawn again once the seek under
    /// way is done.
    @ObservationIgnored private var refreshesAfterSeek = false

    /// A frame from the current item's output. Playing, it is shown as it
    /// is. Paused while Auto draws smaller, it is drawn again at full size
    /// first, so paused frames are sharp, and the smaller one never shows;
    /// not while scrubbing, which wants every frame at once.
    private func receiveOutputFrame(_ buffer: CVPixelBuffer, at time: CMTime) {
        if isPlaying || isSwapping {
            scrubOrder.noteShown(time.seconds)
            display.show(buffer, fade: fadesNextFrame)
            fadesNextFrame = false
            return
        }
        if isFarFromWhereSent(time) { return }
        // A kept frame is on screen; the player shows the playhead's once
        // it lands there.
        if showsKept { return }
        // From a rough seek, it may be older than the picture on screen, as
        // from the exact one of a drag's first move, still under way when
        // the faster moves after it wait for theirs. The exact one's as the
        // moves rest always shows.
        if roughSeek != nil || pendingSeek != nil, playerIsRough, !scrubOrder.takes(time.seconds) {
            withheld = ViewerFrame(buffer: buffer, time: time)
            return
        }
        withheld = nil
        // The picture on screen is this one, sharp.
        scrubOrder.noteShown(time.seconds)
        if landsOnSharp, let sharp, display.buffer === sharp.buffer { return }
        let settles = !playerIsRough || stillSought != nil
        if level != .full, settles {
            if !isSeeking, redrawPausedFrame(forSize: true) { return }
            // Drawn sharp once the seek is done: over a still, the smaller
            // one in between is a blur and nothing else.
            if isSeeking, stillSought != nil {
                withheld = ViewerFrame(buffer: buffer, time: time)
                return
            }
        }
        display.show(buffer)
        if level == .full, !refreshesAfterSeek { sharp = ViewerFrame(buffer: buffer, time: time) }
    }

    /// Lets go of the picture kept for the moments that show the same.
    private func dropSharp() {
        sharp = nil
        stillSought = nil
        landsOnSharp = false
    }

    /// The stretch of the item's drawing at `time`, from its clips and not
    /// their renders, which don't say what they hold.
    private func stretch(at time: CMTime) -> LayeredInstruction? {
        stretches.first { $0.timeRange.containsTime(time) }
    }

    /// The stretches of `composed`, as drawn from their clips.
    @ObservationIgnored private var stretches: [LayeredInstruction] = []

    /// What says whether a fast scrub's picture is shown.
    @ObservationIgnored private var scrubOrder = ScrubOrder()
    /// The last rough seek's frame not shown, should the player land on it:
    /// its output doesn't hand it over again.
    @ObservationIgnored private var withheld: ViewerFrame?

    private func receiveRedrawn(_ buffer: CVPixelBuffer, token: Int) {
        guard token == redrawToken, !isPlaying, !isSwapping else { return }
        prerenderer.cancel()
        display.show(buffer)
        if let time = capture.recorded?.time { sharp = ViewerFrame(buffer: buffer, time: time) }
    }

    /// Lets go of a frame being drawn again: one of where the player was.
    private func dropRedraw() {
        redrawer.cancel()
        redrawToken += 1
    }

    // MARK: Swapping items

    /// Puts `item`, readied by `prepare`, in the player at `time`, and
    /// returns once the viewer shows its frame, or has waited long enough.
    /// The viewer's picture stays as it was until then: an output only gets
    /// frames from its player's current item, so the item goes in first,
    /// and the picture changes once its frame is there.
    ///
    /// Playing, it plays on from where the timeline has reached by then,
    /// started at an exact host time (`setRate(_:time:atHostTime:)`), so
    /// however long the new item takes to be ready the playhead doesn't
    /// fall behind or jump; its first frame fades in over the last one.
    /// Returns whether its frame was shown.
    @discardableResult
    func swap(to item: AVPlayerItem, at time: CMTime, playing: Bool) async -> Bool {
        dropRedraw()
        prerenderer.cancel()
        if playing {
            isSwapping = true
            defer {
                isSwapping = false
                playStateChanged(player.timeControlStatus != .paused)
            }
            // Sent there before it goes in, or the player says 0 until the
            // item is ready. Waited for, or it doesn't take; not in the
            // player yet, the item is there in microseconds.
            let here = player.currentTime()
            if here.isNumeric { _ = await item.seek(to: here, toleranceBefore: .zero, toleranceAfter: .zero) }
            let clock = CMClockGetHostTimeClock()
            let anchorHost = CMClockGetTime(clock)
            let anchor = player.currentTime()
            // J and L's speed, which the new item plays on at.
            let rate = shuttleRate
            capture.arm(at: nil)
            player.rate = 0
            turner.letGo()
            player.replaceCurrentItem(with: item)
            display.follow(item)
            await Self.ready(item)
            let lead = CMTime(value: 1, timescale: 10)
            let host = CMClockGetTime(clock)
            // Where the timeline has reached by the lead's end, at the
            // speed it was playing, and round its loop.
            let elapsed = CMTimeMultiplyByFloat64(CMTimeAdd(CMTimeSubtract(host, anchorHost), lead), multiplier: Float64(rate))
            let start = CMTimeMaximum(.zero, loop.playedOn(from: anchor, to: CMTimeAdd(anchor, elapsed)))
            fadesNextFrame = true
            if item.status == .readyToPlay, player.status == .readyToPlay {
                player.setRate(rate, time: start, atHostTime: CMTimeAdd(host, lead))
            } else {
                await player.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero)
                player.rate = rate
            }
            itemSwaps += 1
            return await display.firstFrame(of: item, within: .seconds(2))
        }
        // An invalid time seeks nowhere and leaves the item undrawn.
        var time = time.isNumeric ? time : currentTime
        // `time` is where the player was. A playhead on its way somewhere,
        // or sent there before this item is in, sends only the item going
        // out, so this one is sent there before it goes in: after, the
        // player would say for a moment that the playhead was back at
        // `time`. A drag may go on meanwhile; the seek below, the player's,
        // sees to its last move.
        if isSeeking, let lastTarget { time = lastTarget }
        roughSeek = nil
        for _ in 0..<3 {
            let seen = moves
            _ = await item.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
            guard moves != seen, let lastTarget else { break }
            time = lastTarget
        }
        capture.arm(at: time)
        turner.letGo()
        player.replaceCurrentItem(with: item)
        display.follow(item)
        if CMTimeCompare(item.currentTime(), time) != 0 {
            await player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        }
        if await display.firstFrame(of: item, within: .seconds(2)) { return true }
        // A paused player holds back a new item's first picture until its
        // sound is ready, which prerolling usually ends at once; if it still
        // hasn't drawn, it is seeked where it is and prerolled again. A seek
        // to where the item already is can do nothing at all (a timeline
        // switched to was stuck until the playhead moved), so the item is
        // also given its video composition again, which has a paused player
        // draw its frame whatever its time.
        //
        // Where it is now, not `time`: in the 2 s the playhead may have been
        // moved, skimmed or played, and seeking back to `time` took the
        // viewer away from the playhead, or a playing player back in time.
        // A seek of the person's under way is left to draw it.
        guard player.currentItem === item else { return false }
        NSLog("Viewer: a swapped-in item hadn't drawn after 2 s; redrawing it (%@)", describe(item, at: time))
        guard !isPlaying else { return false }
        let here = item.currentTime()
        if !isSeeking, here.isNumeric {
            await player.seek(to: here, toleranceBefore: .zero, toleranceAfter: .zero)
        }
        guard player.currentItem === item, !isPlaying else { return false }
        if player.rate == 0, player.status == .readyToPlay, item.status == .readyToPlay { _ = await player.preroll(atRate: 1) }
        guard player.currentItem === item, !isPlaying else { return false }
        refreshPlayerFrame()
        if await display.firstFrame(of: item, within: .seconds(3)) { return true }
        if player.currentItem === item {
            NSLog("Viewer: a swapped-in item still hadn't drawn after redrawing (%@)", describe(item, at: time))
        }
        return false
    }

    /// What the player, a stuck item and the viewer's display say about
    /// themselves, for the log.
    private func describe(_ item: AVPlayerItem, at time: CMTime) -> String {
        func status(_ status: AVPlayerItem.Status) -> String {
            switch status {
            case .readyToPlay: "ready"
            case .failed: "failed"
            default: "unknown"
            }
        }
        let control = switch player.timeControlStatus {
        case .paused: "paused"
        case .playing: "playing"
        case .waitingToPlayAtSpecifiedRate: "waiting (\(player.reasonForWaitingToPlay?.rawValue ?? "no reason"))"
        @unknown default: "?"
        }
        return [
            "asked \(time.seconds) s, item at \(item.currentTime().seconds) s of \(item.duration.seconds) s",
            "item \(status(item.status))\(item.error.map { ": \($0.localizedDescription)" } ?? "")",
            "player \(player.status == .readyToPlay ? "ready" : player.status == .failed ? "failed" : "unknown"), \(control)",
            "keeping up \(item.isPlaybackLikelyToKeepUp), buffer empty \(item.isPlaybackBufferEmpty)",
            "outputs \(item.outputs.count), video composition \(item.videoComposition != nil)",
            "playhead \(currentTime.seconds) s, seeking \(isSeeking), skimming \(skimTime?.seconds.description ?? "no")",
            display.diagnostics(for: item),
        ].joined(separator: "; ")
    }

    /// Lets the player's item go, for a timeline with nothing to play. The
    /// viewer's picture stays, under what says so.
    func clearItem() {
        dropRedraw()
        prerenderer.cancel()
        scrubCache.reset(frameRate: frameRate)
        forgetRoughSeeks()
        capture.arm(at: nil)
        if player.rate != 0 { player.pause() }
        turner.letGo()
        player.replaceCurrentItem(with: nil)
        composed = nil
        stretches = []
        dropSharp()
        if memoryScale != 1 { memoryScale = 1 }
        playedKey = nil
        playedUsesRenders = false
    }

    // MARK: Kept pictures

    /// The picture on screen and the time of the item it shows (see
    /// `ViewerPipeline.Parked`). Not while a seek is under way, whose frame
    /// may not be shown yet, nor after a rough one, whose frame is only
    /// near where it was sent. The player's time, not the playhead's: a skim
    /// leaves the player and the picture elsewhere, and showing another
    /// timeline has moved the playhead already.
    func shownFrame() -> ViewerFrame? {
        guard !isPlaying, !isSeeking, !playerIsRough, player.currentItem != nil, let buffer = display.buffer else { return nil }
        let time = player.currentTime()
        return time.isNumeric ? ViewerFrame(buffer: buffer, time: time) : nil
    }

    /// Puts a kept picture on screen until the next item swapped in draws.
    /// The item in the player, another timeline's, stops being followed,
    /// so a frame of its still on its way can't replace the picture.
    func show(_ frame: ViewerFrame) {
        dropRedraw()
        prerenderer.cancel()
        capture.arm(at: nil)
        display.follow(nil)
        scrubOrder.noteShown(frame.time.seconds)
        display.show(frame.buffer)
    }

    /// Waits until `item` is ready to play or has failed, for at most two
    /// seconds.
    private static func ready(_ item: AVPlayerItem) async {
        for _ in 0..<200 where item.status == .unknown {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private func playStateChanged(_ playing: Bool) {
        guard !isSwapping, playing != isPlaying else { return }
        // The periodic ticks only come every 30th of a second; the parked
        // playhead should land where playing stopped: on the frame the
        // viewer shows, at its start. Left between frames, it sat off the
        // ruler's frame lines, and its timecode, rounded, could name the
        // next frame. The player stays where it is, which is the same
        // picture. Not while a seek is in flight: its target is already
        // set, and the player hasn't reached it yet.
        if !playing, !isSeeking, !playerIsSkimmed, !playerIsRough {
            let time = player.currentTime()
            currentTime = time.isNumeric && frameRate > 0 ? Self.frameRest(atSeconds: time.seconds, frameRate: frameRate) : time
        }
        isPlaying = playing
        display.isPlaying = playing
        if playing { roughSeek = nil }
        // The loop turns back only playing forward (see `shuttle`).
        loop.playingChanged(playing && player.rate >= 0)
        if !playing { shuttleRate = 1 }
        if playing {
            prerenderer.cancel()
            scrubCache.cancel()
            showsKept = false
            dropSharp()
            dropRedraw()
            capture.arm(at: nil)
            // Playing lets go of the scrub engine and its device.
            scrubAudio.stop()
            if isTapeScrubbing { stopTape() }
        }
        drawingOptions.update(isPlaying: playing)
        sampling?.cancel()
        sampling = nil
        if playing {
            governor.startPlaying(at: CACurrentMediaTime())
            sampling = Task { [weak self] in await self?.samplePlayback() }
        } else {
            governor.stopPlaying()
        }
        applyLevel()
        if !playing {
            // The frame it stopped on was drawn while playing, which keeps
            // nothing; drawn smaller, it is drawn again at full size.
            capture.arm(at: player.currentTime())
            if level != .full { refreshPlayerFrame() }
            prerollIfPaused()
        }
    }

    /// While playing, measures twice a second how many frames the compositor
    /// finished, for Auto to adjust the level.
    private func samplePlayback() async {
        _ = meter.drain()
        var last = CACurrentMediaTime()
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            let now = CACurrentMediaTime()
            let totals = meter.drain()
            defer { last = now }
            // No frames means nothing was drawn by the compositor (an empty
            // timeline, or the player stalled), which says nothing about speed.
            guard totals.frames > 0 else { continue }
            let sample = PreviewGovernor.Sample(
                time: now, framesPerSecond: Double(totals.frames) / (now - last),
                renderSeconds: totals.meanRenderSeconds
            )
            if governor.record(sample, frameRate: frameRate) { applyLevel() }
        }
    }

    /// Swaps the current item's composition when the level should change.
    private func applyLevel() {
        let wanted = quality.fixedLevel ?? governor.level
        guard wanted != level else { return }
        level = wanted
        dropSharp()
        drawingOptions.update(isQuarterSize: wanted == .quarter)
        if let item = player.currentItem, let composed {
            item.videoComposition = composed.videoComposition(scaledBy: wanted.scale, withoutRenders: !playedUsesRenders)
            turner.draw(with: item.videoComposition)
        }
        // Paused, the player draws the frame again at the new size, which
        // is drawn at full size if it is smaller.
        if !isPlaying { capture.arm(at: player.currentTime()) }
        display.wake()
        prerollIfPaused()
    }

    @ObservationIgnored private var isSeeking = false
    @ObservationIgnored private var pendingSeek: CMTime?
    /// How far off, in seconds either way, the pending seek may land (see
    /// `ScrubPacing`): 0 for exactly.
    @ObservationIgnored private var pendingTolerance = 0.0
    /// Whether the moves of the playhead and the skimmer go fast enough to
    /// seek roughly.
    @ObservationIgnored private var pacing = ScrubPacing()
    /// What the moves are paced by and their rests waited on.
    @ObservationIgnored var paceClock = PaceClock(ContinuousClock())
    /// Where the last move sent the player, for landing there exactly.
    @ObservationIgnored private var lastTarget: CMTime?
    /// How many times the player was sent somewhere.
    @ObservationIgnored private var moves = 0
    /// Whether the player was sent somewhere roughly and hasn't yet landed
    /// exactly: until it has, its time and its frame are only near where
    /// it was sent, so neither is taken for the playhead's.
    @ObservationIgnored private var playerIsRough = false
    /// The exact seek waiting for rough moves to stop.
    @ObservationIgnored private var landing: Task<Void, Never>?
    /// The last rough seek sent: where to, and how far off it may land.
    @ObservationIgnored private var roughSeek: (target: CMTime, tolerance: Double)?
    /// An item whose rough seeks landed far off (`isFarFromWhereSent`):
    /// its seeks are all exact. On a timeline whose top layer ends early,
    /// every rough seek past the end landed on that layer's last frame,
    /// so a drag showed nothing new until it rested; exact seeks into the
    /// viewer's ProRes copies are quick enough to scrub with.
    @ObservationIgnored private weak var roughSeeksStray: AVPlayerItem?
    /// A frame from a stray rough seek was dropped while a seek was under
    /// way: once the queue is done, the latest move is sought exactly.
    @ObservationIgnored private var droppedWhileSeeking = false

    /// Whether a paused frame at `time` is from far off where the player
    /// was sent, and so isn't shown: the last picture stays.
    ///
    /// A seek allowed to land near its target (a rough one, while the
    /// moves go fast) past where a timeline's top layer ends landed
    /// instead on that layer's last frame, seconds outside its tolerance:
    /// on screen a flash of another clip on every move. Seen with ProRes,
    /// the viewer's copies, and not with small H.264 clips; AVFoundation's
    /// doing, so it is watched for rather than avoided. A rough seek
    /// landing far is followed by an exact one to the latest move.
    private func isFarFromWhereSent(_ time: CMTime) -> Bool {
        guard let rough = roughSeek else { return false }
        let frame = frameRate > 0 ? 1 / frameRate : 1.0 / 24
        let slack = rough.tolerance + 2 * frame
        let nearSeek = abs(time.seconds - rough.target.seconds) <= slack
        let nearMove = lastTarget.map { abs(time.seconds - $0.seconds) <= slack } ?? false
        guard !nearSeek, !nearMove else { return false }
        // Rough seeks don't land near here: this item's seeks go exact,
        // and the latest move is sought again, unless a seek is under way,
        // which goes there anyway.
        roughSeeksStray = player.currentItem
        if isSeeking {
            droppedWhileSeeking = true
        } else if let lastTarget {
            show(lastTarget, exact: true)
        }
        return true
    }

    /// Scrub-friendly seek: only one seek is ever in flight, and a newer
    /// target replaces any that was queued behind it, so dragging the
    /// playhead doesn't pile up zero-tolerance seeks. While the playhead
    /// moves fast the seeks are rough, and it lands exactly once it rests
    /// (`ScrubPacing`).
    ///
    /// The playhead is the master: moving it pauses playback, and what
    /// was playing doesn't start again from where it lands.
    func seek(to time: CMTime) {
        let time = held(time)
        if isTapeScrubbing { stopTape() }
        if isPlaying || player.rate != 0 { player.pause() }
        tapeScrub.cue(time.seconds)
        move(to: time)
    }

    // MARK: Held to a stretch

    /// Holds the playhead to a stretch of the timeline, and playing and its
    /// loop with it; nil gives the whole timeline back. The playhead stays
    /// where it is until it is next moved: who holds it sends it inside.
    func hold(playheadTo hold: PlayheadHold?) {
        guard hold != self.hold else { return }
        self.hold = hold
        loop.narrow(to: hold?.range)
    }

    /// `time`, or the nearest the playhead may be to it.
    func held(_ time: CMTime) -> CMTime { hold?.held(time) ?? time }

    /// Stops playing that has come to an end of what the playhead is held
    /// to, on its last frame. A loop turns back there instead, but only
    /// playing forward (see `shuttle`). Not on the way somewhere: play from
    /// the last frame starts over, and the player says it is still there
    /// until it has gone.
    private func stopAtHold() -> Bool {
        let forward = player.rate >= 0
        guard let hold, !isSeeking, let end = hold.stop(at: player.currentTime(), forward: forward), !forward || loop.activeRange == nil else {
            return false
        }
        player.pause()
        tapeScrub.cue(end.seconds)
        move(to: end, playsGrain: false, exact: true)
        return true
    }

    /// Another timeline is shown, from `time`: playing and tape scrubbing
    /// stop, and the playhead goes there. Nothing is seeked: the timeline's
    /// item is swapped in at `time` (`ViewerPipeline`), and a skim or seek
    /// of the one before is let go, which would otherwise take the new
    /// item to a time of the old timeline.
    func showTimeline(from time: CMTime) {
        if isTapeScrubbing { stopTape() }
        if isPlaying || player.rate != 0 { player.pause() }
        pendingSeek = nil
        lastTarget = nil
        hold(playheadTo: nil)
        forgetRoughSeeks()
        skimTime = nil
        playerIsSkimmed = false
        tapeScrub.cue(time.seconds)
        currentTime = time
    }

    /// Moves the playhead and seeks the player, playing a grain of the
    /// mix there unless the tape scrubber is playing it already. `exact`
    /// seeks exactly however fast the moves go, for play to start from.
    private func move(to time: CMTime, playsGrain: Bool = true, exact: Bool = false) {
        let time = held(time)
        if playsGrain { playGrain(at: time) }
        // Moving the playhead takes the viewer back from a skim.
        skimTime = nil
        currentTime = time
        show(time, exact: exact)
    }

    /// Set while a take records: the pointer doesn't skim. A skim moved the
    /// viewer from where the take lands and played grains of the mix,
    /// which a microphone records.
    var holdsSkimming = false {
        didSet { if holdsSkimming { endSkim() } }
    }

    /// Shows the timeline at `time`, where the pointer is, without moving
    /// the playhead, with a grain of the mix there. Nothing while playing,
    /// tape scrubbing, which the viewer follows instead, or recording.
    func skim(to time: CMTime) {
        guard !isPlaying, !isTapeScrubbing, !holdsSkimming, player.currentItem != nil, time != skimTime else { return }
        skimTime = time
        playerIsSkimmed = true
        playGrain(at: time)
        show(time)
    }

    /// Ends skimming: the viewer goes back to the playhead.
    func endSkim() {
        guard skimTime != nil else { return }
        skimTime = nil
        show(currentTime)
    }

    /// Plays the grain of the mix at `time`, from the start of its frame,
    /// so every move within one frame asks for the same grain, which plays
    /// once. Not while playing, or with Scrub Audio off.
    private func playGrain(at time: CMTime) {
        guard !isPlaying, UserDefaults.standard.object(forKey: Preferences.scrubAudio) as? Bool ?? true else { return }
        let seconds = frameRate > 0 ? (time.seconds * frameRate + 1e-6).rounded(.down) / frameRate : time.seconds
        scrubAudio.play(at: seconds, deviceUID: outputUID)
    }

    /// Seeks the player to `time`, after any seek under way: roughly while
    /// the moves go fast, then exactly once they rest, unless `exact`.
    private func show(_ time: CMTime, exact: Bool = false) {
        var tolerance = exact ? 0 : pacing.tolerance(forMoveTo: time.seconds, at: paceClock.now())
        let stretch = stretch(at: time), values = liveValues.clips
        func isPicture(of other: CMTime?) -> Bool {
            other.map { stretch?.showsOnePicture(at: $0, and: time, values: values) ?? false } ?? false
        }
        // A freeze frame, or anything as still, is drawn without decoding,
        // so however fast the moves go it is sought exactly and sharp, once.
        let isStill = stretch?.holdsStill(at: time, values: values) ?? false
        if isStill { tolerance = 0 }
        let isSharp = isStill && isPicture(of: sharp?.time)
        let staysPut = !exact && (isSharp || isStill && isPicture(of: stillSought))
        landsOnSharp = isSharp
        lastTarget = time
        scrubOrder.noteMove(to: time.seconds)
        moves += 1
        landing?.cancel()
        landing = nil
        if tolerance > 0 || staysPut {
            playerIsRough = true
            // From this move, not from when the task first runs (`PaceClock`).
            let rested = paceClock.deadline(after: ScrubPacing.rest)
            landing = Task { [weak self, paceClock] in
                try? await paceClock.sleep(rested)
                guard !Task.isCancelled, let self else { return }
                self.landing = nil
                self.land()
            }
        }
        prerenderer.cancel()
        scrubCache.cancel()
        // The same picture as the last move's: it stays, and the player is
        // sent on only once the moves rest.
        if staysPut {
            restingPreroll?.cancel()
            restingPreroll = nil
            heldPreroll?.cancel()
            heldPreroll = nil
            // On its way, or being drawn sharp.
            guard isSharp, let sharp else { return }
            pendingSeek = nil
            stillSought = nil
            showsKept = true
            dropRedraw()
            scrubOrder.noteShown(time.seconds)
            if display.buffer !== sharp.buffer { display.show(sharp.buffer) }
            return
        }
        stillSought = isStill ? time : nil
        // Moving fast over the stretch kept around the last rest: its frame
        // shows at once, and the player isn't seeked until it lands.
        if tolerance > 0, let kept = scrubCache.frame(at: time) {
            pendingSeek = nil
            showsKept = true
            restingPreroll?.cancel()
            restingPreroll = nil
            heldPreroll?.cancel()
            heldPreroll = nil
            dropRedraw()
            scrubOrder.noteShown(time.seconds)
            display.show(kept)
            return
        }
        showsKept = false
        // Moving fast with a seek still under way, the viewer is behind:
        // a plain clip's nearest filmstrip picture stands in until the
        // player's frame arrives.
        if tolerance > 0, isSeeking, let drawing = player.currentItem?.videoComposition,
           let standIn = ScrubStandIn.picture(at: time, of: drawing, where: scrubOrder.takes) {
            scrubOrder.noteShown(standIn.seconds)
            display.show(standIn.buffer)
        }
        pendingSeek = time
        pendingTolerance = tolerance
        restingPreroll?.cancel()
        restingPreroll = nil
        heldPreroll?.cancel()
        heldPreroll = nil
        player.cancelPendingPrerolls()
        dropRedraw()
        capture.arm(at: time)
        display.wake()
        guard !isSeeking else { return }
        isSeeking = true
        Task { await drainSeeks() }
    }

    /// Whether the player was sent to a skim and hasn't yet come back to
    /// the playhead: until then its time isn't the playhead's.
    @ObservationIgnored private var playerIsSkimmed = false

    /// How many times the player was prerolled, for tests.
    @ObservationIgnored private(set) var prerolls = 0
    /// The preroll waiting for the playhead to rest after a seek.
    @ObservationIgnored private var restingPreroll: Task<Void, Never>?
    /// How long the playhead must rest after a seek before the player is
    /// prerolled there. A preroll decodes ahead of the playhead, and a
    /// drag's next seek, about 16 ms later, waited behind it: on a timeline
    /// nesting another over long-GOP footage a step took 130 ms instead of
    /// 10, and the viewer showed a few frames a second.
    static let prerollRest: Duration = .milliseconds(250)

    private func drainSeeks() async {
        var landedRoughly = false
        while let target = pendingSeek {
            pendingSeek = nil
            let seconds = player.currentItem != nil && player.currentItem === roughSeeksStray ? 0 : pendingTolerance
            let tolerance = CMTime(seconds: seconds, preferredTimescale: 600)
            landedRoughly = seconds > 0
            roughSeek = landedRoughly ? (target, seconds) : nil
            // Not finished, it is asked for again, unless a newer one waits.
            while await !seekPlayer(to: target, tolerance: tolerance), pendingSeek == nil {}
        }
        isSeeking = false
        if refreshesAfterSeek { refreshPlayerFrame() }
        if droppedWhileSeeking {
            droppedWhileSeeking = false
            if landedRoughly, let lastTarget {
                show(lastTarget, exact: true)
                return
            }
        }
        if skimTime == nil { playerIsSkimmed = false }
        // Near where it was sent: it lands exactly once the moves rest,
        // and settles then. Unless the rough seeks were let go meanwhile
        // (`forgetRoughSeeks`), which takes the landing with them.
        let goesOn = stillSought != nil && landing != nil
        playerIsRough = (landedRoughly || showsKept || goesOn) && landing != nil
        guard !playerIsRough || goesOn else { return }
        // Settled: the frame is drawn at full size if it was drawn smaller.
        let isSharp = landsOnSharp && display.buffer != nil && display.buffer === sharp?.buffer
        let redrawn = !isPlaying && level != .full && !isSharp && redrawPausedFrame(forSize: true)
        if !redrawn, let frame = withheld, !isPlaying, abs(frame.time.seconds - player.currentTime().seconds) < 0.001 {
            scrubOrder.noteShown(frame.time.seconds)
            display.show(frame.buffer)
        }
        withheld = nil
        // On over the same still: it settles where the moves rest.
        guard !playerIsRough else { return }
        restingPreroll?.cancel()
        let rested = paceClock.deadline(after: Self.prerollRest)
        restingPreroll = Task { [weak self, paceClock] in
            try? await paceClock.sleep(rested)
            guard !Task.isCancelled, let self else { return }
            self.restingPreroll = nil
            self.prerollIfPaused()
        }
    }

    /// Seeks the player, and says whether it finished. Now and then a seek
    /// after a preroll never does (7 of 900 in a bare `AVPlayer`, F212), and
    /// every move after would wait behind it, the viewer standing still,
    /// but the next seek ends it. So it is waited for only so long: half a
    /// second, or four times what the last one took, as a slow seek mustn't
    /// be cut off over and over.
    private func seekPlayer(to target: CMTime, tolerance: CMTime) async -> Bool {
        let patience = seekPatience, began = ContinuousClock.now
        let finished = await withCheckedContinuation { continuation in
            let answer = OSAllocatedUnfairLock<CheckedContinuation<Bool, Never>?>(initialState: continuation)
            @Sendable func end(_ finished: Bool) {
                answer.withLock { waiting in
                    defer { waiting = nil }
                    return waiting
                }?.resume(returning: finished)
            }
            let limit = Task {
                try? await Task.sleep(for: patience)
                if !Task.isCancelled { end(false) }
            }
            startSeek(target, tolerance) {
                limit.cancel()
                end(true)
            }
        }
        seekPatience = min(finished ? max(Self.shortestPatience, (ContinuousClock.now - began) * 4) : patience * 2, .seconds(4))
        if !finished { NSLog("Viewer: a seek to %.3f s hadn't finished after %.1f s", target.seconds, patience.seconds) }
        return finished
    }

    static let shortestPatience: Duration = .milliseconds(500)
    @ObservationIgnored private var seekPatience = PlaybackModel.shortestPatience
    /// Sends the player to a time, with a tolerance, saying when it is
    /// done. A test's never is.
    @ObservationIgnored lazy var startSeek: (CMTime, CMTime, @escaping @Sendable () -> Void) -> Void = { [weak self] time, tolerance, done in
        self?.player.seek(to: time, toleranceBefore: tolerance, toleranceAfter: tolerance) { _ in done() }
    }

    /// The moves have rested after a rough seek: the player goes exactly
    /// where the last one sent it.
    private func land() {
        guard playerIsRough, let lastTarget else { return }
        show(lastTarget, exact: true)
    }

    /// Lets go of rough seeks and the moves that made them, for when the
    /// player is sent somewhere exactly by other means (another item,
    /// another timeline).
    private func forgetRoughSeeks() {
        landing?.cancel()
        landing = nil
        playerIsRough = false
        roughSeek = nil
        droppedWhileSeeking = false
        showsKept = false
        stillSought = nil
        landsOnSharp = false
        withheld = nil
        scrubOrder = ScrubOrder()
        pacing.reset()
    }

    /// The item was swapped while playing and has seeked and resumed.
    func noteItemSwappedWhilePlaying() { itemSwaps += 1 }

    func togglePlayback() {
        if isPlaying {
            player.pause()
            return
        }
        cueForwardPlay()
        player.play()
    }

    /// Readies play forward from where it is: from the frame skimmed to, as
    /// the viewer shows it; inside the loop region when one is on; and from
    /// the start when at the end, the timeline's or what a designer holds
    /// the playhead to.
    private func cueForwardPlay() {
        landBeforePlaying()
        if let start = loop.playStart(from: currentTime) {
            // A loop on: from the playhead inside it, else from its start.
            if start != currentTime { move(to: start, playsGrain: false, exact: true) }
        } else if let hold, hold.startsOver(from: currentTime) {
            move(to: hold.range.start, playsGrain: false, exact: true)
        } else if let item = player.currentItem, item.duration.isNumeric,
                  CMTimeCompare(player.currentTime(), item.duration) >= 0 {
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    /// Before play starts: the playhead goes to the frame skimmed to, if
    /// any, and the player lands exactly on it, rather than playing on
    /// from near it after a rough seek.
    private func landBeforePlaying() {
        if let skimTime {
            move(to: skimTime, playsGrain: false, exact: true)
        } else if playerIsRough {
            show(currentTime, exact: true)
        }
    }

    // MARK: Shuttle (J, K, L)

    /// The fastest J and L play, in times normal speed.
    static let maxShuttleSpeed: Float = 8
    /// The speed J or L last set while playing, in times normal speed,
    /// backwards when negative; 1 otherwise, which Space plays at. An item
    /// swapped in while playing plays on at it.
    private(set) var shuttleRate: Float = 1

    /// L plays forward and J backward, as in Final Cut Pro, Premiere and
    /// Resolve. Pressed again while playing that way, each plays twice as
    /// fast, up to eight times; pressed while playing the other way, it
    /// turns around at normal speed. Faster than normal, or backward, only
    /// as the item allows (`canPlayFastForward`, `canPlayReverse`,
    /// `canPlayFastReverse`); the fastest it allows otherwise. Backward
    /// play ignores the loop region, which turns back only at its end.
    /// Returns whether it plays, which it can't backward from the start
    /// or with an item that doesn't play backward.
    @discardableResult
    func shuttle(forward: Bool) -> Bool {
        guard let item = player.currentItem else { return false }
        let sign: Float = forward ? 1 : -1
        let sameWay = isPlaying && player.rate != 0 && (player.rate > 0) == forward
        var speed: Float = sameWay ? min(abs(player.rate) * 2, Self.maxShuttleSpeed) : 1
        if forward {
            if speed > 1, !item.canPlayFastForward { speed = 1 }
        } else {
            guard item.canPlayReverse else { return false }
            if speed > 1, !item.canPlayFastReverse { speed = 1 }
        }
        if isTapeScrubbing { stopTape() }
        if !isPlaying {
            if forward {
                cueForwardPlay()
            } else {
                landBeforePlaying()
                guard CMTimeCompare(currentTime, hold?.range.start ?? .zero) > 0 else { return false }
            }
        }
        let rate = speed * sign
        shuttleRate = rate
        player.rate = rate
        turner.speedChanged()
        // Already playing, the player doesn't report starting again
        // (`playStateChanged`), so the loop hears of a turn around here.
        if isPlaying { loop.playingChanged(rate > 0) }
        return true
    }

    /// K: stops playing, at whatever speed and either way. False when not
    /// playing.
    @discardableResult
    func pause() -> Bool {
        guard isPlaying || player.rate != 0 else { return false }
        player.pause()
        return true
    }

    /// A loop's jump back while playing: the player seeks and plays on.
    /// Where the loop's turner is ready there is no seek, and no pause
    /// (`LoopTurner`): this is for the turns it isn't ready for, and a
    /// region drawn, moved or turned on under a playing player.
    /// Not `seek(to:)`, which pauses (the playhead is the master), nor the
    /// paused-seek queue, which is for scrubbing. The beat tick, the audio
    /// taps and the page turn follow the player's jump in time on their
    /// own; the playhead binds to the item again once the seek has landed
    /// (`playingJumps`).
    func jump(to time: CMTime) {
        currentTime = time
        turner.jumping()
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            guard finished else { return }
            Task { @MainActor in
                self?.playingJumps += 1
                self?.turner.jumped()
            }
        }
    }

    // MARK: Tape scrubbing

    @ObservationIgnored private var openTapeDials = 0

    /// Readies the tape scrubber on the playback device, at the playhead,
    /// for when its dial is grabbed. Each display's controls have a dial;
    /// the engine is there while any is.
    func openTape() {
        openTapeDials += 1
        tapeScrub.open(deviceUID: outputUID)
        tapeScrub.cue(currentTime.seconds)
    }

    /// Lets the tape scrubber's engine go, its last dial closed.
    func closeTape() {
        openTapeDials = max(openTapeDials - 1, 0)
        guard openTapeDials == 0 else { return }
        stopTape()
        tapeScrub.close()
    }

    /// Runs the tape at `rate` (times normal speed, backwards when
    /// negative, still at 0) while the dial is held. The playhead follows
    /// it.
    func scrubTape(rate: Double) {
        isHoldingTape = true
        if !isTapeScrubbing {
            if isPlaying {
                player.pause()
                tapeScrub.cue(player.currentTime().seconds)
            }
            isTapeScrubbing = true
            tapeFollower = Task { [weak self] in await self?.followTape() }
        }
        tapeScrub.setRate(rate)
    }

    /// Lets go of the dial: the tape comes to rest.
    func releaseTape() {
        isHoldingTape = false
        tapeScrub.setRate(0)
    }

    /// Moves the playhead to where the tape is, each screen refresh or so,
    /// until the dial is let go and the tape comes to rest; then onto the
    /// start of the frame it stopped in, where the tape is put too.
    private func followTape() async {
        while !Task.isCancelled {
            let time = held(CMTime(seconds: tapeScrub.position, preferredTimescale: 600_000))
            if !isHoldingTape, tapeScrub.isStopped {
                let frame = held(Self.frameRest(atSeconds: tapeScrub.position, frameRate: frameRate))
                tapeScrub.cue(frame.seconds)
                move(to: frame, playsGrain: false, exact: true)
                tapeFollower = nil
                isTapeScrubbing = false
                return
            }
            if CMTimeCompare(time, currentTime) != 0 { move(to: time, playsGrain: false) }
            try? await Task.sleep(for: .milliseconds(15))
        }
    }

    /// The start of the frame playing or the tape came to rest in, exactly on the
    /// timeline's frames: worked out in seconds and then cut to a tick, it
    /// fell just before every frame at 23.976 fps, so the exact seek showed
    /// the frame before the one the timecode named. A moment within a
    /// millionth of a frame of the next one is taken for it.
    nonisolated static func frameRest(atSeconds seconds: Double, frameRate: Double) -> CMTime {
        guard frameRate > 0, seconds.isFinite else { return CMTime(seconds: seconds.isFinite ? seconds : 0, preferredTimescale: 600_000) }
        let frame = Timeline.frameDuration(for: frameRate)
        let index = (seconds / frame.seconds + 1e-6).rounded(.down)
        guard abs(index) < Double(Int32.max) else { return CMTime(seconds: seconds, preferredTimescale: 600_000) }
        return CMTimeMultiply(frame, multiplier: Int32(index))
    }

    /// Whether `time` is in the frame the playhead is on.
    private func isInPlayheadsFrame(_ time: CMTime) -> Bool {
        guard frameRate > 0, time.isNumeric, currentTime.isNumeric else { return false }
        return Self.frameRest(atSeconds: time.seconds, frameRate: frameRate)
            == Self.frameRest(atSeconds: currentTime.seconds, frameRate: frameRate)
    }

    /// Stops the tape where it is, at once, for another move of the
    /// playhead.
    private func stopTape() {
        isHoldingTape = false
        tapeScrub.setRate(0)
        tapeFollower?.cancel()
        tapeFollower = nil
        isTapeScrubbing = false
    }
}
