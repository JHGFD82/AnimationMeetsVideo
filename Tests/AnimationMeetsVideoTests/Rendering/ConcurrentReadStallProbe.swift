import AVFoundation
import CoreMedia
import Foundation
import Synchronization
import Testing
@testable import AnimationMeetsVideo

/// Reads `READ_STALL_N` ProRes 4444 movies at once and says whether every
/// read ended, to find what makes reads of video stall together for good
/// (F159, code-review-notes.md). A stalled `copyNextSampleBuffer` never
/// returns and can't be cancelled safely, so a stall samples the process
/// (into `build/test-logs`), prints its line and ends the process: run one
/// case a process, from a loop.
///
///     READ_STALL=1 READ_STALL_N=14 READ_STALL_ON=pool READ_STALL_FILES=fresh \
///     swift test --skip-build --filter ConcurrentReadStallProbe
///
/// - `READ_STALL_ON`: `pool`, each read blocking a thread of Swift's
///   cooperative pool (an `async` task calling `copyNextSampleBuffer`), as
///   `TransitionsProbe`'s cases did when they stalled; `threads`, each
///   on a thread of its own, the pool left free; or `app`, each through
///   the app's own `SampleReading.run`, as its analysis reads.
/// - `READ_STALL_FILES`: `fresh`, each reader first exports its own movie
///   through the app's exporter (`CompositionExporter`, ProRes 4444, the
///   compositor drawing) and reads it back at once, the others still
///   exporting or reading meanwhile, as the stalled cases did; or `old`,
///   movies exported by an earlier process into `READ_STALL_DIR` (the
///   first run with an empty folder writes them and reads nothing).
/// - `READ_STALL_HOLD`: threads of the pool to hold blocked meanwhile
///   (0 by default), to try reads on threads of their own with the pool
///   full. Reads on threads of old files load their tracks on those
///   threads too, so nothing they do needs the pool.
/// - `READ_STALL_ROUNDS`: times to do it all again in the process (1).
/// - `READ_STALL_WORK`: `rgb` to turn each frame into 8-bit RGB as it is
///   read, as `TransitionsProbe.decoded` does, holding the reader between
///   frames; `none` (the default) only to touch it.
/// - `READ_STALL_QUIET`: seconds with no frame read, every read not done,
///   that count as a stall (30 by default).
@Suite(.enabled(if: ProcessInfo.processInfo.environment["READ_STALL"] != nil), .serialized)
struct ConcurrentReadStallProbe {
    final class Progress: Sendable {
        let frames = Atomic<Int>(0)
        let readsDone = Atomic<Int>(0)
        let exportsDone = Atomic<Int>(0)
        let finished = DispatchSemaphore(value: 0)
    }

    @Test @MainActor func readAtOnce() async throws {
        let environment = ProcessInfo.processInfo.environment
        let count = Int(environment["READ_STALL_N"] ?? "14") ?? 14
        let on = environment["READ_STALL_ON"] ?? "pool"
        let onPool = on == "pool"
        let fresh = (environment["READ_STALL_FILES"] ?? "fresh") == "fresh"
        let hold = Int(environment["READ_STALL_HOLD"] ?? "0") ?? 0
        let quiet = Double(environment["READ_STALL_QUIET"] ?? "30") ?? 30
        let rounds = Int(environment["READ_STALL_ROUNDS"] ?? "1") ?? 1
        let rgb = environment["READ_STALL_WORK"] == "rgb"
        let label = "\(count) reads, \(on == "app" ? "through SampleReading" : onPool ? "on the pool" : "on threads"), \(fresh ? "fresh" : "old") files, \(hold) held, \(rounds) rounds\(rgb ? ", rgb" : "")"

        let scratch = FileManager.default.temporaryDirectory.appending(path: "amv-read-stall-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let folder = fresh ? scratch : URL(fileURLWithPath: environment["READ_STALL_DIR"] ?? FileManager.default.temporaryDirectory.appending(path: "amv-read-stall-old").path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let movies = (0..<count).map { folder.appending(path: "export-\($0).mov") }
        let source = try await MomentsProbe.movie(in: scratch)
        let project = try MomentsProbe.project("none", movie: source)
        if !fresh, !movies.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) {
            for movie in movies where !FileManager.default.fileExists(atPath: movie.path) {
                _ = try await CompositionExporter.export(project: project, timelineID: project.rootTimelineID, preset: .proRes4444, to: movie)
            }
            print("ConcurrentReadStallProbe: \(label) | wrote \(count) movies into \(folder.path); run again to read them")
            return
        }

        let progress = Progress()
        let started = Date()
        Self.watch(progress, count: count, quiet: quiet, label: label, started: started)
        let release = DispatchSemaphore(value: 0)
        for _ in 0..<hold {
            Task.detached { Self.block(on: release) } // holds one thread of the pool until the reads end
        }
        defer { for _ in 0..<hold { release.signal() } }

        let timeline = project.rootTimelineID
        var frames: [Int] = []
        for round in 0..<rounds {
        let movies = fresh ? movies.map { $0.deletingPathExtension().appendingPathExtension("\(round).mov") } : movies
        if on == "threads" && !fresh {
            frames += try await Self.readAllOnThreads(movies, rgb: rgb, progress: progress)
            continue
        }
        frames += try await withThrowingTaskGroup(of: Int.self) { group in
            for movie in movies {
                group.addTask {
                    if fresh {
                        _ = try await CompositionExporter.export(project: project, timelineID: timeline, preset: .proRes4444, to: movie)
                        progress.exportsDone.add(1, ordering: .relaxed)
                    }
                    let read = switch on {
                    case "pool": try await Self.read(movie, rgb: rgb, progress: progress)
                    case "app": try await Self.readThroughSampleReading(movie, rgb: rgb, progress: progress)
                    default: try await Self.readOnThread(movie, rgb: rgb, progress: progress)
                    }
                    progress.readsDone.add(1, ordering: .relaxed)
                    return read
                }
            }
            var all: [Int] = []
            for try await read in group { all.append(read) }
            return all
        }
        }
        progress.finished.signal()
        let elapsed = Date().timeIntervalSince(started)
        print(String(format: "ConcurrentReadStallProbe: %@ | ended, %d frames each (%@) in %.1f s", label, frames.min() ?? 0,
                     frames.allSatisfy { $0 == frames.first } ? "all alike" : "\(frames)", elapsed))
        #expect(frames.allSatisfy { $0 == frames.first && $0 > 0 })
    }

    private static func block(on semaphore: DispatchSemaphore) { semaphore.wait() }

    /// Reads every frame of `url` on the calling thread, blocking it.
    static func read(_ url: URL, rgb: Bool, progress: Progress) async throws -> Int {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        return try readSync(asset: asset, track: track, rgb: rgb, progress: progress)
    }

    /// The same read through the app's `SampleReading.run`.
    static func readThroughSampleReading(_ url: URL, rgb: Bool, progress: Progress) async throws -> Int {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let held = HandedOver(value: (asset, track))
        return try await SampleReading.run { _ in try readSync(asset: held.value.0, track: held.value.1, rgb: rgb, progress: progress) }
    }

    /// The same read on a thread of its own.
    static func readOnThread(_ url: URL, rgb: Bool, progress: Progress) async throws -> Int {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let held = HandedOver(value: (asset, track))
        return try await withCheckedThrowingContinuation { continuation in
            Thread.detachNewThread {
                continuation.resume(with: Result { try readSync(asset: held.value.0, track: held.value.1, rgb: rgb, progress: progress) })
            }
        }
    }

    /// Every movie read on a thread of its own, the tracks loaded there
    /// too, with nothing on the cooperative pool: reads that go on while
    /// it is held full.
    @MainActor
    static func readAllOnThreads(_ movies: [URL], rgb: Bool, progress: Progress) async throws -> [Int] {
        let results = HandedOver(value: ReadResults(count: movies.count))
        let group = DispatchGroup()
        for (index, movie) in movies.enumerated() {
            group.enter()
            Thread.detachNewThread {
                defer { group.leave() }
                let asset = AVURLAsset(url: movie)
                let loaded = DispatchSemaphore(value: 0)
                let track = HandedOver(value: TrackBox())
                asset.loadTracks(withMediaType: .video) { tracks, _ in
                    track.value.track = tracks?.first
                    loaded.signal()
                }
                loaded.wait()
                let read = track.value.track.map { video in Result { try readSync(asset: asset, track: video, rgb: rgb, progress: progress) } }
                results.value.set(index, read ?? .failure(CocoaError(.fileReadCorruptFile)))
                progress.readsDone.add(1, ordering: .relaxed)
            }
        }
        await withCheckedContinuation { continuation in group.notify(queue: .main) { continuation.resume() } }
        return try results.value.all()
    }

    final class TrackBox: @unchecked Sendable { var track: AVAssetTrack? }

    final class ReadResults: @unchecked Sendable {
        private let lock = NSLock()
        private var reads: [Result<Int, any Error>?]
        init(count: Int) { reads = Array(repeating: nil, count: count) }
        func set(_ index: Int, _ read: Result<Int, any Error>) { lock.withLock { reads[index] = read } }
        func all() throws -> [Int] { try lock.withLock { try reads.map { try ($0 ?? .failure(CocoaError(.fileReadUnknown))).get() } } }
    }

    private static func readSync(asset: AVURLAsset, track: AVAssetTrack, rgb: Bool, progress: Progress) throws -> Int {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_64RGBAHalf])
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
        var count = 0
        // on the pool: on purpose with READ_STALL_ON=pool, the case this probe measures
        while let sample = output.copyNextSampleBuffer() {
            if let buffer = CMSampleBufferGetImageBuffer(sample) {
                if rgb {
                    _ = try ViewerAgainstExportProbe.rgb(buffer)
                } else {
                    CVPixelBufferLockBaseAddress(buffer, .readOnly)
                    CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
                }
                count += 1
                progress.frames.add(1, ordering: .relaxed)
            }
        }
        return count
    }

    /// Watches from a thread of its own: with every read not done and no
    /// frame read for `quiet` seconds, samples the process, says so and
    /// ends it, since the blocked reads can't be undone.
    private static func watch(_ progress: Progress, count: Int, quiet: Double, label: String, started: Date) {
        Thread.detachNewThread {
            var last = -1, since = Date()
            while progress.finished.wait(timeout: .now() + 1) == .timedOut {
                let now = progress.frames.load(ordering: .relaxed)
                if now != last { last = now; since = Date(); continue }
                guard Date().timeIntervalSince(since) >= quiet else { continue }
                let logs = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appending(path: "build/test-logs")
                try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
                let stamp = Int(Date().timeIntervalSince1970)
                let sample = logs.appending(path: "read-stall-\(count)-\(stamp).sample.txt")
                let sampler = Process()
                sampler.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
                sampler.arguments = ["\(getpid())", "3", "-file", sample.path]
                sampler.standardOutput = FileHandle.nullDevice
                sampler.standardError = FileHandle.nullDevice
                try? sampler.run()
                sampler.waitUntilExit()
                print(String(format: "ConcurrentReadStallProbe: %@ | STALLED after %.1f s: %d of %d exported, %d of %d read, %d frames, none for %.0f s | sample %@",
                             label, Date().timeIntervalSince(started), progress.exportsDone.load(ordering: .relaxed), count,
                             progress.readsDone.load(ordering: .relaxed), count, now, quiet, sample.lastPathComponent))
                fflush(stdout)
                exit(3)
            }
        }
    }
}
