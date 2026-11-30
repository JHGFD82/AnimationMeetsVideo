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
/// first (as the Ballroom and SMC sets give them). It prints a
/// tab-separated table, also written to `BEAT_CORPUS_OUT` when that is set.
@Suite struct BeatCorpusTests {
    typealias S = BeatSignals

    /// The columns, in order.
    static let header = [
        "file", "annotated_bpm", "detected_bpm", "level", "source", "periodicity", "agreement", "supported_share", "pulse",
        "f70", "cmlt", "median_offset_ms",
        "tempo_candidates", "bar_s", "annotated_divides_bar", "best_candidate_dividing_bar", "grid_agreement",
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

    /// The annotated beat times in `url`: the first number on each line.
    static func annotations(at url: URL) throws -> [Double] {
        try String(contentsOf: url, encoding: .utf8).split(whereSeparator: \.isNewline).compactMap { line in
            line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "," }).first.flatMap { Double($0) }
        }.sorted()
    }

    /// Each audio file in `folder` with its annotation sidecar.
    static func songs(in folder: URL) throws -> [(audio: URL, beats: URL)] {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).sorted { $0.path < $1.path }
        let audio = files.filter { ["wav", "aif", "aiff", "m4a", "mp3", "caf", "flac"].contains($0.pathExtension.lowercased()) }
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
    static func row(audio: URL, annotation: URL) async throws -> Row {
        let annotated = try annotations(at: annotation)
        let seen = Seen()
        let track = try await BeatDetector.detect(url: audio, diagnostics: { seen.set($0) })
        let diagnostics = seen.value
        let beats = track.times.map { Double($0) / Double(track.timescale) }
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
        var cells: [String] = [audio.lastPathComponent, format(annotatedBPM, "%.1f"), detected, levelCell, source]
        let pulse = diagnostics?.pulse
        let passed: String = pulse.map { $0.isSteadyBeat ? "yes" : "no" } ?? ""
        cells += [format(pulse?.periodicity, "%.3f"), format(pulse?.agreement), format(pulse?.supportedShare), passed]
        cells += [format(score.fMeasure, "%.3f"), format(continuity.total, "%.3f"), offset]
        cells += [candidateCell, format(bar, "%.3f"), annotatedDivides, dividing, format(diagnostics?.gridAgreement)]
        return Row(cells: cells, fMeasure: score.fMeasure)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["BEAT_CORPUS"] != nil), .timeLimit(.minutes(120)))
    func scoreTheCorpus() async throws {
        let environment = ProcessInfo.processInfo.environment
        let folder = URL(fileURLWithPath: try #require(environment["BEAT_CORPUS"]))
        let songs = try Self.songs(in: folder)
        #expect(!songs.isEmpty, "no audio file in \(folder.path) has a .beats or .txt sidecar")
        var lines = [Self.header.joined(separator: "\t")]
        print(lines[0])
        for song in songs {
            let line: String
            do {
                line = try await Self.row(audio: song.audio, annotation: song.beats).cells.joined(separator: "\t")
            } catch {
                line = song.audio.lastPathComponent + "\terror: \(error.localizedDescription)"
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
        let row = try await Self.row(audio: songs[0].audio, annotation: songs[0].beats)
        #expect(row.cells.count == Self.header.count)
        #expect(row.fMeasure >= 0.95, "\(row.cells)")
        let cell = { (name: String) in row.cells[Self.header.firstIndex(of: name)!] }
        #expect(cell("level") == "1")
        #expect(cell("annotated_bpm") == "120.0")
        #expect(cell("annotated_divides_bar") == "yes")
        #expect(cell("pulse") == "yes")
        #expect(Double(cell("periodicity")).map { $0 > BeatTracker.Confidence.minimumPeriodicity } == true, "\(row.cells)")
    }
}
