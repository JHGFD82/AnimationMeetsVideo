import AVFoundation
import Foundation
import Synchronization
import Testing

/// `OffPool.run` reads whole with every thread of the cooperative pool
/// but one held, where a read on the pool, taking the last, stalls for
/// good (F159, F160 in docs/code-review-notes.md). Holding the pool
/// starves every other suite, so it runs alone:
///
///     POOL_HOLD=1 swift test --filter OffPoolTests
///
/// `OFFPOOL_INLINE=1` reads on the pool instead, as the tests did: it
/// stalls, and the watchdog ends the process after 30 s.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["POOL_HOLD"] != nil), .serialized)
struct OffPoolTests {
    @Test func aReadFinishesWithThePoolHeldButOneThread() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "amv-offpool-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await writeMovie(to: url, segments: [(luma: 120, frames: 24)])
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)

        // Every thread of the pool but one, held until the read is done.
        let width = ProcessInfo.processInfo.activeProcessorCount
        let held = Atomic<Int>(0)
        let release = DispatchSemaphore(value: 0)
        for _ in 0..<(width - 1) {
            Task.detached {
                held.add(1, ordering: .relaxed)
                Self.block(on: release)
            }
        }
        defer { for _ in 0..<(width - 1) { release.signal() } }
        try await waitUntil("\(width - 1) threads of the pool held") { held.load(ordering: .relaxed) == width - 1 }

        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            if done.wait(timeout: .now() + 30) == .timedOut {
                print("OffPoolTests: the read stalled with \(width - 1) of the pool's \(width) threads held")
                fflush(stdout)
                exit(3)
            }
        }
        let read = {
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            reader.add(output)
            reader.startReading()
            var frames = 0
            // on the pool: the old way, read only with OFFPOOL_INLINE to show it stalls
            while output.copyNextSampleBuffer() != nil { frames += 1 }
            return frames
        }
        let frames = ProcessInfo.processInfo.environment["OFFPOOL_INLINE"] != nil ? try read() : try await OffPool.run(read)
        done.signal()
        #expect(frames == 24)
    }

    private static func block(on semaphore: DispatchSemaphore) { semaphore.wait() }
}
