import Foundation
import Observation

/// Where each song is sung, found the first time a Music clip asks to mark
/// it and kept: for the session here, and in the user's Caches folder, in
/// a file named for the song's path, size and date, so a song is listened
/// to once. Views that read `ranges(for:)` redraw when they arrive.
///
/// Songs are listened to one at a time, since each keeps the Mac busy.
@MainActor @Observable
final class SungRangesCache {
    /// The number goes up when the same song would come out otherwise.
    static let shared = SungRangesCache(
        folder: URL.cachesDirectory.appending(path: "com.jhgfd.animationmeetsvideo/SungRanges/v1", directoryHint: .isDirectory),
        canFind: SungRanges.canBeFound, find: { try await SungRanges.find(in: $0) }
    )

    private var found: [URL: SungRanges] = [:]
    /// The songs waiting to be listened to, the one under way first.
    private(set) var waiting: [URL] = []
    /// Songs that couldn't be listened to, which aren't tried again until
    /// `invalidateAll`.
    private(set) var failed: Set<URL> = []
    /// Whether this Mac can find singing at all.
    let canFind: Bool

    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let find: @Sendable (URL) async throws -> SungRanges
    @ObservationIgnored private var worker: Task<Void, Never>?
    /// Counts `invalidateAll`s, so what is found of a file since swapped
    /// under the same path is dropped, as `WaveformCache` does.
    @ObservationIgnored private var generation = 0

    init(folder: URL, canFind: Bool = true, find: @escaping @Sendable (URL) async throws -> SungRanges) {
        self.folder = folder
        self.canFind = canFind
        self.find = find
    }

    /// Where the song is sung, or nil while that isn't known. The first ask
    /// has it listened to, unless `starts` is false.
    func ranges(for url: URL, starts: Bool = true) -> SungRanges? {
        if let ranges = found[url] { return ranges }
        if starts, canFind, !failed.contains(url), !waiting.contains(url) {
            // Not while a view is being drawn, which reads what this changes.
            Task { listen(to: url) }
        }
        return nil
    }

    /// Takes ranges already known.
    func store(_ ranges: SungRanges, for url: URL) {
        found[url] = ranges
    }

    /// Forgets every song, for when a file was swapped under the same path.
    func invalidateAll() {
        generation += 1
        worker?.cancel()
        worker = nil
        waiting = []
        failed = []
        found = [:]
    }

    private func listen(to url: URL) {
        guard found[url] == nil, !failed.contains(url), !waiting.contains(url) else { return }
        waiting.append(url)
        guard worker == nil else { return }
        let started = generation
        worker = Task {
            while generation == started, let url = waiting.first {
                let result: Result<SungRanges, any Error>
                do {
                    result = .success(try await Self.keptOrFound(for: url, in: folder, find: find))
                } catch {
                    result = .failure(error)
                }
                // Forgotten meanwhile, with the songs waiting: whoever
                // forgot them left a later worker to its own.
                guard generation == started else { return }
                waiting.removeFirst()
                switch result {
                case .success(let ranges): found[url] = ranges
                case .failure(let error):
                    failed.insert(url)
                    NSLog("%@", "Couldn't find where a song is sung: \(error.localizedDescription)")
                }
            }
            worker = nil
        }
    }

    /// What was kept of the song, or what listening to it finds, then kept.
    /// The file is named before it is listened to, so what is found of one
    /// replaced meanwhile is never kept as the new one's.
    private nonisolated static func keptOrFound(
        for url: URL, in folder: URL, find: @Sendable (URL) async throws -> SungRanges
    ) async throws -> SungRanges {
        let place = FileStamp.cacheDigest(for: url).map { folder.appending(path: "\($0).json") }
        if let place, let data = try? Data(contentsOf: place), let kept = try? JSONDecoder().decode(SungRanges.self, from: data) {
            return kept
        }
        let ranges = try await find(url)
        // A cache: not keeping it costs only listening again.
        if let place, let data = try? JSONEncoder().encode(ranges) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: place, options: .atomic)
        }
        return ranges
    }
}
