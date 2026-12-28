import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import os

/// Clips' finished pictures (each put into the frame and run through its
/// stack and transitions, before it is drawn over what is below), drawn
/// into memory and kept for frames that would draw the same picture again,
/// least recently used going first once they pass a budget in bytes:
///
/// - **Trails.** A copy of a clip from `delay` earlier is the picture the
///   clip finished as `delay` earlier, which sequential playback and export
///   have just drawn. It is kept as it is drawn and taken for the copy.
/// - **Dragging a value.** A paused frame drawn again with new values
///   (`LiveFrameRenderer`) draws the same pictures for every clip but the
///   one being changed. A clip drawn the same way twice in a row is kept,
///   and the frames after take it rather than drawing it again.
/// - **Drawn ahead.** The viewer's playhead neighborhood drawn while it is
///   paused keeps every clip it can (`PlayheadPrerenderer`), for playback
///   and scrubbing there to take.
///
/// A picture is found by its `Recipe`: everything that decides it. A clip
/// whose picture depends on more than that (what is below it, another
/// picture, other moments of its footage) is never kept, nor one with
/// nothing done to it, which costs no more to draw than to take from here.
final class ClipPictureCache: @unchecked Sendable {
    /// When a picture drawn is kept.
    enum Keeping: Sendable {
        /// A clip with trails, for its copies in later frames.
        case trails
        /// Also a clip drawn the same way as the last time it was drawn, as
        /// when another clip's value is dragged.
        case steady
        /// Every clip that can be.
        case all
    }

    /// Everything that decides a clip's finished picture.
    struct Recipe: Equatable {
        /// Whose picture it is, and where.
        var clipID: UUID?
        var owner: UUID
        var layerID: UUID
        var url: URL
        var still: ObjectIdentifier?
        var base: CGAffineTransform
        /// The file time of the footage it is drawn from: the clip's at the
        /// frame being drawn, a trail copy's that long before. Nil for a
        /// still or a shape clip.
        var footage: CMTime?
        /// The moment a frame blend is mixed at, and the extra footage
        /// mixed in. A trail copy has neither.
        var blendMoment: CMTime?
        var nextFrame: TrackCopy?
        var echoes: [TrackCopy]
        var opticalFlow: Bool
        /// The stack and transitions at the moment it is drawn at.
        var resolved: ResolvedClip
        /// How it is placed in the timeline it is drawn into.
        var outerMatrix: CGAffineTransform
        var outerOpacity: Double
        var passesThrough: Bool
        var frameSize: CGSize
        var scale: CGSize
        var canvasMargin: Double
        var colorSpace: ProjectColorSpace
        /// Whether it is drawn as the viewer plays, which some looks draw
        /// less for, and whether at export's quality.
        var playing: Bool
        var fullQuality: Bool

        /// The clip, wherever it is drawn: the last recipe drawn for each is
        /// remembered, to see which clips stay the same.
        var clip: Clip { Clip(clipID: clipID, owner: owner, layerID: layerID, scale: scale) }

        fileprivate var slot: Slot {
            Slot(clip: clip, footage: footage.map { Int64(($0.seconds * 1_000_000).rounded()) })
        }
    }

    struct Clip: Hashable {
        var clipID: UUID?
        var owner: UUID
        var layerID: UUID
        var width: Double
        var height: Double

        init(clipID: UUID?, owner: UUID, layerID: UUID, scale: CGSize) {
            self.clipID = clipID
            self.owner = owner
            self.layerID = layerID
            width = scale.width
            height = scale.height
        }
    }

    /// Where recipes are filed: those that can match share one.
    fileprivate struct Slot: Hashable {
        var clip: Clip
        /// In microseconds.
        var footage: Int64?
    }

    private struct Entry {
        var recipe: Recipe
        var picture: CIImage
        var bytes: Int
        var used: UInt64
    }

    private struct State {
        var entries: [Slot: [Entry]] = [:]
        var bytes = 0
        var clock: UInt64 = 0
        var lastDrawn: [Clip: Recipe] = [:]
        var hits = 0
        var kept = 0
        var keptBytes = 0
        /// The clock as the last pass of drawing ahead began (`beginPass`).
        var passStart: UInt64?
    }

    /// How many bytes of pictures are kept before the least recently used go.
    let budget: Int
    /// How many now: the budget, but for a share of it while memory is short.
    var limit: Int { Int(Double(budget) * MemoryWatch.shared.share) }
    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    /// The viewer's budget: a sixteenth of the Mac's memory, at most 1 GB.
    /// Half floats take 8 bytes a pixel, so that is about 60 full HD pictures.
    static let viewerBudget = Int(min(UInt64(1 << 30), ProcessInfo.processInfo.physicalMemory / 16))

    init(budget: Int = ClipPictureCache.viewerBudget) {
        self.budget = max(0, budget)
        MemoryWatch.shared.add(self, relieve: { [weak self] relief in
            guard let self else { return }
            switch relief {
            case .empty: self.removeAll()
            case .trim(let share): self.trim(toFit: Int(Double(self.budget) * share))
            }
        })
    }

    /// The picture kept for `recipe`, if there is one.
    func picture(for recipe: Recipe) -> CIImage? {
        state.withLock { state in
            let slot = recipe.slot
            guard let index = state.entries[slot]?.firstIndex(where: { $0.recipe == recipe }) else { return nil }
            state.clock += 1
            state.entries[slot]?[index].used = state.clock
            state.hits += 1
            return state.entries[slot]?[index].picture
        }
    }

    /// Notes that `recipe` was drawn, and says whether its clip was drawn
    /// the same way the last time it was.
    func drawnAgain(_ recipe: Recipe) -> Bool {
        state.withLock { state in
            let same = state.lastDrawn[recipe.clip] == recipe
            state.lastDrawn[recipe.clip] = recipe
            return same
        }
    }

    /// `picture` drawn into memory over `canvas` (output pixels) and kept for
    /// `recipe`, returned as the kept picture; nil when it couldn't be
    /// drawn or is larger than all that may be kept, and the caller draws it
    /// as it is.
    func keep(_ picture: CIImage, for recipe: Recipe, within canvas: CGRect) -> CIImage? {
        let limit = limit
        guard let bytes = DrawnPicture.bytes(of: picture, within: canvas), bytes <= limit,
              let kept = DrawnPicture.drawn(picture, within: canvas)
        else { return nil }
        state.withLock { state in
            let slot = recipe.slot
            state.clock += 1
            var entries = state.entries[slot] ?? []
            if let index = entries.firstIndex(where: { $0.recipe == recipe }) {
                state.bytes -= entries[index].bytes
                entries.remove(at: index)
            }
            entries.append(Entry(recipe: recipe, picture: kept, bytes: bytes, used: state.clock))
            state.entries[slot] = entries
            state.bytes += bytes
            state.kept += 1
            state.keptBytes += bytes
            Self.evict(&state, toFit: limit)
        }
        return kept
    }

    /// Lets go of the least recently used pictures until the rest fit.
    private static func evict(_ state: inout State, toFit budget: Int) {
        while state.bytes > budget {
            var oldest: (slot: Slot, index: Int, used: UInt64)?
            for (slot, entries) in state.entries {
                for (index, entry) in entries.enumerated() where entry.used < oldest?.used ?? .max {
                    oldest = (slot, index, entry.used)
                }
            }
            guard let oldest else { return }
            remove(oldest.index, of: oldest.slot, from: &state)
        }
    }

    /// Says a pass of drawing ahead of the playhead begins, whose pictures
    /// are the last to go when memory is short (`trim`).
    func beginPass() {
        state.withLock { $0.passStart = $0.clock }
    }

    /// Lets go of pictures until the rest take `bytes` at most, for when
    /// memory is short: first those from before the last pass of drawing
    /// ahead, the least recently used first, then the pass's own from its
    /// end. By use alone the pass's first would go first, which are the
    /// frames at the playhead that play begins with.
    func trim(toFit bytes: Int) {
        state.withLock { state in
            guard state.bytes > bytes else { return }
            let start = state.passStart ?? .max
            let order = state.entries.flatMap { slot, entries in entries.map { (slot: slot, used: $0.used) } }
                .sorted { a, b in
                    let isBefore = (a.used <= start, b.used <= start)
                    if isBefore.0 != isBefore.1 { return isBefore.0 }
                    return isBefore.0 ? a.used < b.used : a.used > b.used
                }
            for entry in order where state.bytes > bytes {
                // No two are used at the same count of the clock.
                guard let index = state.entries[entry.slot]?.firstIndex(where: { $0.used == entry.used }) else { continue }
                Self.remove(index, of: entry.slot, from: &state)
            }
        }
    }

    private static func remove(_ index: Int, of slot: Slot, from state: inout State) {
        guard let gone = state.entries[slot]?.remove(at: index) else { return }
        state.bytes -= gone.bytes
        if state.entries[slot]?.isEmpty == true { state.entries[slot] = nil }
    }

    /// Lets go of every picture.
    func removeAll() {
        state.withLock { state in
            state.entries = [:]
            state.bytes = 0
            state.lastDrawn = [:]
            state.passStart = nil
        }
    }

    /// Pictures taken from here, pictures kept, the bytes kept now, and the
    /// bytes of every picture ever kept, which says how much a pass of
    /// drawing has added whatever went to make room.
    var counts: (hits: Int, kept: Int, bytes: Int, keptBytes: Int) {
        state.withLock { ($0.hits, $0.kept, $0.bytes, $0.keptBytes) }
    }
}
