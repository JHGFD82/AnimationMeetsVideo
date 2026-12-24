import AVFoundation
import CoreMedia

/// Turns a playing loop back at its end without a pause: a copy of the
/// player's item waits behind it in the queue, already at the loop's
/// start, and the player goes on to it as the loop's end is reached. A
/// seek back, as every turn was before, throws away all the player had
/// decoded, drawn and mixed ahead, and playing stood still until it had
/// done so again. The item that ended is sent back to the start and waits
/// for the next turn, so two items take turns for as long as it loops
/// (three for a loop under a second, whose turns come faster than an item
/// is readied). See docs/loop-region.md, "The turn".
///
/// It only ever takes a turn it is ready for (`isArmed`). Until then, and
/// wherever `makeItem` gives none, the loop turns back by a seek, as its
/// owner's boundary observer does (`PlaybackLoop`, `BeatMatchSession`).
/// Nothing waits while nothing loops, so playing without a loop is as it
/// was.
@MainActor
final class LoopTurner {
    /// A new item playing just what the player's does, or nil where a
    /// second one can't be had or costs too much.
    var makeItem: () -> AVPlayerItem? = { nil }
    /// A turn was taken: the player is on another item, near the start.
    var turned: () -> Void = {}
    /// It was ready for a turn the player didn't take. The loop's owner
    /// seeks back instead, and every turn is a seek's from then on.
    var failed: () -> Void = {}
    /// The stretch whose next turn is taken without a seek, as that
    /// changes; nil while the next is a seek's.
    var armedChanged: (CMTimeRange?) -> Void = { _ in }

    /// The stretch that repeats, or nil while none does.
    private(set) var range: CMTimeRange?
    /// Whether the next turn is taken here, rather than by a seek.
    private(set) var isArmed = false {
        didSet { if isArmed != oldValue { armedChanged(isArmed ? range : nil) } }
    }
    /// How many turns were taken, for tests.
    private(set) var turns = 0
    /// The items behind the player's, the next one first.
    private(set) var waiting: [AVPlayerItem] = []

    private let player: AVQueuePlayer
    /// Those waiting that are at the start and can play.
    private var ready: Set<ObjectIdentifier> = []
    /// The player's item as last known, to tell a turn from an item put
    /// in its place.
    private weak var current: AVPlayerItem?
    /// Bumped whenever the items waiting are let go, so what was started
    /// for them stops.
    private var generation = 0
    private var making: Task<Void, Never>?
    private var redrawing: Task<Void, Never>?

    /// How long after playing or the loop starts an item is made, so
    /// making it doesn't slow down playing starting.
    static let settle: Duration = .milliseconds(400)
    /// How long before the loop's end it is made: enough to open and fill
    /// it, while a long loop doesn't hold a second item for all its length.
    static let lead = 4.0
    /// Closer to the end than this, an item just readied waits for the
    /// turn after: this one is the seek's.
    static let margin = 0.05
    /// How long after the end a turn may take before it is given up on.
    static let patience: Duration = .milliseconds(500)

    init(player: AVQueuePlayer) {
        self.player = player
        // A queue goes on to its next item by default, and lets its last
        // go at its end; an item is to stay where it ended, as in a plain
        // player, unless another waits.
        player.actionAtItemEnd = .pause
    }

    /// How many items wait for a loop playing for `seconds`: one is enough
    /// where there is time to send back the last before the next turn.
    static func waitingCount(forSeconds seconds: Double) -> Int { seconds >= 1 ? 1 : 2 }

    // MARK: The stretch

    /// Takes the turns of `range` from now on, or none.
    func loop(over range: CMTimeRange?) {
        guard range != self.range else { return }
        letGo()
        self.range = range
        start()
    }

    /// Lets the waiting items go before the player's is replaced:
    /// `itemChanged` then starts over behind the new one.
    func letGo() {
        generation += 1
        making?.cancel()
        making = nil
        redrawing?.cancel()
        redrawing = nil
        isArmed = false
        player.actionAtItemEnd = .pause
        if let item = player.currentItem, item.forwardPlaybackEndTime.isValid { item.forwardPlaybackEndTime = .invalid }
        for item in waiting where item !== player.currentItem { player.remove(item) }
        waiting = []
        ready = []
        current = nil
    }

    private func start() {
        guard range != nil else { return }
        current = player.currentItem
        let generation = generation
        making = Task { [weak self] in
            try? await Task.sleep(for: Self.settle)
            while !Task.isCancelled, let wait = self?.wait(in: generation) {
                guard wait > 0 else {
                    self?.make()
                    return
                }
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    /// How long until the items should be made; nil once they are no
    /// longer wanted.
    private func wait(in generation: Int) -> Double? {
        guard generation == self.generation, let left = secondsLeft else { return nil }
        return max(0, left - Self.lead)
    }

    /// How long until the loop's end at the speed it plays at.
    private var secondsLeft: Double? {
        guard let range else { return nil }
        let left = CMTimeSubtract(range.end, player.currentTime())
        return left.isNumeric ? left.seconds / speed : 0
    }

    private var speed: Double { max(Double(abs(player.rate)), 0.1) }

    private func make() {
        guard let range, waiting.isEmpty, player.currentItem != nil else { return }
        for _ in 0..<Self.waitingCount(forSeconds: range.duration.seconds / speed) {
            guard let item = makeItem() else { return }
            enqueue(item)
        }
    }

    // MARK: Items

    /// Sends `item` to the start, last in the queue, and arms the next turn
    /// once it is there.
    private func enqueue(_ item: AVPlayerItem) {
        guard let range else { return }
        item.forwardPlaybackEndTime = .invalid
        // Before it goes in, so its first pictures are the start's. With
        // no completion handler, which an item not yet ready refuses.
        send(item, to: range.start)
        guard player.canInsert(item, after: nil) else { return }
        player.insert(item, after: nil)
        waiting.append(item)
        // A queue that is to pause at its item's end may never prepare the
        // next one. The item playing has no end time until the turn is
        // armed, so this can end it no sooner.
        player.actionAtItemEnd = .advance
        let generation = generation
        Task { [weak self] in
            // Ten seconds, after which turns stay seeks.
            for _ in 1...1000 {
                try? await Task.sleep(for: .milliseconds(10))
                guard let self, self.generation == generation, item.status != .failed else { return }
                guard item.status == .readyToPlay else { continue }
                // Sent again now it is ready: the first can have been lost.
                item.seek(to: range.start, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak item] finished in
                    guard finished else { return }
                    Task { @MainActor in
                        guard let self, let item, self.generation == generation else { return }
                        self.ready.insert(ObjectIdentifier(item))
                        self.arm()
                    }
                }
                return
            }
        }
    }

    private func send(_ item: AVPlayerItem, to time: CMTime) {
        item.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: nil)
    }

    /// Has the player go on to the next item at the loop's end, if one is
    /// ready and there is still time. Asked again once a seek back lands.
    func arm() {
        guard let range, !isArmed, let next = waiting.first, ready.contains(ObjectIdentifier(next)),
              let item = player.currentItem, item === current,
              let left = secondsLeft, left > Self.margin
        else { return }
        item.forwardPlaybackEndTime = range.end
        isArmed = true
    }

    /// The player is on another item: a turn, or an item swapped in, behind
    /// which it starts over.
    func itemChanged() {
        guard range != nil, player.currentItem !== current else { return }
        guard let item = player.currentItem, let index = waiting.firstIndex(where: { $0 === item }) else {
            letGo()
            start()
            return
        }
        // More than one went by if this is heard late.
        let done = [current].compactMap { $0 } + waiting[..<index]
        waiting.removeFirst(index + 1)
        ready.remove(ObjectIdentifier(item))
        for item in done { ready.remove(ObjectIdentifier(item)) }
        current = item
        // With none left waiting, it stays at its end as a plain player.
        if waiting.isEmpty { player.actionAtItemEnd = .pause }
        turns += 1
        turned()
        isArmed = false
        arm()
        for item in done { enqueue(item) }
    }

    /// Whether the player's item is one that waited: a turn it has taken
    /// that `itemChanged` hasn't yet heard of.
    var isMidTurn: Bool {
        guard let item = player.currentItem else { return false }
        return waiting.contains { $0 === item }
    }

    /// The loop's end is reached: whether the turn is taken here. If the
    /// player then doesn't go on, it is given up on (`failed`).
    func takesTurn() -> Bool {
        guard isArmed else { return false }
        let generation = generation, turns = turns
        Task { [weak self] in
            try? await Task.sleep(for: Self.patience)
            guard let self, self.generation == generation, self.turns == turns, !self.isMidTurn,
                  let left = self.secondsLeft, left < Self.margin
            else { return }
            NSLog("Loop: the player didn't go on to the next item; seeking back from now on")
            self.letGo()
            self.failed()
        }
        return true
    }

    /// Where it stands, for a test that waited for it in vain.
    var summary: String {
        func text(_ item: AVPlayerItem) -> String {
            "status \(item.status.rawValue) at \(item.currentTime().seconds)\(ready.contains(ObjectIdentifier(item)) ? " ready" : "")"
                + (item.error.map { " \($0)" } ?? "")
        }
        return "range \(range.map { "\($0.start.seconds)-\($0.end.seconds)" } ?? "none"), armed \(isArmed), turns \(turns), "
            + "rate \(player.rate), left \(secondsLeft ?? -1), making \(making != nil), known item \(current === player.currentItem), "
            + "playing [\(player.currentItem.map(text) ?? "nothing")], waiting \(waiting.map(text)), queue \(player.items().count)"
    }

    // MARK: What they draw

    /// The project's values changed: a waiting item may have drawn its
    /// first frames already, and draws them again once the changes pause.
    /// Not right before a turn, which it would hold up.
    func redrawWaiting() {
        guard !waiting.isEmpty else { return }
        redrawing?.cancel()
        redrawing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled, let self, let left = self.secondsLeft, left > 0.5 else { return }
            for item in self.waiting {
                if let copy = item.videoComposition?.mutableCopy() as? AVVideoComposition { item.videoComposition = copy }
            }
        }
    }

    /// Has the waiting items draw with `videoComposition`, as the player's
    /// was just given.
    func draw(with videoComposition: AVVideoComposition?) {
        for item in waiting { item.videoComposition = videoComposition }
    }
}
