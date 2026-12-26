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
/// tab-separated table, also written to `BEAT_CORPUS_OUT` when that is set,
/// then how detection did beside Apple's Music Understanding, which has
/// the `mu_` columns (`MusicUnderstandingRhythm`; macOS 27).
@Suite struct BeatCorpusTests {
    typealias S = BeatSignals

    /// The columns, in order.
    static let header = [
        "file", "annotated_bpm", "detected_bpm", "level", "source", "periodicity", "agreement", "supported_share", "pulse",
        "f70", "cmlt", "median_offset_ms",
        "tempo_candidates", "bar_s", "annotated_divides_bar", "best_candidate_dividing_bar", "grid_agreement",
        "ear_offset_ms", "ear_beats", "seconds",
        "mu_bpm", "mu_song_bpm", "mu_level", "mu_f70", "mu_cmlt", "mu_median_offset_ms", "mu_ear_offset_ms", "mu_seconds",
        "mu_downbeat_f70", "mu_bars_on_beats", "measure_set", "mu_error",
    ]

    struct Row {
        var cells: [String]
        /// Detection's.
        var scored: Scored
        /// Music Understanding's; nil when it wasn't asked or failed.
        var understood: Scored?
        /// F at 70 ms of Music Understanding's bars against the annotated
        /// downbeats; nil when either has none.
        var downbeats: Double?
        var fMeasure: Double { scored.fMeasure }
    }

    /// How one detector's beats did on a song, worked out alike for both.
    struct Scored {
        /// Of a song that has a beat; nil for one marked as having none.
        var level: String?
        var foundBeats: Bool
        var fMeasure: Double
        var continuity: Double
        /// The median distance from the annotated beats, and from those put
        /// down by ear, in ms; nil with none matched.
        var offset: Double?
        var earOffset: Double?
        var earBeats: Int
        /// How long detection took.
        var seconds: Double

        /// `beats` are all of the song's, `beatsPerMinute` their tempo.
        init(_ beats: [Double], beatsPerMinute: Double?, against annotation: Annotation, seconds: Double) {
            let covered = beats.filter(annotation.covers)
            // As mir_eval: beats in the first 5 seconds don't count.
            let score = S.score(covered, against: annotation.beats, tolerance: 0.07, seconds: .infinity, margin: 5)
            let ear = S.score(covered, against: annotation.byEar, tolerance: 0.07, seconds: .infinity, margin: 0)
            foundBeats = !covered.isEmpty
            if let gap = S.medianGap(annotation.beats) {
                level = beatsPerMinute.flatMap { covered.isEmpty ? nil : BeatCorpusTests.level($0, of: 60 / gap) } ?? "none"
            }
            fMeasure = score.fMeasure
            continuity = S.continuity(covered, against: annotation.beats, seconds: .infinity, margin: 5).total
            offset = score.errors.isEmpty ? nil : score.median * 1000
            earOffset = ear.errors.isEmpty ? nil : ear.median * 1000
            earBeats = ear.errors.count
            self.seconds = seconds
        }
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
        /// The beats that start a measure; empty when the annotation
        /// doesn't number its beats.
        var downbeats: [Double] = []
        /// Whether the person set the beats per measure of every section,
        /// rather than leaving the 4 it starts at; nil for an annotation
        /// from elsewhere.
        var isMeasureSet: Bool?
        /// The stretches annotated; nil for all of the song.
        var covered: [ClosedRange<Double>]?
        var hasNoBeat = false

        init(beats: [Double], downbeats: [Double] = []) {
            self.beats = beats
            self.downbeats = downbeats
        }

        init(_ map: BeatMap) {
            beats = map.confirmedBeats.map(\.time.seconds)
            byEar = map.confirmedBeats.filter(\.isPinned).map { ($0.heardTime ?? $0.time).seconds }
            downbeats = map.confirmedBeats.filter(\.isDownbeat).map(\.time.seconds)
            let matched = map.sections.filter { $0.isConfirmed && $0.kind != .none }
            isMeasureSet = matched.allSatisfy(\.isMeasureSet)
            covered = matched.map { $0.start.seconds...max($0.start.seconds, $0.end.seconds) }
            hasNoBeat = map.hasNoBeat
        }

        func covers(_ time: Double) -> Bool { covered?.contains { $0.contains(time) } ?? true }
    }

    /// The annotated beats in `url`: the first number on each line is the
    /// time, and the second, where there is one (as Ballroom has), the
    /// beat's place in the measure, 1 for the downbeat.
    static func annotation(at url: URL) throws -> Annotation {
        let beats = try String(contentsOf: url, encoding: .utf8).split(whereSeparator: \.isNewline).compactMap { line -> (time: Double, position: Double?)? in
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "," })
            guard let time = fields.first.flatMap({ Double($0) }) else { return nil }
            return (time, fields.dropFirst().first.flatMap { Double($0) })
        }.sorted { $0.time < $1.time }
        return Annotation(beats: beats.map { $0.time }, downbeats: beats.filter { $0.position == 1 }.map { $0.time })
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
                    let jams = try JSONDecoder().decode(JAMSFile.self, from: Data(contentsOf: file))
                    // A `beat`'s value is its place in the measure, where given.
                    let numbered = jams.annotations.first { $0.namespace == "beat" }?.data ?? []
                    return (beside, Annotation(beats: jams.beatTimes, downbeats: numbered.filter { $0.value == .number(1) }.map(\.time).sorted()))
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

    /// Runs `work`, giving how many seconds it took too.
    private static func timed<Value: Sendable>(_ work: () async throws -> Value) async rethrows -> (value: Value, seconds: Double) {
        let start = ContinuousClock.now
        let value = try await work()
        return (value, (ContinuousClock.now - start) / .seconds(1))
    }

    /// One song's row. `understanding` finds its rhythm for the `mu_`
    /// columns, left empty without it; one that fails says why in
    /// `mu_error` and leaves detection's own columns as they are.
    static func row(audio: URL, annotation: Annotation, understanding: MusicUnderstandingRhythm.Finder? = nil) async throws -> Row {
        let annotated = annotation.beats
        let seen = Seen()
        let (track, seconds) = try await timed { try await BeatDetector.detect(url: audio, diagnostics: { seen.set($0) }) }
        let diagnostics = seen.value
        let scored = Scored(
            track.times.map { Double($0) / Double(track.timescale) }, beatsPerMinute: track.beatsPerMinute, against: annotation, seconds: seconds
        )
        let annotatedBPM = S.medianGap(annotated).map { 60 / $0 }
        let candidates = diagnostics?.tempoCandidates ?? []
        let bar = diagnostics?.barSeconds
        func format(_ value: Double?, _ pattern: String = "%.2f") -> String { value.map { String(format: pattern, $0) } ?? "" }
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
        let detected: String = scored.foundBeats ? format(track.beatsPerMinute, "%.1f") : ""
        let candidateCell: String = candidates.map(named).joined(separator: ";")
        let annotatedCell = annotation.hasNoBeat ? "none" : format(annotatedBPM, "%.1f")
        let levelCell: String = scored.level ?? (scored.foundBeats ? "" : "none")
        var cells: [String] = [audio.lastPathComponent, annotatedCell, detected, levelCell, source]
        let pulse = diagnostics?.pulse
        let passed: String = pulse.map { $0.isSteadyBeat ? "yes" : "no" } ?? ""
        cells += [format(pulse?.periodicity, "%.3f"), format(pulse?.agreement), format(pulse?.supportedShare), passed]
        cells += [format(scored.fMeasure, "%.3f"), format(scored.continuity, "%.3f"), format(scored.offset, "%.1f")]
        cells += [candidateCell, format(bar, "%.3f"), annotatedDivides, dividing, format(diagnostics?.gridAgreement)]
        cells += [format(scored.earOffset, "%.1f"), "\(scored.earBeats)", format(scored.seconds)]

        var understood: Scored?
        var downbeats: Double?
        var problem = ""
        var understoodCells = [String](repeating: "", count: 10)
        if let understanding {
            do {
                let (rhythm, seconds) = try await timed { try await understanding(audio) }
                // The tempo of its beats, as detection's is, so the levels
                // compare; the one it reports for the song is beside it.
                let beatsPerMinute = S.medianGap(rhythm.beats).map { 60 / $0 }
                let its = Scored(rhythm.beats, beatsPerMinute: beatsPerMinute, against: annotation, seconds: seconds)
                let bars = rhythm.bars.filter(annotation.covers)
                if !annotation.downbeats.isEmpty, !bars.isEmpty {
                    downbeats = S.score(bars, against: annotation.downbeats, tolerance: 0.07, seconds: .infinity, margin: 5).fMeasure
                }
                // Bars on beats that aren't downbeats are counted from the
                // wrong beat, or in the wrong number.
                let onBeats: Double? = bars.isEmpty || annotated.isEmpty
                    ? nil : S.score(bars, against: annotated, tolerance: 0.07, seconds: .infinity, margin: 5).precision
                let itsTempo: String = its.foundBeats ? format(beatsPerMinute, "%.1f") : ""
                let itsLevel: String = its.level ?? (its.foundBeats ? "" : "none")
                understoodCells = [itsTempo, format(rhythm.beatsPerMinute, "%.1f"), itsLevel]
                understoodCells += [format(its.fMeasure, "%.3f"), format(its.continuity, "%.3f"), format(its.offset, "%.1f")]
                understoodCells += [format(its.earOffset, "%.1f"), format(its.seconds), format(downbeats, "%.3f"), format(onBeats)]
                understood = its
            } catch {
                problem = "\(error)".split(whereSeparator: \.isWhitespace).joined(separator: " ")
            }
        }
        let measureSet: String = annotation.isMeasureSet.map { $0 ? "yes" : "no" } ?? ""
        cells += understoodCells
        cells += [measureSet, problem]
        return Row(cells: cells, scored: scored, understood: understood, downbeats: downbeats)
    }

    /// Detection beside Music Understanding over the songs both were run
    /// on, a line each: the mean F at 70 ms and CMLt and how many came out
    /// at the annotated tempo, of the songs with a beat; how many of those
    /// without one were left without beats; the median of the songs'
    /// offsets, and the seconds taken in all. Empty with no such song.
    static func comparison(of rows: [Row]) -> [String] {
        let both = rows.compactMap { row in row.understood.map { (ours: row.scored, theirs: $0) } }
        guard !both.isEmpty else { return [] }
        func line(_ name: String, _ all: [Scored]) -> String {
            let songs = all.filter { $0.level != nil }, beatless = all.filter { $0.level == nil }
            func mean(_ value: (Scored) -> Double) -> String {
                songs.isEmpty ? "" : String(format: "%.3f", songs.map(value).reduce(0, +) / Double(songs.count))
            }
            func median(_ values: [Double]) -> String { values.isEmpty ? "" : String(format: "%.1f", S.median(values)) }
            let rightTempo = songs.filter { $0.level == "1" }.count, leftAlone = beatless.filter { !$0.foundBeats }.count
            let seconds = all.map(\.seconds).reduce(0, +)
            var cells: [String] = [name, mean(\.fMeasure), mean(\.continuity)]
            cells += ["\(rightTempo)/\(songs.count)", "\(leftAlone)/\(beatless.count)"]
            cells += [median(songs.compactMap(\.offset)), median(songs.compactMap(\.earOffset)), String(format: "%.1f", seconds)]
            return cells.joined(separator: "\t")
        }
        var lines = [
            ["detector", "mean_f70", "mean_cmlt", "right_tempo", "no_beat_right", "offset_ms", "ear_offset_ms", "seconds"].joined(separator: "\t"),
            line("detection", both.map { $0.ours }), line("music_understanding", both.map { $0.theirs }),
        ]
        let downbeats = rows.compactMap(\.downbeats)
        if !downbeats.isEmpty {
            let mean = downbeats.reduce(0, +) / Double(downbeats.count)
            lines.append(String(format: "Music Understanding's downbeats: mean F %.3f over %d songs", mean, downbeats.count))
        }
        return lines
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["BEAT_CORPUS"] != nil), .timeLimit(.minutes(120)))
    func scoreTheCorpus() async throws {
        let environment = ProcessInfo.processInfo.environment
        let place = try #require(environment["BEAT_CORPUS"])
        let folder = place == "library" ? BeatLibrary.defaultFolder : URL(fileURLWithPath: place)
        let songs = try Self.songs(in: folder).map { song in
            (name: song.audio.lastPathComponent, song: Result { (audio: song.audio, annotation: try Self.annotation(at: song.beats)) })
        } + Self.jamsSongs(in: folder)
        #expect(!songs.isEmpty, "no audio file in \(folder.path) has a .beats or .txt sidecar, and there is no .jams file")
        var lines = [Self.header.joined(separator: "\t")]
        print(lines[0])
        var rows: [Row] = []
        for song in songs {
            let line: String
            do {
                let found = try song.song.get()
                let row = try await Self.row(audio: found.audio, annotation: found.annotation, understanding: MusicUnderstandingRhythm.find)
                rows.append(row)
                line = row.cells.joined(separator: "\t")
            } catch {
                line = song.name + "\terror: \(error.localizedDescription)"
            }
            print(line)
            lines.append(line)
        }
        if let out = environment["BEAT_CORPUS_OUT"] {
            try (lines.joined(separator: "\n") + "\n").write(toFile: out, atomically: true, encoding: .utf8)
        }
        // Beside the table rather than in it, which is one line a song.
        let comparison = Self.comparison(of: rows)
        print(comparison.isEmpty ? "Music Understanding scored no song; mu_error says why." : comparison.joined(separator: "\n"))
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
        let row = try await Self.row(audio: songs[0].audio, annotation: Self.annotation(at: songs[0].beats))
        #expect(row.cells.count == Self.header.count)
        #expect(row.fMeasure >= 0.95, "\(row.cells)")
        let cell = { (name: String) in row.cells[Self.header.firstIndex(of: name)!] }
        #expect(cell("level") == "1")
        #expect(cell("annotated_bpm") == "120.0")
        #expect(cell("annotated_divides_bar") == "yes")
        #expect(cell("pulse") == "yes")
        #expect(Double(cell("periodicity")).map { $0 > BeatTracker.Confidence.minimumPeriodicity } == true, "\(row.cells)")
    }

    /// Music Understanding's columns are its beats scored as detection's
    /// are, with its bars against the downbeats; its failing leaves
    /// detection's columns alone. A stand-in gives the rhythm, so this
    /// runs without the framework.
    @Test func aRowHoldsMusicUnderstandingsBeatsToo() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-beat-corpus-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let audio = folder.appending(path: "clicks.wav"), sidecar = folder.appending(path: "clicks.beats")
        let times = S.beatTimes(seconds: 24, first: 0.31) { _ in 120 }
        try S.writeBursts(at: times, seconds: 24, aac: false, to: audio)
        try times.enumerated().map { String(format: "%.4f\t%d", $0.element, $0.offset % 4 + 1) }.joined(separator: "\n")
            .write(to: sidecar, atomically: true, encoding: .utf8)
        let annotation = try Self.annotation(at: sidecar)
        let everyFourth = { (first: Int) in stride(from: first, to: times.count, by: 4).map { times[$0] } }
        #expect(annotation.downbeats.count == everyFourth(0).count)

        func cells(_ understanding: @escaping MusicUnderstandingRhythm.Finder) async throws -> (row: Row, cell: (String) -> String) {
            let row = try await Self.row(audio: audio, annotation: annotation, understanding: understanding)
            #expect(row.cells.count == Self.header.count)
            return (row, { row.cells[Self.header.firstIndex(of: $0)!] })
        }
        // Every beat 10 ms late, the bars on the downbeats.
        let late = MusicUnderstandingRhythm(beats: times.map { $0 + 0.01 }, bars: everyFourth(0), beatsPerMinute: 121)
        let right = try await cells { _ in late }
        #expect(right.cell("mu_f70") == "1.000")
        #expect(right.cell("mu_level") == "1")
        #expect(right.cell("mu_bpm") == "120.0")
        #expect(right.cell("mu_song_bpm") == "121.0")
        #expect(right.cell("mu_median_offset_ms") == "10.0")
        #expect(right.cell("mu_downbeat_f70") == "1.000")
        #expect(right.cell("mu_error") == "")

        // Half the tempo, and bars counted from the third beat.
        let half = MusicUnderstandingRhythm(
            beats: stride(from: 0, to: times.count, by: 2).map { times[$0] }, bars: everyFourth(2), beatsPerMinute: 60
        )
        let wrong = try await cells { _ in half }
        #expect(wrong.cell("mu_level") == "1/2")
        #expect(wrong.cell("mu_downbeat_f70") == "0.000")
        #expect(wrong.cell("mu_bars_on_beats") == "1.00")

        let failed = try await cells { _ in throw CocoaError(.fileReadCorruptFile) }
        #expect(failed.cell("mu_f70") == "")
        #expect(failed.cell("mu_error") != "")
        #expect(failed.row.fMeasure >= 0.95)

        // Only the two both were run on are compared.
        let comparison = Self.comparison(of: [right.row, wrong.row, failed.row])
        let theirs = try #require(comparison.first { $0.hasPrefix("music_understanding") }).split(separator: "\t")
        #expect(theirs[3] == "1/2", "\(comparison)")
        #expect(comparison.last?.contains("over 2 songs") == true, "\(comparison)")
        #expect(Self.comparison(of: [failed.row]).isEmpty)
    }

    /// The framework itself takes a file and answers, so a corpus run isn't
    /// spent finding that it doesn't. What it makes of a made-up kit is
    /// printed, not judged. `MUSIC_UNDERSTANDING=1`, on macOS 27.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MUSIC_UNDERSTANDING"] != nil))
    func musicUnderstandingAnswers() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-beat-corpus-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let audio = folder.appending(path: "kit.wav")
        let grid = S.beatTimes(seconds: 60, first: 0.31) { _ in 120 }
        let kit = S.drums(.syncopated, grid: grid, seconds: 60)
        try S.write(kit.samples, to: audio)
        let downbeats = stride(from: 0, to: grid.count, by: 4).map { grid[$0] }
        let row = try await Self.row(
            audio: audio, annotation: Annotation(beats: grid, downbeats: downbeats), understanding: MusicUnderstandingRhythm.find
        )
        for (name, cell) in zip(Self.header, row.cells) { print("\(name)\t\(cell)") }
        #expect(row.understood != nil, "\(row.cells.last ?? "")")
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
