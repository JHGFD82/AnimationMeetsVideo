import Accelerate
import AudioToolbox
import AVFoundation
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// What Apple's sound isolation unit does with sung vocals, measured on
/// songs whose vocals are known: whether what it takes for the voice can
/// be subtracted from a song to leave the rest of it (docs/audio.md,
/// "Vocal Removal"). The songs can't be kept in the repository:
///
///     ISOLATION_PROBE=<folder, or the address of a zip of one> [ISOLATION_SONGS=12] \
///         swift test --filter SoundIsolationProbe
///
/// with songs as Native Instruments stem files (`*.stem.mp4`: the mix,
/// drums, bass, the rest and the vocals as five sound tracks), as the
/// MUSDB18 set has them. It says how the unit is made (its latency and
/// parameters), how far its sound is behind what it was given, and for
/// each song and kind of voice how much of the vocals is left and how
/// much of the rest is kept.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["ISOLATION_PROBE"] != nil))
struct SoundIsolationProbe {
    typealias Stereo = [[Float]]

    // MARK: The unit

    /// A unit run over a whole song at once, 512 frames at a time.
    private static func isolate(_ sound: Stereo, rate: Double, voice: Float, wet: Float) throws -> (sound: Stereo, latency: Double) {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(sound.count)))
        let effect = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
            componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_AUSoundIsolation,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0
        ))
        let engine = AVAudioEngine(), player = AVAudioPlayerNode()
        engine.attach(player)
        engine.attach(effect)
        engine.connect(player, to: effect, format: format)
        engine.connect(effect, to: engine.mainMixerNode, format: format)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
        let unit = effect.audioUnit
        let set = AudioUnitSetParameter(unit, kAUSoundIsolationParam_SoundToIsolate, kAudioUnitScope_Global, 0, voice, 0)
        #expect(set == noErr, "voice \(voice): \(set)")
        AudioUnitSetParameter(unit, kAUSoundIsolationParam_WetDryMixPercent, kAudioUnitScope_Global, 0, wet, 0)
        // Half a second more than the song, to flush what the unit holds.
        let count = sound[0].count + Int(rate / 2)
        let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)))
        input.frameLength = AVAudioFrameCount(count)
        for (channel, samples) in sound.enumerated() {
            input.floatChannelData![channel].update(repeating: 0, count: count)
            input.floatChannelData![channel].update(from: samples, count: samples.count)
        }
        try engine.start()
        player.scheduleBuffer(input, completionHandler: nil)
        player.play()
        let piece = try #require(AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 512))
        var out = Stereo(repeating: [], count: sound.count)
        while out[0].count < count {
            guard try engine.renderOffline(512, to: piece) == .success else { break }
            for channel in out.indices { out[channel] += UnsafeBufferPointer(start: piece.floatChannelData![channel], count: Int(piece.frameLength)) }
        }
        var latency: Float64 = 0, size = UInt32(MemoryLayout<Float64>.size)
        AudioUnitGetProperty(unit, kAudioUnitProperty_Latency, kAudioUnitScope_Global, 0, &latency, &size)
        engine.stop()
        return (out, latency)
    }

    /// The unit's parameters, as it describes them.
    private static func describe() {
        var description = AudioComponentDescription(
            componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_AUSoundIsolation,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0
        )
        var made: AudioUnit?
        guard let component = AudioComponentFindNext(nil, &description), AudioComponentInstanceNew(component, &made) == noErr, let unit = made
        else { return print("ISO no unit") }
        defer { AudioComponentInstanceDispose(unit) }
        var size: UInt32 = 0
        AudioUnitGetPropertyInfo(unit, kAudioUnitProperty_ParameterList, kAudioUnitScope_Global, 0, &size, nil)
        var ids = [AudioUnitParameterID](repeating: 0, count: Int(size) / 4)
        AudioUnitGetProperty(unit, kAudioUnitProperty_ParameterList, kAudioUnitScope_Global, 0, &ids, &size)
        for id in ids {
            var info = AudioUnitParameterInfo()
            var infoSize = UInt32(MemoryLayout<AudioUnitParameterInfo>.size)
            AudioUnitGetProperty(unit, kAudioUnitProperty_ParameterInfo, kAudioUnitScope_Global, id, &info, &infoSize)
            let name = info.cfNameString?.takeUnretainedValue() as String? ?? "?"
            print("ISO parameter \(id) \(name): \(info.minValue)...\(info.maxValue), default \(info.defaultValue)")
        }
    }

    /// What the SDK's headers say of sound isolation, and any that name
    /// vocals.
    private static func headers() throws {
        func run(_ line: String) throws -> String {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(filePath: "/bin/sh")
            process.arguments = ["-c", line]
            process.standardOutput = pipe
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        }
        let find = "cd \"$(xcrun --show-sdk-path)/System/Library/Frameworks\"; "
        print("ISO headers\n" + (try run(find + "grep -rn -B12 -A4 'AUSoundIsolationSoundType\\|AUSoundIsolationParam_' AudioToolbox.framework/Headers/ | head -120")))
        print("ISO naming vocals\n" + (try run(find + "grep -rliE 'vocal|instrumental|source separation|stem' --include=*.h --include=*.swiftinterface . | head -40")))
        print("ISO lines\n" + (try run(find + "grep -rhiE 'vocals|instrumental|source separation|separat.*(voice|speech|music)' --include=*.h --include=*.swiftinterface . | cut -c1-240 | sort -u | head -60")))
    }

    // MARK: Songs

    private static func songs() async throws -> [URL] {
        let place = try #require(ProcessInfo.processInfo.environment["ISOLATION_PROBE"])
        var folder = URL(filePath: place)
        if place.hasPrefix("https://") {
            folder = FileManager.default.temporaryDirectory.appending(path: "amv-isolation-probe")
            if !FileManager.default.fileExists(atPath: folder.path) {
                let (zip, response) = try await URLSession.shared.download(from: try #require(URL(string: place)))
                print("ISO fetched \((response as? HTTPURLResponse)?.statusCode ?? 0)")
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

    /// Every sound track of a file, in order, as stereo at `rate`.
    private static func tracks(of url: URL, rate: Double) async throws -> [Stereo] {
        let asset = AVURLAsset(url: url)
        var all: [Stereo] = []
        for track in try await asset.loadTracks(withMediaType: .audio) {
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 2, AVSampleRateKey: rate,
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

    // MARK: Measuring

    private static func dot(_ a: ArraySlice<Float>, _ b: ArraySlice<Float>) -> Double {
        Double(vDSP.dot(a, b))
    }

    /// How many frames `late` is behind `sound`, up to `most`, by the
    /// loudest correlation over two seconds from `start`.
    private static func lag(of late: [Float], behind sound: [Float], start: Int, count: Int, most: Int) -> Int {
        var best = (lag: 0, value: -Double.infinity)
        sound.withUnsafeBufferPointer { sound in
            late.withUnsafeBufferPointer { late in
                for lag in 0...most where start + lag + count <= late.count {
                    var value: Float = 0
                    vDSP_dotpr(sound.baseAddress! + start, 1, late.baseAddress! + start + lag, 1, &value, vDSP_Length(count))
                    if Double(value) > best.value { best = (lag, Double(value)) }
                }
            }
        }
        return best.lag
    }

    /// `left` taken as so much of the vocals and so much of the rest, over
    /// the song: the shares of each, in dB, and how far what remains is
    /// from the rest alone (the signal-to-distortion ratio).
    private static func score(_ left: Stereo, vocals: Stereo, rest: Stereo, from: Int) -> (vocals: Double, rest: Double, sdr: Double) {
        var vv = 1e-12, rr = 1e-12, vr = 0.0, vl = 0.0, rl = 0.0, off = 1e-12
        for channel in 0..<2 {
            let end = min(left[channel].count, vocals[channel].count, rest[channel].count)
            let v = vocals[channel][from..<end], r = rest[channel][from..<end], l = left[channel][from..<end]
            vv += dot(v, v); rr += dot(r, r); vr += dot(v, r); vl += dot(v, l); rl += dot(r, l)
            off += Double(vDSP.distanceSquared(r, l))
        }
        let determinant = vv * rr - vr * vr
        let ofVocals = (vl * rr - rl * vr) / determinant, ofRest = (rl * vv - vl * vr) / determinant
        return (20 * log10(max(abs(ofVocals), 1e-6)), 20 * log10(max(abs(ofRest), 1e-6)), 10 * log10(rr / off))
    }

    @Test func whatTheUnitIs() throws {
        Self.describe()
        try Self.headers()
    }

    @Test func subtractsTheVoiceFromSongs() async throws {
        let rate = 48_000.0
        let songs = try await Self.songs()
        print("ISO \(songs.count) songs")
        var sums: [String: (vocals: Double, rest: Double, gain: Double, count: Double)] = [:]
        for song in songs.prefix(Int(ProcessInfo.processInfo.environment["ISOLATION_SONGS"] ?? "") ?? 12) {
            let tracks = try await Self.tracks(of: song, rate: rate)
            guard tracks.count == 5 else { print("ISO \(song.lastPathComponent): \(tracks.count) tracks"); continue }
            let vocals = tracks[4], drums = tracks[1], bass = tracks[2], other = tracks[3]
            let count = tracks.map { $0[0].count }.min()!
            let rest = (0..<2).map { c in vDSP.add(vDSP.add(drums[c][0..<count], bass[c][0..<count]), other[c][0..<count]) }
            // The stems' own sum: the mix's track is encoded on its own.
            let mix = (0..<2).map { c in vDSP.add(rest[c], vocals[c][0..<count]) }
            let power = Self.dot(vocals[0][0..<count], vocals[0][0..<count]) / Double(count)
            guard power > 1e-5 else { continue }
            let from = Int(rate)
            let before = Self.score(mix, vocals: vocals, rest: rest, from: from)
            var line = "ISO \(song.lastPathComponent.prefix(34)) mix \(String(format: "%.1f", before.sdr)) dB"
            func add(_ name: String, _ left: Stereo) {
                let after = Self.score(left, vocals: vocals, rest: rest, from: from)
                line += String(format: " | %@ vocals %.1f rest %.1f sdr %.1f", name, after.vocals, after.rest, after.sdr)
                let sum = sums[name] ?? (0, 0, 0, 0)
                sums[name] = (sum.vocals + after.vocals, sum.rest + after.rest, sum.gain + after.sdr - before.sdr, sum.count + 1)
            }
            // What the old karaoke trick leaves: the sides alone.
            add("sides", (0..<2).map { c in vDSP.multiply(0.5, vDSP.subtract(mix[c], mix[1 - c])) })
            for (name, voice) in [("high", Float(kAUSoundIsolationSoundType_HighQualityVoice)), ("voice", Float(kAUSoundIsolationSoundType_Voice))] {
                let dry = try Self.isolate(mix, rate: rate, voice: voice, wet: 0)
                let lag = Self.lag(of: dry.sound[0], behind: mix[0], start: from, count: Int(rate), most: 9600)
                let clock = ContinuousClock(), began = clock.now
                let wet = try Self.isolate(mix, rate: rate, voice: voice, wet: 100)
                let took = clock.now - began
                let wetLag = Self.lag(of: wet.sound[0], behind: mix[0], start: from, count: Int(rate), most: 9600)
                let error = vDSP.maximumMagnitude(vDSP.subtract(dry.sound[0][from + lag..<count + lag], mix[0][from..<count]))
                line += " [\(name) says \(wet.latency * rate), dry \(lag) (off \(String(format: "%.1e", error))), wet \(wetLag), took \(took)]"
                add(name, (0..<2).map { c in vDSP.subtract(mix[c], wet.sound[c][lag..<lag + count]) })
            }
            print(line)
            fflush(stdout)
        }
        for (name, sum) in sums {
            print(String(format: "ISO MEAN %@: vocals %.1f dB, rest %.1f dB, sdr %+.1f dB over %.0f songs", name, sum.vocals / sum.count, sum.rest / sum.count, sum.gain / sum.count, sum.count))
        }
    }
}
