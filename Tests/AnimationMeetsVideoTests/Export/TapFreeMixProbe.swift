import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The mix through audio taps, as playback hears it and exports read it
/// before F131 (code-review-notes.md), against the tap-free mix exports
/// read now (`TapFreeMix`), on the projects the sound
/// suites build: every `ExportReachTests` case (trims, gaps, speeds,
/// pitch, compressed sources) and projects with every sound effect,
/// keyframed volumes and pans, a mono clip panned, crossfades, and a
/// layer's effects. Each prints the lengths, the largest difference of a
/// sample, the difference's level against the mix's (dB, lower is
/// closer), the offset that lines them up best, and each read's time;
/// `build/test-logs/tap-free-mix.tsv` gets them as a table.
///
///     TAP_FREE_MIX=1 swift test --filter TapFreeMixProbe
///
/// Measures, and asserts only that both read sound. Build optimized to
/// time them as shipped: `-c release -Xswiftc -enable-testing`.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["TAP_FREE_MIX"] != nil))
struct TapFreeMixProbe {
    static let sampleRate = 48_000.0

    struct Mixed {
        var left: [Float] = []
        var right: [Float] = []
        var seconds = 0.0
    }

    /// "Today's": an audio mix output with the taps, as mastering read it
    /// before exports went without them.
    static func tapped(_ composed: ComposedTimeline, curves: MixCurves) async throws -> Mixed {
        let reader = try AVAssetReader(asset: composed.composition)
        let output = AVAssetReaderAudioMixOutput(audioTracks: composed.composition.tracks(withMediaType: .audio), audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
        ])
        output.audioMix = composed.audioMix(curves: curves)
        reader.add(output)
        let reading = HandedOver(value: (reader, output))
        return try await OffPool.run {
            let (reader, output) = reading.value
            let began = Date()
            var mixed = Mixed()
            guard reader.startReading() else { return mixed }
            while let buffer = output.copyNextSampleBuffer() {
                guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
                var chunk = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
                _ = chunk.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
                // Placed by its time, as the prototype places its own.
                let at = Int((CMSampleBufferGetPresentationTimeStamp(buffer).seconds * sampleRate).rounded())
                if at > mixed.left.count {
                    mixed.left += repeatElement(0, count: at - mixed.left.count)
                    mixed.right += repeatElement(0, count: at - mixed.right.count)
                }
                for frame in 0..<chunk.count / 2 {
                    mixed.left.append(chunk[2 * frame])
                    mixed.right.append(chunk[2 * frame + 1])
                }
            }
            mixed.seconds = Date().timeIntervalSince(began)
            return mixed
        }
    }

    static func tapFree(_ composed: ComposedTimeline, curves: MixCurves) async throws -> (Mixed, TapFreeMix.Report) {
        let mix = try await TapFreeMix.prepare(composed, curves: curves, sampleRate: sampleRate)
        return try await OffPool.run {
            let began = Date()
            var mixed = Mixed()
            let report = try mix.read { left, right, count, _ in
                mixed.left.append(contentsOf: UnsafeBufferPointer(start: left, count: count))
                mixed.right.append(contentsOf: UnsafeBufferPointer(start: right, count: count))
            }
            mixed.seconds = Date().timeIntervalSince(began)
            return (mixed, report)
        }
    }

    struct Comparison {
        var largest: Float
        /// The difference's level against the mix's, in dB: lower is closer.
        var level: Double
        /// The shift of `b` within 32 frames that brings it closest, and
        /// the level there.
        var offset: Int
        var levelAtOffset: Double
        /// Where the largest difference is, in seconds, and the
        /// difference's level outside the 20 ms around each place either
        /// mix starts or stops sounding, in dB.
        var largestAt = 0.0
        var levelAwayFromEdges = 0.0
        /// Frames whose samples differ by more than 1e-4 (-80 dB).
        var differingFrames = 0
    }

    /// `a` against `b` over the composition's `frames`, either counted
    /// silent past its end.
    static func compare(_ a: Mixed, _ b: Mixed, frames: Int) -> Comparison {
        func sample(_ channel: [Float], _ frame: Int) -> Float { frame >= 0 && frame < channel.count ? channel[frame] : 0 }
        func level(lag: Int) -> (Double, Float) {
            var signal = 0.0, difference = 0.0
            var largest: Float = 0
            var frame = 0
            while frame < frames {
                let pairs = [
                    (sample(a.left, frame), sample(b.left, frame + lag)), (sample(a.right, frame), sample(b.right, frame + lag)),
                ]
                for (x, y) in pairs {
                    signal += Double(x * x)
                    difference += Double((x - y) * (x - y))
                    largest = max(largest, abs(x - y))
                }
                frame += 1
            }
            return (signal > 0 ? 10 * log10(max(difference, 1e-30) / signal) : 0, largest)
        }
        let (atZero, largest) = level(lag: 0)
        // Edges: where either mix crosses -40 dB of the tone in 1 ms steps.
        let step = 48
        func loud(_ m: Mixed, _ block: Int) -> Bool {
            var frame = block * step
            while frame < min(frames, (block + 1) * step) {
                if abs(sample(m.left, frame)) > 0.0025 { return true }
                frame += 1
            }
            return false
        }
        let blocks = (frames + step - 1) / step
        var near = [Bool](repeating: false, count: blocks)
        for m in [a, b] {
            var previous = false
            for block in 0..<blocks {
                let now = loud(m, block)
                if now != previous { for nearby in max(0, block - 10)..<min(blocks, block + 10) { near[nearby] = true } }
                previous = now
            }
        }
        var signal = 0.0, difference = 0.0, largestAt = 0, worst: Float = -1, differing = 0
        for frame in 0..<frames {
            let x = sample(a.left, frame), y = sample(b.left, frame)
            if abs(x - y) > 1e-4 || abs(sample(a.right, frame) - sample(b.right, frame)) > 1e-4 { differing += 1 }
            if abs(x - y) > worst { worst = abs(x - y); largestAt = frame }
            if near[frame / step] { continue }
            signal += Double(x * x)
            difference += Double((x - y) * (x - y))
        }
        let away = signal > 0 ? 10 * log10(max(difference, 1e-30) / signal) : 0
        var best = (lag: 0, level: atZero)
        // Only worth looking for a shift where they differ audibly.
        if atZero > -60 {
            for lag in -32...32 where lag != 0 {
                let (at, _) = level(lag: lag)
                if at < best.level { best = (lag, at) }
            }
        }
        return Comparison(
            largest: largest, level: atZero, offset: best.lag, levelAtOffset: best.level,
            largestAt: Double(largestAt) / sampleRate, levelAwayFromEdges: away, differingFrames: differing
        )
    }

    // MARK: Projects

    struct Built {
        var project: EditingProject
        var files: [URL] = []
    }

    static func everyEffect() throws -> Built {
        let (project, files) = try AudioThreadAllocationTests.heavyProject(seconds: 2)
        return Built(project: project, files: files)
    }

    static func volumeAndPan() throws -> Built {
        let tone = try AudioMixSupport.tone(frequency: 440, amplitude: 0.3, seconds: 2)
        var (project, clipID, _) = try AudioMixSupport.project(playing: tone, seconds: 2)
        func at(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }
        project.editClip(clipID, in: project.rootTimelineID) { clip in
            clip.volume = AnimatedValue(0, keyframes: [Keyframe(time: at(0.2), value: 0), Keyframe(time: at(1.8), value: -24)])
            clip.pan = AnimatedValue(0, keyframes: [Keyframe(time: at(0), value: -100), Keyframe(time: at(2), value: 100)])
        }
        return Built(project: project, files: [tone])
    }

    static func monoPanned() throws -> Built {
        let tone = try AudioMixSupport.tone(channels: 1, frequency: 330, amplitude: 0.3, seconds: 2)
        var (project, clipID, _) = try AudioMixSupport.project(playing: tone, seconds: 2)
        project.editClip(clipID, in: project.rootTimelineID) { $0.pan = AnimatedValue(60.0) }
        return Built(project: project, files: [tone])
    }

    static func mono() throws -> Built {
        let tone = try AudioMixSupport.tone(channels: 1, frequency: 330, amplitude: 0.3, seconds: 2)
        let (project, _, _) = try AudioMixSupport.project(playing: tone, seconds: 2)
        return Built(project: project, files: [tone])
    }

    static func crossfadeAtACut() throws -> Built {
        let tone = try AudioMixSupport.tone(frequency: 550, amplitude: 0.25, seconds: 4)
        var (project, firstID, layerID) = try AudioMixSupport.project(playing: tone, seconds: 4)
        let timelineID = project.rootTimelineID
        func at(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }
        project.editClip(firstID, in: timelineID) { $0.trimEnd = at(1.5) }
        let source = try #require(project.clipAndLayer(firstID, in: timelineID)?.clip.source)
        let second = TimelineClip(source: source, startOffset: at(1.5), trimStart: at(2.5), trimEnd: at(4))
        let index = try #require(project.timelines[0].layers.firstIndex { $0.id == layerID })
        project.timelines[0].layers[index].clips.append(second)
        project.setTransition(.equalPowerCrossfade, at: .trailing, of: firstID, in: timelineID, layer: layerID)
        return Built(project: project, files: [tone])
    }

    static func layerEffects() throws -> Built {
        let tone = try AudioMixSupport.tone(frequency: 220, amplitude: 0.3, seconds: 2)
        var (project, _, layerID) = try AudioMixSupport.project(playing: tone, seconds: 2)
        let timelineID = project.rootTimelineID
        let added = project.addEffect(.equalizer, toLayer: layerID, in: timelineID)
        let eq = try #require(added)
        project.editEffect(eq, ofLayer: layerID, in: timelineID) { effect in
            guard let index = effect.controls.firstIndex(where: { $0.kind == .eqLowShelf }) else { return }
            effect.controls[index].enabled = true
            effect.controls[index].number = AnimatedValue(ComponentValue(values: [400, 9, EqualizerBand.flatQ]))
        }
        _ = project.addEffect(.compressor, toLayer: layerID, in: timelineID)
        let index = try #require(project.timelines[0].layers.firstIndex { $0.id == layerID })
        project.timelines[0].layers[index].volume = AnimatedValue(-6.0)
        return Built(project: project, files: [tone])
    }

    static let built: [(String, @Sendable () throws -> Built)] = [
        ("every sound effect, keyframed, two layers", everyEffect),
        ("volume and pan keyframed", volumeAndPan),
        ("mono", mono),
        ("mono, panned", monoPanned),
        ("an equal-power crossfade at a cut", crossfadeAtACut),
        ("a layer's EQ, compressor and volume", layerEffects),
    ]

    static var names: [String] { built.map(\.0) + ExportReachTests.cases.map { "reach: \($0.name)" } }

    static let logs = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appending(path: "build/test-logs")
    static let table = logs.appending(path: "tap-free-mix.tsv")
    static let problemsFile = logs.appending(path: "tap-free-mix-problems.txt")

    static func append(_ line: String, to url: URL, header: String? = nil) throws {
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: url.path) { try (header ?? "").write(to: url, atomically: true, encoding: .utf8) }
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((line + "\n").utf8))
        try handle.close()
    }

    /// Today's mix read twice, to see how far it differs from itself, and
    /// the prototype's against it, over the composition's length; a reach
    /// case's mixes are each held to what `ExportReachTests` holds an
    /// export's to.
    @Test(arguments: names)
    func theMixesAgree(_ name: String) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-tap-free-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let built: Built
        var reach: ExportReachTests.Case?
        if let make = Self.built.first(where: { $0.0 == name })?.1 {
            built = try make()
        } else {
            let test = try #require(ExportReachTests.cases.first { "reach: \($0.name)" == name })
            reach = test
            built = Built(project: try await ExportReachTests.project(test, in: directory))
        }
        defer { for file in built.files { try? FileManager.default.removeItem(at: file) } }
        let project = built.project
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        let curves = MixCurves(MixCurves.of(project))
        let frames = Int((composed.composition.duration.seconds * Self.sampleRate).rounded())
        let today = try await Self.tapped(composed, curves: curves)
        let again = try await Self.tapped(composed, curves: curves)
        let (prototype, report) = try await Self.tapFree(composed, curves: curves)
        let (prototypeAgain, _) = try await Self.tapFree(composed, curves: curves)
        let itself = Self.compare(today, again, frames: frames)
        let prototypeItself = Self.compare(prototype, prototypeAgain, frames: frames)
        let comparison = Self.compare(today, prototype, frames: frames)
        var problems = (today: "-", prototype: "-")
        if let reach {
            let todays = ExportReachTests.problems(ExportReachTests.Heard(left: today.left), for: reach)
            let prototypes = ExportReachTests.problems(ExportReachTests.Heard(left: prototype.left), for: reach)
            problems = ("\(todays.count)", "\(prototypes.count)")
            for (label, list) in [("today", todays), ("prototype", prototypes)] where !list.isEmpty {
                try Self.append("\(name), \(label): \(list.joined(separator: "; "))", to: Self.problemsFile)
            }
        }
        let line = String(
            format: "%@\t%d\t%d\t%d\t%.1f\t%.1f\t%.6f\t%.3f\t%d\t%.1f\t%.1f\t%d\t%.1f\t%@\t%@\t%.3f\t%.3f\t%d\t%d",
            name, frames, today.left.count, prototype.left.count, itself.level, prototypeItself.level,
            comparison.largest, comparison.largestAt, comparison.differingFrames, comparison.level, comparison.levelAwayFromEdges,
            comparison.offset, comparison.levelAtOffset, problems.today, problems.prototype,
            today.seconds, prototype.seconds, report.gaps, report.overlappingFrames
        )
        print("TapFreeMixProbe: \(line)")
        try Self.append(line, to: Self.table, header: [
            "case", "frames", "today read", "prototype read", "today against itself dB", "prototype against itself dB",
            "largest difference", "at s", "frames differing", "difference dB",
            "dB away from edges",
            "best offset", "dB at offset", "today's reach problems", "prototype's reach problems", "today s", "prototype s",
            "gaps", "overlapping frames",
        ].joined(separator: "\t") + "\n")
        #expect(today.left.contains { abs($0) > 0.01 }, "today's mix was silent")
        #expect(prototype.left.contains { abs($0) > 0.01 }, "the prototype's mix was silent")
    }

    /// The hold that crashes AudioToolbox with two tapped tracks (200 ms
    /// or more, `TapOverrunRepro`) does nothing to the prototype, which
    /// has no taps: two layers through every sound effect, a second's hold
    /// in the middle of the read, read whole and the same as unheld, within
    /// what voice isolation varies by from read to read.
    @Test func aHeldReadStaysWhole() async throws {
        let (project, files) = try AudioThreadAllocationTests.heavyProject(seconds: 2)
        defer { for file in files { try? FileManager.default.removeItem(at: file) } }
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        let curves = MixCurves(MixCurves.of(project))
        let (unheld, _) = try await Self.tapFree(composed, curves: curves)
        let mix = try await TapFreeMix.prepare(composed, curves: curves, sampleRate: Self.sampleRate)
        let held = try await OffPool.run {
            var mixed = Mixed()
            var chunks = 0
            try mix.read(chunk: 4096) { left, right, count, _ in
                chunks += 1
                if chunks == 6 { Thread.sleep(forTimeInterval: 1) } // real time: the hold is the point
                mixed.left.append(contentsOf: UnsafeBufferPointer(start: left, count: count))
                mixed.right.append(contentsOf: UnsafeBufferPointer(start: right, count: count))
            }
            return mixed
        }
        // Voice isolation's sound differs by up to about 1e-5 from one
        // read to the next, held or not (-110 dB): it began 0.02 s in,
        // before the hold, and two unheld reads have differed as much.
        let comparison = Self.compare(unheld, held, frames: mix.length)
        print("TapFreeMixProbe held: \(comparison.level) dB, largest \(comparison.largest) at \(comparison.largestAt) s")
        #expect(held.left.count == mix.length)
        #expect(comparison.largest < 1e-4)
    }

    /// What each costs on `TapTimingProbe`'s heavy project: eight layers,
    /// `TAP_FREE_MIX_SECONDS` long (60 by default), through every sound
    /// effect, through all but voice isolation (which removes these tones
    /// and takes most of the time), and through none; each read three
    /// times in turn.
    @Test(arguments: [("every sound effect", [.equalizer, .compressor, .limiter, .voiceIsolation]),
                      ("EQ, compressor and limiter", [.equalizer, .compressor, .limiter]),
                      ("no effect", [])] as [(String, [EffectKind])])
    func theCostOfEach(_ label: String, _ effects: [EffectKind]) async throws {
        let seconds = Double(ProcessInfo.processInfo.environment["TAP_FREE_MIX_SECONDS"] ?? "") ?? 60
        let (project, tones) = try await TapTimingProbe.project(seconds: seconds, layers: 8, effects: effects)
        defer { for tone in tones { try? FileManager.default.removeItem(at: tone) } }
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        let curves = MixCurves(MixCurves.of(project))
        let frames = Int((composed.composition.duration.seconds * Self.sampleRate).rounded())
        var times: [(Double, Double)] = []
        var last: (Mixed, Mixed)?
        for _ in 0..<3 {
            let today = try await Self.tapped(composed, curves: curves)
            let (prototype, _) = try await Self.tapFree(composed, curves: curves)
            times.append((today.seconds, prototype.seconds))
            last = (today, prototype)
        }
        let (today, prototype) = try #require(last)
        let comparison = Self.compare(today, prototype, frames: frames)
        let loudest = today.left.reduce(Float(0)) { max($0, abs($1)) }
        let line = "TapFreeMixProbe cost: \(seconds) s, 8 layers, \(label): today "
            + times.map { String(format: "%.2f", $0.0) }.joined(separator: ", ") + " s; prototype "
            + times.map { String(format: "%.2f", $0.1) }.joined(separator: ", ")
            + String(format: " s; loudest %.4f, difference %.1f dB, largest %.7f, %d frames differing", loudest, comparison.level,
                     comparison.largest, comparison.differingFrames)
        print(line)
        try Self.append(line, to: Self.logs.appending(path: "tap-free-mix-cost.txt"))
    }
}
