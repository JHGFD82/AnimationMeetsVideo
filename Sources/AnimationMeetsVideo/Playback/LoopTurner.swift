import AVFoundation
import CoreMedia

/// Turns a playing loop back at its end without a pause: a second player,
/// with an item of its own playing the same, waits at the loop's start with
/// its first frames and sound decoded, and is set going for the very moment
/// the first reaches the loop's end. It is then the player (`turned`), and
/// the first goes back to the start to wait for the next turn, so two take
/// turns for as long as it loops (three for a loop under a second, whose
/// turns come faster than a player is readied). A seek back, as every turn
/// was before, throws away all the player had decoded, drawn and mixed
/// ahead, and playing stood still until it had done so again. See
/// docs/loop-region.md, "The turn", for what was measured, and why not a
/// queue of items in one player.
///
/// It takes the turns it had time to prepare (`isArmed`). For others, and
/// wherever `makeItem` gives none, the loop turns back by a seek, as its
/// owner's boundary observer does (`PlaybackLoop`, `BeatMatchSession`).
/// Nothing waits while nothing loops, so playing without a loop is as it
/// was.
@MainActor
final class LoopTurner {
    /// A player waiting for a turn.
    private final class Spare {
        let player: AVPlayer
        let item: AVPlayerItem
        /// At the start, with what it plays first decoded.
        var isReady = false
        var priming: Task<Void, Never>?
        /// What readying it waits on, to say where it stopped.
        var stage = "nothing"
        /// How long it may take to be ready, and what waits that long.
        let limit: Duration
        var watch: Task<Void, Never>?

        init(player: AVPlayer, item: AVPlayerItem, limit: Duration) {
            self.player = player
            self.item = item
            self.limit = limit
        }

        func stopPriming() {
            priming?.cancel()
            watch?.cancel()
            priming = nil
            watch = nil
        }
    }

    /// A new item playing just what the player's does, or nil where a
    /// second one can't be had or costs too much.
    var makeItem: () -> AVPlayerItem? = { nil }
    /// A turn was taken: the owner's player is this one from now on, near
    /// the start and playing. What watched the old one is to watch it.
    var turned: (AVPlayer) -> Void = { _ in }
    /// The next player didn't start for a turn. The loop's owner seeks
    /// back instead, and every turn is a seek's from then on.
    var failed: () -> Void = {}
    /// The stretch whose next turn is taken without a seek, as that
    /// changes; nil while the next is a seek's.
    var armedChanged: (CMTimeRange?) -> Void = { _ in }

    /// The stretch that repeats, or nil while none does.
    private(set) var range: CMTimeRange?
    /// Whether the next player is set going for the loop's end.
    var isArmed: Bool { armed != nil }
    /// How many turns were taken, for tests.
    private(set) var turns = 0
    /// The items of the players waiting, for tests.
    var waiting: [AVPlayerItem] { spares.map(\.item) }
    /// Decodes what a player at the start plays first. Tests stand in for
    /// one that never returns with it.
    var preroll: @MainActor (AVPlayer) async -> Void = { _ = await $0.preroll(atRate: 1) }
    /// How long a player may take to be ready before another is made in
    /// its place, which may take twice that, and so on: one only slow, on
    /// a heavy timeline, gets its time.
    var primeLimit = Duration.seconds(3)

    /// The player that plays now.
    private(set) var player: AVPlayer
    /// Its item as last known, to tell one put in its place.
    private weak var current: AVPlayerItem?
    private var spares: [Spare] = []
    /// The one set going, and the host time it starts at.
    private var armed: (spare: Spare, starts: CMTime)? {
        didSet { if (armed == nil) != (oldValue == nil) { armedChanged(armed == nil ? nil : range) } }
    }
    /// While the player is on its way elsewhere (`jumping`), when the loop
    /// ends isn't known.
    private var isJumping = false
    private var making: Task<Void, Never>?
    private var arming: Task<Void, Never>?
    private var turning: Task<Void, Never>?
    private var redrawing: Task<Void, Never>?

    /// How long after playing or the loop starts an item is made, so
    /// making it doesn't slow down playing starting.
    static let settle: Duration = .milliseconds(400)
    /// How long before the loop's end it is made: enough to open and fill
    /// it, while a long loop doesn't hold a second item for all its length.
    static let lead = 4.0
    /// How long before the end the next player is set going: late, so a
    /// stall or a change of speed before then doesn't put it off.
    static let armLead = 0.5
    /// Closer to the end than this, the turn is the seek's.
    static let margin = 0.03

    init(player: AVPlayer) {
        self.player = player
        // Every player here gets its turn to be started at a set time,
        // which raises without this.
        player.automaticallyWaitsToMinimizeStalling = false
    }

    /// How many players wait for a loop playing for `seconds`: one is
    /// enough where there is time to send back the last before the next
    /// turn.
    static func waitingCount(forSeconds seconds: Double) -> Int { seconds >= 1 ? 1 : 2 }

    private static var now: CMTime { CMClockGetTime(CMClockGetHostTimeClock()) }

    // MARK: The stretch

    /// Takes the turns of `range` from now on, or none.
    func loop(over range: CMTimeRange?) {
        guard range != self.range else { return }
        letGo()
        self.range = range
        start()
    }

    /// Lets the waiting players go before the player's item is replaced:
    /// `itemChanged` then starts over beside the new one.
    func letGo() {
        making?.cancel()
        redrawing?.cancel()
        making = nil
        redrawing = nil
        isJumping = false
        disarm()
        for spare in spares {
            spare.stopPriming()
            spare.player.replaceCurrentItem(with: nil)
        }
        spares = []
        current = nil
    }

    private func start() {
        guard range != nil else { return }
        current = player.currentItem
        making = Task { [weak self] in
            try? await Task.sleep(for: Self.settle)
            while !Task.isCancelled, let left = self?.secondsLeft {
                guard left > Self.lead else {
                    self?.make()
                    return
                }
                try? await Task.sleep(for: .seconds(left - Self.lead))
            }
        }
    }

    /// How long until the loop's end at the speed it plays at.
    private var secondsLeft: Double? {
        guard let range else { return nil }
        let left = CMTimeSubtract(range.end, player.currentTime())
        return left.isNumeric ? left.seconds / speed : 0
    }

    private var speed: Double { max(Double(abs(player.rate)), 0.1) }

    /// The player's item was replaced by its owner: it starts over.
    func itemChanged() {
        guard range != nil, player.currentItem !== current else { return }
        letGo()
        start()
    }

    // MARK: Waiting

    private func make() {
        guard let range, spares.isEmpty, player.currentItem != nil else { return }
        for _ in 0..<Self.waitingCount(forSeconds: range.duration.seconds / speed) {
            guard makeSpare(limit: primeLimit) else { return }
        }
    }

    /// Has one more player wait, given `limit` to be ready. False where no
    /// item is to be had.
    private func makeSpare(limit: Duration) -> Bool {
        guard let item = makeItem() else { return false }
        let next = AVPlayer(playerItem: item)
        // As in `init`.
        next.automaticallyWaitsToMinimizeStalling = false
        let spare = Spare(player: next, item: item, limit: limit)
        spares.append(spare)
        matchSound()
        prime(spare)
        return true
    }

    /// `spare` wasn't ready in its time: another waits in its place.
    /// Without one, every turn from then on was a seek's (F251 in
    /// docs/code-review-notes.md).
    private func replace(_ spare: Spare) {
        guard range != nil, armed?.spare !== spare, spares.contains(where: { $0 === spare }) else { return }
        NSLog("Loop: the next player wasn't ready after %@, waiting on %@; making another", "\(spare.limit)", spare.stage)
        spares.removeAll { $0 === spare }
        spare.stopPriming()
        spare.player.replaceCurrentItem(with: nil)
        _ = makeSpare(limit: spare.limit * 2)
    }

    /// Has the waiting players play as loud and out of the same device as
    /// the player, after either changes.
    func matchSound() {
        for spare in spares {
            let next = spare.player
            if next.volume != player.volume { next.volume = player.volume }
            if next.audioOutputDeviceUniqueID != player.audioOutputDeviceUniqueID {
                next.audioOutputDeviceUniqueID = player.audioOutputDeviceUniqueID
            }
        }
    }

    /// Sends `spare` to the start and has it decode what it plays first.
    private func prime(_ spare: Spare) {
        guard let range else { return }
        spare.isReady = false
        spare.stopPriming()
        spare.item.forwardPlaybackEndTime = .invalid
        spare.watch = Task { [weak self] in
            try? await Task.sleep(for: spare.limit)
            guard !Task.isCancelled, !spare.isReady else { return }
            self?.replace(spare)
        }
        let preroll = preroll
        spare.priming = Task { [weak self] in
            let next = spare.player
            spare.stage = "its item"
            for _ in 0..<1000 where next.status == .unknown || spare.item.status == .unknown {
                guard !Task.isCancelled else { return }
                try? await Task.sleep(for: .milliseconds(10))
            }
            guard !Task.isCancelled else { return }
            spare.stage = "its seek"
            _ = await next.seek(to: range.start, toleranceBefore: .zero, toleranceAfter: .zero)
            // A preroll of a player not ready, or playing, raises.
            guard !Task.isCancelled else { return }
            spare.stage = "a state to preroll in (rate \(next.rate), status \(next.status.rawValue), \(spare.item.status.rawValue))"
            guard next.rate == 0, next.status == .readyToPlay, spare.item.status == .readyToPlay else { return }
            spare.stage = "its preroll"
            await preroll(next)
            guard !Task.isCancelled else { return }
            spare.stage = "nothing"
            spare.isReady = true
            spare.watch?.cancel()
            self?.arm()
        }
    }

    // MARK: The turn

    /// Sets the next player going for the loop's end, once one is ready and
    /// the end is near.
    private func arm() {
        arming?.cancel()
        arming = nil
        guard armed == nil, !isJumping, let range, let left = secondsLeft, let item = player.currentItem, item === current,
              let spare = spares.first(where: \.isReady)
        else { return }
        guard let timebase = item.timebase, CMTimebaseGetRate(timebase) > 0 else { return arm(in: 0.05) }
        guard left <= Self.armLead else { return arm(in: left - Self.armLead + 0.05) }
        guard left > Self.margin else { return }
        // It falls silent at the end by itself, however late this hears of
        // it, and isn't paused there, so one found paused was paused by
        // someone (`turn`).
        item.forwardPlaybackEndTime = range.end
        player.actionAtItemEnd = .none
        let starts = CMSyncConvertTime(range.end, from: timebase, to: CMClockGetHostTimeClock())
        spare.player.setRate(player.rate, time: range.start, atHostTime: starts)
        armed = (spare, starts)
        turning = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, CMTimeSubtract(starts, Self.now).seconds)), tolerance: .zero)
            guard !Task.isCancelled else { return }
            self?.turn()
        }
    }

    private func arm(in seconds: Double) {
        arming = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(seconds, 0.01)))
            guard !Task.isCancelled else { return }
            self?.arm()
        }
    }

    /// Calls off the next turn; the player set going for it goes back.
    private func disarm() {
        arming?.cancel()
        arming = nil
        turning?.cancel()
        turning = nil
        if player.actionAtItemEnd != .pause { player.actionAtItemEnd = .pause }
        if let item = player.currentItem, item.forwardPlaybackEndTime.isValid { item.forwardPlaybackEndTime = .invalid }
        guard let spare = armed?.spare else { return }
        armed = nil
        spare.player.pause()
        prime(spare)
    }

    /// The player's speed changed while it plays: when the loop ends is
    /// worked out again.
    func speedChanged() {
        guard range != nil else { return }
        disarm()
        arm()
    }

    /// The player is seeking while it plays; `jumped` once it is there.
    func jumping() {
        guard range != nil else { return }
        isJumping = true
        disarm()
    }

    func jumped() {
        guard isJumping else { return }
        isJumping = false
        arm()
    }

    /// The loop's end is here, and the next player has just started.
    private func turn() {
        guard let spare = armed?.spare else { return }
        // Paused in the last moment: that is heard of next, and lets the
        // one started go.
        guard player.timeControlStatus != .paused else { return }
        guard spare.player.timeControlStatus != .paused else {
            NSLog("Loop: the next player didn't start; seeking back from now on")
            letGo()
            failed()
            return
        }
        let last = player
        let lastItem = current
        spares.removeAll { $0 === spare }
        player = spare.player
        current = spare.item
        turns += 1
        turned(player)
        armed = nil
        turning = nil
        last.pause()
        last.actionAtItemEnd = .pause
        if let lastItem {
            let next = Spare(player: last, item: lastItem, limit: primeLimit)
            spares.append(next)
            matchSound()
            prime(next)
        }
        arm()
    }

    /// The loop's end is reached: whether the turn is taken here.
    func takesTurn() -> Bool { isArmed }

    /// Where it stands, for a test that waited for it in vain.
    var summary: String {
        func text(_ player: AVPlayer) -> String {
            "[status \(player.currentItem?.status.rawValue ?? -1) at \(player.currentTime().seconds) rate \(player.rate)"
                + (player.currentItem?.error.map { " \($0)" } ?? "") + "]"
        }
        return "range \(range.map { "\($0.start.seconds)-\($0.end.seconds)" } ?? "none"), armed \(isArmed), turns \(turns), "
            + "left \(secondsLeft ?? -1), jumping \(isJumping), known item \(current === player.currentItem), playing \(text(player)), "
            + "waiting \(spares.map { text($0.player) + ($0.isReady ? " ready" : " waiting on \($0.stage)") })"
    }

    // MARK: What they draw

    /// The project's values changed: a waiting item may have drawn its
    /// first frames already, and draws them again once the changes pause.
    /// Not right before a turn, which it would hold up.
    func redrawWaiting() {
        guard !spares.isEmpty else { return }
        redrawing?.cancel()
        redrawing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled, let self else { return }
            for spare in spares where spare !== armed?.spare {
                if let copy = spare.item.videoComposition?.mutableCopy() as? AVVideoComposition { spare.item.videoComposition = copy }
            }
        }
    }

    /// Has the waiting items draw with `videoComposition`, as the player's
    /// was just given.
    func draw(with videoComposition: AVVideoComposition?) {
        for spare in spares { spare.item.videoComposition = videoComposition }
    }
}
