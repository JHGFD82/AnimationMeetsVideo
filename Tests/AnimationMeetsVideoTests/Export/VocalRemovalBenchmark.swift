import Accelerate
import AudioToolbox
import AVFoundation
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Scores Vocal Removal (docs/audio.md) on songs whose vocals are known:
/// how much of the vocals is left, how much of the rest is kept, and how
/// long a buffer takes. Apple documents nothing of what its sound isolation
/// does with singing, so a new macOS may change these. The songs can't be
/// kept in the repository:
///
///     VOCALS_BENCH=<folder, or the address of a zip of one> [VOCALS_SONGS=12] \
///         swift test -c release -Xswiftc -enable-testing --filter VocalRemovalBenchmark
///
/// with songs as stem files (`*.stem.mp4`: the mix, drums, bass, the rest
/// and the vocals as five sound tracks), as the MUSDB18 set has them; its
/// free excerpts are
/// `https://github.com/sigsep/sigsep-mus-db/releases/download/v0.4.0/MUSDB18-7-STEMS.zip`.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["VOCALS_BENCH"] != nil))
struct VocalRemovalBenchmark {
    typealias Stereo = [[Float]]

    private static func songs() async throws -> [URL] {
        let place = try #require(ProcessInfo.processInfo.environment["VOCALS_BENCH"])
        var folder = URL(filePath: place)
        if place.hasPrefix("https://") {
            folder = FileManager.default.temporaryDirectory.appending(path: "amv-vocals-bench")
            if !FileManager.default.fileExists(atPath: folder.path) {
                let (zip, _) = try await URLSession.shared.download(from: try #require(URL(string: place)))
                let unzip = Process()
                unzip.executableURL = URL(filePath: "/usr/bin/ditto")
                unzip.arguments = ["-x", "-k", zip.path, folder.path]
                try unzip.run()
                unzip.waitUntilExit()
            }
        }
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        return files.filter { $0.lastPathComponent.hasSuffix(".stem.mp4") }.sorted { $0.path < $1.path }
    }

    /// Every sound track of a file, in order, at 44.1 kHz in stereo.
    private static func tracks(of url: URL) async throws -> [Stereo] {
        let asset = AVURLAsset(url: url)
        var all: [Stereo] = []
        for track in try await asset.loadTracks(withMediaType: .audio) {
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
            ])
            reader.add(output)
            let samples = try await OffPool.run {
                var samples: [Float] = []
                reader.startReading()
                while let buffer = output.copyNextSampleBuffer() {
                    guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
                    var chunk = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
                    _ = chunk.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
                    samples += chunk
                }
                return samples
            }
            all.append((0..<2).map { channel in stride(from: channel, to: samples.count, by: 2).map { samples[$0] } })
        }
        return all
    }

    /// `sound` through `unit`, 512 frames at a time, with a quarter second
    /// more to flush what it holds back; the mean and the longest time a
    /// buffer took, as shares of its own length.
    private static func run(_ unit: SoundEffectProcessor, over sound: Stereo) throws -> (sound: Stereo, mean: Double, worst: Double, slow: String) {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: AVAudioChannelCount(sound.count)))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512))
        let padded = sound.map { $0 + [Float](repeating: 0, count: 11_025) }
        var out = Stereo(repeating: [], count: sound.count), times: [Double] = []
        for at in stride(from: 0, to: padded[0].count - 512, by: 512) {
            buffer.frameLength = 512
            for channel in sound.indices {
                padded[channel].withUnsafeBufferPointer { buffer.floatChannelData![channel].update(from: $0.baseAddress! + at, count: 512) }
            }
            let began = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            unit.process(buffer.mutableAudioBufferList, frames: 512)
            times.append(Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - began) / 1e9 / (512 / 44_100))
            for channel in sound.indices { out[channel] += UnsafeBufferPointer(start: buffer.floatChannelData![channel], count: 512) }
        }
        // The first makes what the unit needs.
        let rest = times.dropFirst(), sorted = rest.sorted()
        let over = times.indices.dropFirst().filter { times[$0] > 0.5 }
        let slow = String(format: "99th %.0f%%, over half: ", 100 * sorted[sorted.count * 99 / 100]) + "\(over.prefix(6)) of \(times.count)"
        return (out, rest.reduce(0, +) / Double(rest.count), sorted.last ?? 0, slow)
    }

    private static func dot(_ a: ArraySlice<Float>, _ b: ArraySlice<Float>) -> Double { Double(vDSP.dot(a, b)) }

    /// `left` taken as so much of the vocals and so much of the rest: the
    /// share of each in dB, and how far it is from the rest alone (the
    /// signal-to-distortion ratio, which what the unit made up lowers too).
    private static func score(_ left: Stereo, vocals: Stereo, rest: Stereo) -> (vocals: Double, rest: Double, sdr: Double) {
        var vv = 1e-12, rr = 1e-12, vr = 0.0, vl = 0.0, rl = 0.0, off = 1e-12
        for channel in 0..<2 {
            // From 1 s: a unit hears a moment before it knows a voice.
            let range = 44_100..<min(left[channel].count, rest[channel].count)
            let v = vocals[channel][range], r = rest[channel][range], l = left[channel][range]
            vv += dot(v, v); rr += dot(r, r); vr += dot(v, r); vl += dot(v, l); rl += dot(r, l)
            off += Double(vDSP.distanceSquared(r, l))
        }
        let determinant = vv * rr - vr * vr
        func decibels(_ share: Double) -> Double { 20 * log10(max(abs(share), 1e-4)) }
        return (decibels((vl * rr - rl * vr) / determinant), decibels((rl * vv - vl * vr) / determinant), 10 * log10(rr / off))
    }

    /// Which formats the unit can be made for, by rate, buffer and kind of
    /// voice: the status of each step that fails, or its delay.
    @Test func whatTheUnitTakes() throws {
        for voice in [kAUSoundIsolationSoundType_HighQualityVoice, kAUSoundIsolationSoundType_Voice] {
            for rate in [22_050.0, 32_000, 44_100, 48_000, 96_000] {
                var line = "Measured: voice \(voice) at \(Int(rate)) Hz:"
                for channels in [1, 2] as [AVAudioChannelCount] {
                    for frames in [512, 1024, 4096, 8192] as [UInt32] {
                        line += " \(channels)ch/\(frames) \(Self.make(voice: Float(voice), rate: rate, channels: channels, frames: frames))"
                    }
                }
                print(line)
            }
        }
    }

    /// Whether the better voice is made for stereo, as the app makes it and
    /// bare, with and without its mix set first.
    @Test func whatStereoNeeds() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let better = Float(kAUSoundIsolationSoundType_HighQualityVoice)
        for _ in 0..<2 {
            let own = AudioEffectUnit(effectID: UUID(), kind: .vocalRemoval, format: format.streamDescription.pointee, maxFrames: 4096)
            print("Measured: better voice in stereo: the app's \(own.map { "ok(\(Int(($0.latency * 48_000).rounded())))" } ?? "none"), "
                + "bare \(Self.make(voice: better, rate: 48_000, channels: 2, frames: 4096)), "
                + "with its mix set \(Self.make(voice: better, rate: 48_000, channels: 2, frames: 4096, wet: 100))")
        }
    }

    /// Whether units are made while others play, as when songs cross over
    /// or a new player is swapped in: each plays a second of noise, and is
    /// kept, before the next is made. Then stereo again, which played
    /// units might change.
    @Test func howManyThereCanBeWhilePlaying() throws {
        let mono = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let stereo = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let noise = (0..<44_100).map { _ in Float.random(in: -0.1...0.1) }
        var units: [AudioEffectUnit] = [], tried: [String] = []
        for (kind, format) in Array(repeating: (EffectKind.vocalRemoval, mono), count: 8)
            + [(.vocalRemoval, stereo), (.voiceIsolation, stereo), (.vocalRemoval, stereo), (.vocalRemoval, mono)] {
            let unit = AudioEffectUnit(effectID: UUID(), kind: kind, format: format.streamDescription.pointee, maxFrames: 512)
            tried.append("\(kind == .vocalRemoval ? "better" : "plain") \(format.channelCount)ch \(unit == nil ? "refused" : "made")")
            guard let unit else { continue }
            _ = try Self.run(unit, over: Stereo(repeating: noise, count: Int(format.channelCount)))
            units.append(unit)
        }
        print("Measured: with those before it playing: " + tried.joined(separator: ", "))
        withExtendedLifetime(units) {}
    }

    /// How many units there can be at once, of each voice and for one
    /// channel or two, up to 24: every clip and layer with one, and each
    /// player swapped in beside the last, holds its own.
    @Test func howManyThereCanBe() throws {
        for (name, kind) in [("better", EffectKind.vocalRemoval), ("plain", .voiceIsolation)] {
            for channels in [1, 2] as [AVAudioChannelCount] {
                let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: channels))
                var units: [AudioEffectUnit] = []
                while units.count < 24, let unit = AudioEffectUnit(
                    effectID: UUID(), kind: kind, format: format.streamDescription.pointee, maxFrames: 4096
                ) { units.append(unit) }
                print("Measured: \(name) voice, \(channels)ch: \(units.count) at once")
            }
        }
    }

    private static func make(voice: Float, rate: Double, channels: AVAudioChannelCount, frames: UInt32, wet: Float? = nil) -> String {
        var description = AudioComponentDescription(
            componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_AUSoundIsolation,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0
        )
        var made: AudioUnit?
        guard let component = AudioComponentFindNext(nil, &description), AudioComponentInstanceNew(component, &made) == noErr, let unit = made
        else { return "none" }
        defer { AudioComponentInstanceDispose(unit) }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels) else { return "no format" }
        var stream = format.streamDescription.pointee, most = frames
        let size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var steps: [(String, OSStatus)] = []
        steps.append(("in", AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &stream, size)))
        steps.append(("out", AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &stream, size)))
        steps.append(("frames", AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &most, 4)))
        // Something to play, as the app gives it; never called here.
        var input = AURenderCallbackStruct(inputProc: { _, _, _, _, _, _ in noErr }, inputProcRefCon: nil)
        steps.append(("input", AudioUnitSetProperty(
            unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &input, UInt32(MemoryLayout<AURenderCallbackStruct>.size)
        )))
        if let wet {
            steps.append(("wet", AudioUnitSetParameter(unit, kAUSoundIsolationParam_WetDryMixPercent, kAudioUnitScope_Global, 0, wet, 0)))
        }
        steps.append(("voice", AudioUnitSetParameter(unit, kAUSoundIsolationParam_SoundToIsolate, kAudioUnitScope_Global, 0, voice, 0)))
        steps.append(("init", AudioUnitInitialize(unit)))
        let failed = steps.filter { $0.1 != noErr }.map { "\($0.0) \($0.1)" }
        guard failed.isEmpty else { return failed.joined(separator: "+") }
        defer { AudioUnitUninitialize(unit) }
        var latency: Float64 = 0, latencySize = UInt32(8)
        AudioUnitGetProperty(unit, kAudioUnitProperty_Latency, kAudioUnitScope_Global, 0, &latency, &latencySize)
        return "ok(\(Int((latency * rate).rounded())))"
    }

    @Test func takesTheVocalsOutOfSongs() async throws {
        // Held to the end: a description read from a format let go of is
        // whatever took its place.
        let stereo = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let mono = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        defer { withExtendedLifetime((stereo, mono)) {} }
        let format = stereo.streamDescription.pointee, one = mono.streamDescription.pointee
        var sums: [String: (vocals: Double, rest: Double, gain: Double, mean: Double, worst: Double, count: Double)] = [:]
        let most = Int(ProcessInfo.processInfo.environment["VOCALS_SONGS"] ?? "") ?? 12
        for song in try await Self.songs() where sums.values.first?.count ?? 0 < Double(most) {
            let tracks = try await Self.tracks(of: song)
            guard tracks.count == 5, let count = tracks.map({ $0[0].count }).min() else {
                print("Measured: \(song.lastPathComponent) has \(tracks.count) tracks")
                continue
            }
            let vocals = tracks[4].map { Array($0[0..<count]) }
            // Little sung in the excerpt says nothing.
            guard Self.dot(vocals[0][...], vocals[0][...]) / Double(count) > 1e-4 else { continue }
            let rest = (0..<2).map { vDSP.add(vDSP.add(tracks[1][$0][0..<count], tracks[2][$0][0..<count]), tracks[3][$0][0..<count]) }
            // The stems' own sum: the mix's track is encoded on its own.
            let mix = (0..<2).map { vDSP.add(rest[$0], vocals[$0]) }
            let before = Self.score(mix, vocals: vocals, rest: rest)
            var line = "Measured: \(song.lastPathComponent.prefix(24)), \(String(format: "%.1f", before.sdr)) dB as it is"
            func add(_ name: String, _ left: Stereo, mean: Double = 0, worst: Double = 0) {
                let after = Self.score(left, vocals: vocals, rest: rest)
                line += String(format: "; %@: vocals %.1f, rest %.1f, sdr %.1f", name, after.vocals, after.rest, after.sdr)
                let sum = sums[name] ?? (0, 0, 0, 0, 0, 0)
                sums[name] = (
                    sum.vocals + after.vocals, sum.rest + after.rest, sum.gain + after.sdr - before.sdr,
                    sum.mean + mean, max(sum.worst, worst), sum.count + 1
                )
            }
            // What the old karaoke trick leaves: the sides alone.
            add("sides", (0..<2).map { vDSP.multiply(0.5, vDSP.subtract(mix[$0], mix[1 - $0])) })
            // Each let go of before the next is made.
            if let remover = VocalRemover(effectID: UUID(), format: format, maxFrames: 512) {
                let removed = try Self.run(remover, over: mix)
                line += " [\(removed.slow)]"
                add("removed", removed.sound.map { Array($0[remover.delay..<remover.delay + count]) }, mean: removed.mean, worst: removed.worst)
                // What is left through another: a second pass may know a
                // voice the first left some of.
                if let again = VocalRemover(effectID: UUID(), format: format, maxFrames: 512) {
                    let twice = try Self.run(again, over: removed.sound)
                    let late = remover.delay + again.delay
                    add("twice", twice.sound.map { Array($0[late..<late + count]) }, mean: removed.mean + twice.mean, worst: twice.worst)
                } else {
                    line += "; no second remover"
                }
            } else {
                line += "; no remover"
            }
            // The better voice from one unit for both channels, and the
            // plainer one, as Voice Isolation has it.
            for (name, kind) in [("one stereo unit", EffectKind.vocalRemoval), ("plain voice", .voiceIsolation)] {
                guard let unit = AudioEffectUnit(effectID: UUID(), kind: kind, format: format, maxFrames: 512) else {
                    line += "; no \(name)"
                    continue
                }
                if kind == .voiceIsolation { unit.apply(Effect(kind: kind), at: .zero) }
                let delay = Int((unit.latency * 44_100).rounded())
                let voice = try Self.run(unit, over: mix)
                add(name, (0..<2).map { vDSP.subtract(mix[$0], voice.sound[$0][delay..<delay + count]) }, mean: voice.mean, worst: voice.worst)
            }
            // The middle's voice alone, from one unit rather than two.
            if let single = VocalRemover(effectID: UUID(), format: one, maxFrames: 512) {
                let middle = vDSP.multiply(0.5, vDSP.add(mix[0], mix[1]))
                let kept = try Self.run(single, over: [middle])
                let sung = vDSP.subtract(middle, kept.sound[0][single.delay..<single.delay + count])
                add("middle", (0..<2).map { vDSP.subtract(mix[$0], sung) }, mean: kept.mean, worst: kept.worst)
            } else {
                line += "; no middle"
            }
            print(line)
        }
        #expect(!sums.isEmpty, "No songs with vocals were found")
        for (name, sum) in sums.sorted(by: { $0.key < $1.key }) {
            print(String(
                format: "Measured: mean of %.0f songs, %@: vocals %.1f dB, rest %.1f dB, sdr %+.1f dB; a buffer takes %.1f%% of its length, %.1f%% at most",
                sum.count, name, sum.vocals / sum.count, sum.rest / sum.count, sum.gain / sum.count, 100 * sum.mean / sum.count, 100 * sum.worst
            ))
        }
    }
}
