import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Detection scored against annotated music, one line a song, for the
/// questions synthetic material can't answer (docs/beat-detection.md):
/// how the pulse check's threshold sits among real songs, how often the
/// bar-divisibility tie-breaker would fire and whether it would be right,
/// and whether grid agreement marks songs found at 3:2 or 2:3.
///
/// `BEAT_CORPUS=<folder> swift test --filter BeatCorpus` reads every
/// audio file in the folder that has a sidecar of the same name ending
/// `.beats` or `.txt`, one annotated beat a line, its time in seconds
/// first (as the Ballroom and SMC sets give them), and every song the
/// JAMS files in it give: a beat library's (docs/beat-library.md), each
/// song read where it was when its beats were saved, or another's beside
/// audio of its name. Given no folder but `library`, it reads the person's
/// beat library. It prints a
/// tab-separated table, also written to `BEAT_CORPUS_OUT` when that is set.
@Suite struct BeatCorpusTests {
    typealias S = BeatSignals

    /// The columns, in order.
    static let header = [
        "file", "annotated_bpm", "detected_bpm", "level", "source", "periodicity", "agreement", "supported_share", "pulse",
        "f70", "cmlt", "median_offset_ms",
        "tempo_candidates", "bar_s", "annotated_divides_bar", "best_candidate_dividing_bar", "grid_agreement",
        "ear_offset_ms", "ear_beats",
    ]

    struct Row {
        var cells: [String]
        var fMeasure: Double
    }

    /// The diagnostics detection hands over, from whichever thread it ran on.
    final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: BeatDiagnostics?
        func set(_ value: BeatDiagnostics) { lock.withLock { stored = value } }
        var value: BeatDiagnostics? { lock.withLock { stored } }
    }

    /// What is known of a song's beats.
    struct Annotation {
        var beats: [Double]
        /// Where the person put beats by ear, before any were snapped onto
        /// the onsets heard there: snapped, they follow analysis much like
        /// detection's, and can't judge where it puts a beat.
        var byEar: [Double] = []
        /// The stretches annotated; nil for all of the song.
        var covered: [ClosedRange<Double>]?
        var hasNoBeat = false

        init(beats: [Double]) { self.beats = beats }

        init(_ map: BeatMap) {
            beats = map.confirmedBeats.map(\.time.seconds)
            byEar = map.confirmedBeats.filter(\.isPinned).map { ($0.heardTime ?? $0.time).seconds }
            covered = map.sections.filter { $0.isConfirmed && $0.kind != .none }.map { $0.start.seconds...max($0.start.seconds, $0.end.seconds) }
            hasNoBeat = map.hasNoBeat
        }

        func covers(_ time: Double) -> Bool { covered?.contains { $0.contains(time) } ?? true }
    }

    /// The annotated beat times in `url`: the first number on each line.
    static func annotations(at url: URL) throws -> [Double] {
        try String(contentsOf: url, encoding: .utf8).split(whereSeparator: \.isNewline).compactMap { line in
            line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "," }).first.flatMap { Double($0) }
        }.sorted()
    }

    /// The song each JAMS file in `folder` annotates. One whose audio isn't
    /// the file its beats were saved for is an error, not scored.
    static func jamsSongs(in folder: URL) throws -> [(name: String, song: Result<(audio: URL, annotation: Annotation), any Error>)] {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).sorted { $0.path < $1.path }
        return files.filter { $0.pathExtension == BeatLibrary.fileExtension }.map { file in
            (file.lastPathComponent, Result {
                let beside = files.first { $0.deletingPathExtension() == file.deletingPathExtension() && audioExtensions.contains($0.pathExtension.lowercased()) }
                guard let saved = try? BeatLibrary.read(file) else {
                    guard let beside else { throw CocoaError(.fileNoSuchFile) }
                    let times = try JSONDecoder().decode(JAMSFile.self, from: Data(contentsOf: file)).beatTimes
                    return (beside, Annotation(beats: times))
                }
                let audio = beside ?? saved.audio
                guard try BeatLibrary.digest(of: audio) == saved.digest else { throw CocoaError(.fileReadCorruptFile) }
                return (audio, Annotation(saved.map))
            })
        }
    }

    static let audioExtensions = ["wav", "aif", "aiff", "m4a", "mp3", "caf", "flac"]

    /// Each audio file in `folder` with its annotation sidecar.
    static func songs(in folder: URL) throws -> [(audio: URL, beats: URL)] {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).sorted { $0.path < $1.path }
        let audio = files.filter { audioExtensions.contains($0.pathExtension.lowercased()) }
        return audio.compactMap { song in
            let base = song.deletingPathExtension()
            return ["beats", "txt"].map { base.appendingPathExtension($0) }
                .first { FileManager.default.fileExists(atPath: $0.path) }
                .map { (song, $0) }
        }
    }

    /// Whether `long` is a whole multiple (two or more) of `period`, within 3%.
    static func divides(_ period: Double, _ long: Double) -> Bool {
        let ratio = long / period
        return ratio.rounded() >= 2 && abs(ratio / ratio.rounded() - 1) < 0.03
    }

    /// The level `detected` is at against `annotated`, by name.
    static func level(_ detected: Double, of annotated: Double) -> String {
        let named: [(String, Double)] = [("1", 1), ("1/2", 0.5), ("2", 2), ("3/2", 1.5), ("2/3", 2.0 / 3), ("1/3", 1.0 / 3), ("3", 3)]
        return named.first { abs(detected / annotated / $0.1 - 1) < 0.04 }?.0 ?? "other"
    }

    /// One song's row.
    static func row(audio: URL, annotation: Annotation) async throws -> Row {
        let annotated = annotation.beats
        let seen = Seen()
        let track = try await BeatDetector.detect(url: audio, diagnostics: { seen.set($0) })
        let diagnostics = seen.value
        let beats = track.times.map { Double($0) / Double(track.timescale) }.filter(annotation.covers)
        // As mir_eval: beats in the first 5 seconds don't count.
        let score = S.score(beats, against: annotated, tolerance: 0.07, seconds: .infinity, margin: 5)
        let continuity = S.continuity(beats, against: annotated, seconds: .infinity, margin: 5)
        let annotatedBPM = S.medianGap(annotated).map { 60 / $0 }
        let candidates = diagnostics?.tempoCandidates ?? []
        let bar = diagnostics?.barSeconds
        func format(_ value: Double?, _ pattern: String = "%.2f") -> String { value.map { String(format: pattern, $0) } ?? "" }
        var levelCell = "none"
        if !beats.isEmpty { levelCell = annotatedBPM.map { level(track.beatsPerMinute, of: $0) } ?? "" }
        var annotatedDivides = ""
        if let bar, let annotatedBPM { annotatedDivides = divides(60 / annotatedBPM, bar) ? "yes" : "no" }
        // Each candidate as tempo:score, best first, and the best of them
        // whose period divides the bar: what a tie-breaker would pick.
        func named(_ candidate: BeatDiagnostics.TempoCandidate) -> String {
            String(format: "%.1f:%.2f", candidate.beatsPerMinute, candidate.score)
        }
        var dividing = ""
        if let bar, let found = candidates.first(where: { divides(60 / $0.beatsPerMinute, bar) }) { dividing = named(found) }
        let source: String = diagnostics?.source.map { "\($0)" } ?? ""
        let detected: String = beats.isEmpty ? "" : format(track.beatsPerMinute, "%.1f")
        let offset: String = score.errors.isEmpty ? "" : format(score.median * 1000, "%.1f")
        let candidateCell: String = candidates.map(named).joined(separator: ";")
        let annotatedCell = annotation.hasNoBeat ? "none" : format(annotatedBPM, "%.1f")
        let ear = S.score(beats, against: annotation.byEar, tolerance: 0.07, seconds: .infinity, margin: 0)
        var cells: [String] = [audio.lastPathComponent, annotatedCell, detected, levelCell, source]
        let pulse = diagnostics?.pulse
        let passed: String = pulse.map { $0.isSteadyBeat ? "yes" : "no" } ?? ""
        cells += [format(pulse?.periodicity, "%.3f"), format(pulse?.agreement), format(pulse?.supportedShare), passed]
        cells += [format(score.fMeasure, "%.3f"), format(continuity.total, "%.3f"), offset]
        cells += [candidateCell, format(bar, "%.3f"), annotatedDivides, dividing, format(diagnostics?.gridAgreement)]
        cells += [ear.errors.isEmpty ? "" : format(ear.median * 1000, "%.1f"), "\(ear.errors.count)"]
        return Row(cells: cells, fMeasure: score.fMeasure)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["BEAT_CORPUS"] != nil), .timeLimit(.minutes(120)))
    func scoreTheCorpus() async throws {
        let environment = ProcessInfo.processInfo.environment
        let place = try #require(environment["BEAT_CORPUS"])
        let folder = place == "library" ? BeatLibrary.defaultFolder : URL(fileURLWithPath: place)
        let songs = try Self.songs(in: folder).map { song in
            (name: song.audio.lastPathComponent, song: Result { (audio: song.audio, annotation: Annotation(beats: try Self.annotations(at: song.beats))) })
        } + Self.jamsSongs(in: folder)
        #expect(!songs.isEmpty, "no audio file in \(folder.path) has a .beats or .txt sidecar, and there is no .jams file")
        var lines = [Self.header.joined(separator: "\t")]
        print(lines[0])
        for song in songs {
            let line: String
            do {
                let found = try song.song.get()
                line = try await Self.row(audio: found.audio, annotation: found.annotation).cells.joined(separator: "\t")
            } catch {
                line = song.name + "\terror: \(error.localizedDescription)"
            }
            print(line)
            lines.append(line)
        }
        if let out = environment["BEAT_CORPUS_OUT"] {
            try (lines.joined(separator: "\n") + "\n").write(toFile: out, atomically: true, encoding: .utf8)
        }
    }

    /// The table is made from sidecars as described, so the first run on
    /// real songs isn't spent on the harness: a 120 BPM click song with its
    /// beats in a `.beats` file scores as found, and a song without a
    /// sidecar is skipped.
    @Test func aRowComesFromTheSongAndItsSidecar() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-beat-corpus-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let times = S.beatTimes(seconds: 16, first: 0.31) { _ in 120 }
        try S.writeBursts(at: times, seconds: 16, aac: false, to: folder.appending(path: "clicks.wav"))
        try S.writeBursts(at: times, seconds: 16, aac: false, to: folder.appending(path: "unannotated.wav"))
        try times.enumerated().map { String(format: "%.4f\t%d", $0.element, $0.offset % 4 + 1) }.joined(separator: "\n")
            .write(to: folder.appending(path: "clicks.beats"), atomically: true, encoding: .utf8)

        let songs = try Self.songs(in: folder)
        #expect(songs.map(\.audio.lastPathComponent) == ["clicks.wav"])
        let row = try await Self.row(audio: songs[0].audio, annotation: Annotation(beats: Self.annotations(at: songs[0].beats)))
        #expect(row.cells.count == Self.header.count)
        #expect(row.fMeasure >= 0.95, "\(row.cells)")
        let cell = { (name: String) in row.cells[Self.header.firstIndex(of: name)!] }
        #expect(cell("level") == "1")
        #expect(cell("annotated_bpm") == "120.0")
        #expect(cell("annotated_divides_bar") == "yes")
        #expect(cell("pulse") == "yes")
        #expect(Double(cell("periodicity")).map { $0 > BeatTracker.Confidence.minimumPeriodicity } == true, "\(row.cells)")
    }

    /// A library's song is scored where its audio is, only where it was
    /// matched, with beats put down by ear counted from where they were
    /// put; one whose audio has changed isn't scored.
    @Test func aRowComesFromTheBeatLibrary() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-beat-corpus-\(UUID().uuidString)")
        let library = BeatLibrary(folder: folder.appending(path: "Beats"))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let audio = folder.appending(path: "clicks.wav")
        let times = S.beatTimes(seconds: 24, first: 0.31) { _ in 120 }
        try S.writeBursts(at: times, seconds: 24, aac: false, to: audio)
        // Matched to 14 s only, with one beat put 20 ms late, then snapped.
        var beats = times.filter { $0 < 14 }.map { MappedBeat(time: CMTime(seconds: $0, preferredTimescale: 48_000)) }
        beats[16].isPinned = true
        beats[16].heardTime = CMTimeAdd(beats[16].time, CMTime(value: 960, timescale: 48_000))
        let map = BeatMap(sections: [BeatSection(
            kind: .consistent, start: .zero, end: CMTime(value: 14, timescale: 1), isConfirmed: true, beats: beats
        )])
        try library.save(map, title: "Clicks", audio: audio, digest: BeatLibrary.digest(of: audio), duration: 24)

        let songs = try Self.jamsSongs(in: library.folder)
        #expect(songs.count == 1)
        let song = try #require(songs.first).song.get()
        let row = try await Self.row(audio: song.audio, annotation: song.annotation)
        #expect(row.cells.count == Self.header.count)
        #expect(row.fMeasure >= 0.95, "\(row.cells)")
        let cell = { (name: String) in row.cells[Self.header.firstIndex(of: name)!] }
        #expect(cell("ear_beats") == "1")
        let plain = try #require(Double(cell("median_offset_ms"))), ear = try #require(Double(cell("ear_offset_ms")))
        #expect(abs(ear - (plain - 20)) < 6, "\(row.cells)")

        try S.writeBursts(at: times, seconds: 12, aac: false, to: audio)
        let changed = try #require(try Self.jamsSongs(in: library.folder).first)
        #expect(throws: (any Error).self) { try changed.song.get() }
    }
}
