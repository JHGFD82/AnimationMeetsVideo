import AVFoundation
import CoreMedia
import Foundation

/// The timeline's frames around a paused playhead, kept in memory at a
/// reduced size, so scrubbing back and forth over that stretch shows them
/// at once instead of waiting on the player's seeks (docs/rendering.md,
/// "Scrub cache"). Long-GOP footage seeks slowly but reads quickly in
/// order, so the stretch is read in order through the player's own video
/// composition (`AVAssetReaderVideoCompositionOutput`), drawn by the
/// same compositor, at most `longestSide` pixels across.
///
/// It starts once the player has rested (`settleSeconds`), reads what it
/// doesn't hold from the playhead to `aheadSeconds` after it, then from
/// `behindSeconds` before it, and keeps
/// at most `budget` bytes, letting go of the frames furthest from where it
/// last rested first. Moving the playhead stops the reading but keeps the
/// frames; play stops it too; a new item or an edit lets go of them all
/// (`reset`). It waits while the Mac is hot or in Low Power Mode, and for a
/// while after a warning that memory is short (`MemoryWatch`).
@MainActor
final class ScrubCache {
    /// The widest a kept frame is, in pixels.
    static let longestSide = 640.0
    /// The most the frames take: a thirty-second of the Mac's memory, at
    /// most 384 MB, about seven seconds of 16:9 at 60 fps.
    static let budget = Int(min(UInt64(384 << 20), ProcessInfo.processInfo.physicalMemory / 32))

    var settleSeconds = 0.4
    var behindSeconds = 3.0
    var aheadSeconds = 6.0

    private var frames: [Int: CVPixelBuffer] = [:]
    private(set) var keptBytes = 0
    private var frameRate = 0.0
    /// Where it last rested, as a frame, which the furthest frames are
    /// let go from.
    private var center = 0
    /// Bumped by `reset`, so a reading of what was there before keeps
    /// nothing.
    private var generation = 0
    private var task: Task<Void, Never>?

    /// How many frames it holds, for tests.
    var count: Int { frames.count }

    init() {
        // Read again the next time the player rests.
        MemoryWatch.shared.add(self, relieve: { [weak self] relief in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch relief {
                case .empty: self.reset(frameRate: self.frameRate)
                case .trim(let share): self.trim(toFit: Int(Double(Self.budget) * share))
                }
            }
        })
    }

    /// Lets go of every frame: the timeline it read is gone or changed.
    func reset(frameRate: Double) {
        cancel()
        generation += 1
        frames.removeAll()
        keptBytes = 0
        self.frameRate = frameRate
    }

    /// Stops reading, and lets go of the frames furthest from where the
    /// playhead last rested until the rest take `bytes` at most, for when
    /// memory is short.
    func trim(toFit bytes: Int) {
        cancel()
        guard keptBytes > bytes else { return }
        for index in frames.keys.sorted(by: { abs($0 - center) > abs($1 - center) }) where keptBytes > bytes {
            if let dropped = frames.removeValue(forKey: index) { keptBytes -= CVPixelBufferGetDataSize(dropped) }
        }
    }

    /// Stops reading; what was read stays.
    func cancel() {
        task?.cancel()
        task = nil
    }

    /// The kept frame shown at `time`, if there is one.
    func frame(at time: CMTime) -> CVPixelBuffer? {
        guard frameRate > 0, time.isNumeric else { return nil }
        return frames[index(of: time.seconds)]
    }

    /// The frame showing at `seconds`: the last to start by then.
    private func index(of seconds: Double) -> Int {
        Self.index(of: seconds, frameRate: frameRate)
    }

    /// The frame showing at `seconds` at `frameRate`, counted in the
    /// timeline's exact frames. Counted in the typed rate, 23.976 rather
    /// than 24000/1001, frame k's own time fell under k - 1, so a look-up
    /// between frames found the next frame (F97).
    static func index(of seconds: Double, frameRate: Double) -> Int {
        let frame = Timeline.frameDuration(for: frameRate).seconds
        let index = (seconds / frame + 1e-6).rounded(.down)
        return index.isFinite ? Int(index.clamped(between: -Double(Int32.max), and: Double(Int32.max))) : 0
    }

    /// The scale a timeline `size` big is read at.
    static func scale(for size: CGSize) -> Double {
        min(1, longestSide / max(Double(max(size.width, size.height)), 1))
    }

    /// Starts reading around `time` from `composition` drawn by
    /// `videoComposition` (the player's, at the scale it is read at), in
    /// `pixelFormat`, after `settleSeconds` and once `others` has returned,
    /// which is what else draws while the player rests. Only the frames it
    /// doesn't hold, from the playhead on first (`missing`).
    func fill(
        composition: AVComposition, videoComposition: AVVideoComposition, pixelFormat: OSType, around time: CMTime,
        after others: @MainActor @escaping () async -> Void = {}
    ) {
        cancel()
        guard frameRate > 0, time.isNumeric, composition.duration.isNumeric else { return }
        center = index(of: time.seconds)
        let frame = Timeline.frameDuration(for: frameRate)
        // The last frame to start before the end.
        let last = index(of: composition.duration.seconds - 0.5 * frame.seconds)
        let first = max(0, index(of: time.seconds - behindSeconds))
        let wanted = min(last, index(of: time.seconds + aheadSeconds))
        guard wanted >= first else { return }
        let generation = generation
        let settle = max(settleSeconds, MemoryWatch.shared.quietLeft)
        let end = composition.duration
        let handed = HandedOver(value: (composition, videoComposition))
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(settle))
            guard !Task.isCancelled else { return }
            await others()
            guard !Task.isCancelled, Self.machineIsFree, let runs = self?.missing(from: first, to: wanted) else { return }
            for run in runs {
                guard !Task.isCancelled else { return }
                let range = CMTimeRange(
                    start: CMTimeMultiply(frame, multiplier: Int32(run.lowerBound)),
                    end: CMTimeMinimum(end, CMTimeMultiply(frame, multiplier: Int32(run.upperBound + 1)))
                )
                await Self.read(range, of: handed, pixelFormat: pixelFormat) { buffer, at in
                    guard let self, self.generation == generation else { return false }
                    return self.keep(buffer, at: at)
                }
            }
        }
    }

    /// The runs of frames from `first` to `last` it doesn't hold, in the
    /// order they are read.
    private func missing(from first: Int, to last: Int) -> [ClosedRange<Int>] {
        Self.missing(from: first, to: last, around: center) { frames[$0] != nil }
    }

    /// Those from `center` on first, nearest first, then those before it,
    /// nearest first. A few frames held between two missing are read again
    /// with them: starting another read costs more, since footage is read
    /// from its last key frame.
    static func missing(from first: Int, to last: Int, around center: Int, isHeld: (Int) -> Bool) -> [ClosedRange<Int>] {
        func runs(_ frames: ClosedRange<Int>) -> [ClosedRange<Int>] {
            var runs: [ClosedRange<Int>] = []
            for index in frames where !isHeld(index) {
                if let run = runs.last, index - run.upperBound <= bridgedFrames + 1 {
                    runs[runs.count - 1] = run.lowerBound...index
                } else {
                    runs.append(index...index)
                }
            }
            return runs
        }
        let ahead = max(first, center), behind = min(last, center - 1)
        return (ahead <= last ? runs(ahead...last) : []) + (first <= behind ? runs(first...behind).reversed() : [])
    }

    /// The most frames held between two missing that are read with them.
    static let bridgedFrames = 8

    /// Reads `range` of the composition in order, handing each frame to
    /// `keep` on the main actor until it says to stop or the task is
    /// cancelled.
    nonisolated private static func read(
        _ range: CMTimeRange, of handed: HandedOver<(AVComposition, AVVideoComposition)>, pixelFormat: OSType,
        keep: @MainActor @escaping (CVPixelBuffer, CMTime) -> Bool
    ) async {
        let (composition, videoComposition) = handed.value
        let tracks = composition.tracks(withMediaType: .video)
        guard !tracks.isEmpty, let reader = try? AVAssetReader(asset: composition) else { return }
        let output = AVAssetReaderVideoCompositionOutput(videoTracks: tracks, videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: any Sendable],
        ])
        output.videoComposition = videoComposition
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return }
        reader.add(output)
        reader.timeRange = range
        guard reader.startReading() else { return }
        defer { if reader.status == .reading { reader.cancelReading() } }
        // Each frame is read away from Swift's cooperative pool: a few
        // editors' caches filling at once held every thread of it (F238 in
        // docs/code-review-notes.md).
        let handedOutput = HandedOver(value: output)
        while !Task.isCancelled,
              let sample = try? await SampleReading.run({ _ in HandedOver(value: handedOutput.value.copyNextSampleBuffer()) }).value {
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let time = CMSampleBufferGetPresentationTimeStamp(sample)
            let handedFrame = HandedOver(value: buffer)
            let goOn = await MainActor.run { keep(handedFrame.value, time) }
            guard goOn else { return }
        }
    }

    /// Keeps `buffer` as the frame at `time`, letting go of the furthest
    /// frames past the budget. False once the frame itself would be the
    /// furthest and those after it further still, so reading on is no use;
    /// before the center, those after it are nearer.
    private func keep(_ buffer: CVPixelBuffer, at time: CMTime) -> Bool {
        let index = index(of: time.seconds)
        if frames[index] != nil { return true }
        let size = CVPixelBufferGetDataSize(buffer)
        let limit = Int(Double(Self.budget) * MemoryWatch.shared.share)
        while keptBytes + size > limit {
            guard let furthest = frames.keys.max(by: { abs($0 - center) < abs($1 - center) }),
                  abs(furthest - center) > abs(index - center),
                  let dropped = frames.removeValue(forKey: furthest)
            else { return index < center }
            keptBytes -= CVPixelBufferGetDataSize(dropped)
        }
        frames[index] = buffer
        keptBytes += size
        return true
    }

    nonisolated private static var machineIsFree: Bool {
        let thermal = ProcessInfo.processInfo.thermalState
        return thermal != .serious && thermal != .critical && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }
}
