import CoreMedia
import CryptoKit
import Foundation
import os

// Which frames the finished renders hold, so a piece none was made for is
// played from the ones that have some of its frames, and only the rest is
// rendered (see docs/rendering.md, "Render cache").

/// A hash of everything that decides one frame, wherever in a timeline or
/// a piece it is: two frames with the same look the same.
struct FrameKey: Hashable, Sendable {
    let high: UInt64
    let low: UInt64

    static let byteCount = 16

    init(high: UInt64, low: UInt64) {
        self.high = high
        self.low = low
    }

    /// From what every frame of a piece shares and what is this one's own.
    init(shared: SHA256.Digest, own: String) {
        var hash = SHA256()
        shared.withUnsafeBytes { hash.update(bufferPointer: $0) }
        hash.update(data: Data(own.utf8))
        self = hash.finalize().withUnsafeBytes { Self.read($0, at: 0) }
    }

    private static func read(_ bytes: UnsafeRawBufferPointer, at offset: Int) -> FrameKey {
        FrameKey(
            high: UInt64(bigEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt64.self)),
            low: UInt64(bigEndian: bytes.loadUnaligned(fromByteOffset: offset + 8, as: UInt64.self))
        )
    }

    /// As the file beside a render keeps them, one after another.
    static func data(_ keys: [FrameKey]) -> Data {
        var data = Data(capacity: keys.count * byteCount)
        for key in keys {
            for half in [key.high, key.low] { withUnsafeBytes(of: half.bigEndian) { data.append(contentsOf: $0) } }
        }
        return data
    }

    /// Nil for a file that isn't whole.
    static func keys(in data: Data) -> [FrameKey]? {
        guard !data.isEmpty, data.count.isMultiple(of: byteCount) else { return nil }
        return data.withUnsafeBytes { bytes in
            stride(from: 0, to: bytes.count, by: byteCount).map { read(bytes, at: $0) }
        }
    }
}

/// Part of a finished render that a piece plays: from `frame` of it on.
struct RenderPart: Equatable, Sendable {
    var render: String
    var frame: Int
}

/// The frames of a package's finished renders, by what they show. Read
/// from the files beside the renders, each once.
final class RenderFrames: Sendable {
    /// A run of a piece's frames, and the render that has them, if any.
    struct Run: Equatable {
        var frames: Range<Int>
        var part: RenderPart?
    }

    private struct State {
        var renders: [String: [FrameKey]] = [:]
        /// Those with no file of their frames beside them, or a broken one.
        var unknown: Set<String> = []
        var places: [FrameKey: [RenderPart]] = [:]
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    private static let byFolder = OSAllocatedUnfairLock(initialState: [String: RenderFrames]())

    /// The one for the renders in `folder`, which every window's builds share.
    static func of(_ folder: URL) -> RenderFrames {
        byFolder.withLock { all in
            let path = folder.standardizedFileURL.path
            if let frames = all[path] { return frames }
            let frames = RenderFrames()
            all[path] = frames
            return frames
        }
    }

    /// Takes the renders `finished` in `cache` now: reads the frames of
    /// those not known yet, and forgets those gone.
    func update(finished: Set<String>, in cache: RenderCache) {
        let (gone, new) = state.withLock { state in
            (Set(state.renders.keys).union(state.unknown).subtracting(finished),
             finished.filter { state.renders[$0] == nil && !state.unknown.contains($0) })
        }
        let read = new.map { ($0, cache.frames(of: $0)) }
        state.withLock { state in
            for key in gone {
                state.unknown.remove(key)
                for frame in Set(state.renders.removeValue(forKey: key) ?? []) {
                    state.places[frame]?.removeAll { $0.render == key }
                    if state.places[frame]?.isEmpty == true { state.places[frame] = nil }
                }
            }
            for (key, frames) in read {
                if let frames { Self.add(frames, of: key, to: &state) } else { state.unknown.insert(key) }
            }
        }
    }

    /// Notes the frames of a finished render that has no file of them: one
    /// made before they were kept.
    func note(_ frames: [FrameKey], of key: String, in cache: RenderCache) {
        let isNew = state.withLock { state in
            guard state.unknown.remove(key) != nil else { return false }
            Self.add(frames, of: key, to: &state)
            return true
        }
        if isNew { cache.keep(frames, of: key) }
    }

    private static func add(_ frames: [FrameKey], of key: String, to state: inout State) {
        guard state.renders[key] == nil else { return }
        state.renders[key] = frames
        for (index, frame) in frames.enumerated() {
            // A frame held for a while is in a render many times over; the
            // first is enough to play it from.
            if state.places[frame]?.last?.render == key { continue }
            state.places[frame, default: []].append(RenderPart(render: key, frame: index))
        }
    }

    /// `frames` in runs, each as long as one render has them in that order,
    /// and the runs between that none has. Nil when none has any.
    func runs(of frames: [FrameKey]) -> [Run]? {
        state.withLock { state in
            var runs: [Run] = []
            var missing = 0, index = 0
            func endMissing() {
                if missing < index { runs.append(Run(frames: missing..<index, part: nil)) }
            }
            while index < frames.count {
                var best: (part: RenderPart, count: Int)?
                for part in state.places[frames[index]] ?? [] {
                    guard let held = state.renders[part.render] else { continue }
                    var count = 1
                    while index + count < frames.count, part.frame + count < held.count, held[part.frame + count] == frames[index + count] { count += 1 }
                    // The same one of equals at every build, so the viewer's
                    // item and the plan agree.
                    if best.map({ count > $0.count || count == $0.count && part.render < $0.part.render }) ?? true { best = (part, count) }
                }
                guard let best else { index += 1; continue }
                endMissing()
                runs.append(Run(frames: index..<(index + best.count), part: best.part))
                index += best.count
                missing = index
            }
            endMissing()
            return runs.contains { $0.part != nil } ? runs : nil
        }
    }
}

extension DrawClip {
    /// The moments besides `time` that drawing the clip then draws it, or
    /// what is in it, at: across the shutter, and those its trails, echoes
    /// and looks back or ahead take.
    func otherMoments(at time: CMTime) -> [CMTime] {
        var moments: [CMTime] = []
        if stack.shutter.motionBlur != nil {
            let open = stack.frameDuration > .zero ? stack.frameDuration : CMTime(value: 1, timescale: 24)
            let half = CMTimeMultiplyByRatio(open, multiplier: 1, divisor: 2)
            moments += [CMTimeSubtract(time, half), CMTimeAdd(time, half)]
        }
        if case .media(let media) = content {
            let copies = media.trails + media.echoes + media.moments + [media.nextFrame, media.ahead].compactMap { $0 }
            moments += copies.map { stack.moment($0.delay, before: time) }
        }
        return moments
    }
}
