import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Vocal Removal: the switch in a Music layer's header, and the sound with
/// the voice taken out (docs/audio.md, "Vocal Removal").
@Suite struct VocalRemovalTests {
    // MARK: The switch

    /// A project of one song on a Music layer in Main.
    private func song(playing url: URL = URL(filePath: "/dev/null"), seconds: Double = 1) throws -> (EditingProject, layerID: UUID) {
        var (project, _, layerID) = try AudioMixSupport.project(playing: url, seconds: seconds)
        project.updateLayer(layerID, in: project.rootTimelineID) { $0.kind = .music }
        return (project, layerID)
    }

    @Test func theSwitchPutsItBeforeTheLayersOtherEffectsAndKeepsItsSettings() throws {
        var (project, layerID) = try song()
        let main = project.rootTimelineID
        func layer() throws -> TimelineLayer { try #require(project.timeline(id: main)?.layer(id: layerID)) }
        project.addEffect(.compressor, toLayer: layerID, in: main)
        #expect(try layer().canRemoveVocals && !layer().removesVocals)

        project.setVocalsRemoved(true, ofLayer: layerID, in: main)
        #expect(try layer().removesVocals)
        // First: it hears the song before anything shapes it.
        #expect(try layer().audioEffects.map(\.kind) == [.vocalRemoval, .compressor])
        let added = try #require(try layer().audioEffects.first)
        project.editEffect(added.id, ofLayer: layerID, in: main) { $0.controls[0].setComponent(0, to: 70, at: .zero) }

        project.setVocalsRemoved(false, ofLayer: layerID, in: main)
        #expect(try !layer().removesVocals)
        project.setVocalsRemoved(true, ofLayer: layerID, in: main)
        let again = try #require(try layer().audioEffects.first)
        #expect(again.id == added.id && again.enabled)
        #expect(again.controls[0].values(at: .zero) == [70])
        #expect(try layer().audioEffects.count == 2)
    }

    @Test func onlyMusicLayersHaveTheSwitch() throws {
        var (project, _, layerID) = try AudioMixSupport.project(playing: URL(filePath: "/dev/null"))
        let main = project.rootTimelineID
        project.updateLayer(layerID, in: main) { $0.kind = .sound }
        project.setVocalsRemoved(true, ofLayer: layerID, in: main)
        #expect(project.timeline(id: main)?.layer(id: layerID)?.audioEffects.isEmpty == true)
    }

    /// The music is the project's: switched in a nested timeline, it is
    /// switched in Main.
    @Test func theSwitchInANestedTimelineIsMains() throws {
        var (project, layerID) = try song()
        let part = project.addTimeline(name: "Part", frameSize: CGSize(width: 320, height: 180), frameRate: 24, colorSpace: .rec709)
        let nest = TimelineClip(source: .timeline(part), startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 1, timescale: 1))
        project.updateTimeline(project.rootTimelineID) { $0.layers.insert(TimelineLayer(customName: nil, clips: [nest]), at: 0) }
        let view = MusicView(timelineID: part)
        project[musicIn: view].setVocalsRemoved(true, ofLayer: layerID, in: part)
        #expect(project.timeline(id: project.rootTimelineID)?.layer(id: layerID)?.removesVocals == true)
    }

    /// Once a layer has its Vocal Removal, the switch is a value the taps
    /// read, not a reason to build the viewer's item again; an export
    /// leaves out one switched off.
    @Test func theSwitchDoesntBuildTheItemAgain() throws {
        var (project, layerID) = try song()
        let main = project.rootTimelineID
        project.setVocalsRemoved(true, ofLayer: layerID, in: main)
        let on = project
        project.setVocalsRemoved(false, ofLayer: layerID, in: main)
        #expect(StructureKey(project: project) == StructureKey(project: on))
        #expect(MixCurves.of(project, forPreview: true).effects[layerID]?.map(\.kind) == [.vocalRemoval])
        #expect(MixCurves.of(project).effects[layerID] == nil)
        // Any other effect switched off is still out of the viewer's.
        let added = project.addEffect(.compressor, toLayer: layerID, in: main)
        let compressor = try #require(added)
        let with = StructureKey(project: project)
        project.editEffect(compressor, ofLayer: layerID, in: main) { $0.enabled = false }
        #expect(StructureKey(project: project) != with)
    }

    /// Switched off in the viewer, the song is itself, where it was placed;
    /// the viewer's build and its curves count the same delay.
    @Test func switchedOffTheViewersBuildKeepsItsDelay() async throws {
        let url = try AudioMixSupport.tone(frequency: 440, seconds: 1)
        defer { try? FileManager.default.removeItem(at: url) }
        var (project, layerID) = try song(playing: url)
        let main = project.rootTimelineID
        project.setVocalsRemoved(true, ofLayer: layerID, in: main)
        project.setVocalsRemoved(false, ofLayer: layerID, in: main)
        let viewed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: main, forPreview: true)
        #expect(viewed.audioTracks.first.map { $0.latency > 0.03 } ?? false)
        let exported = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: main)
        #expect(exported.audioTracks.first?.latency == 0)
    }

    // MARK: The sound

    private static let rate = 48_000.0

    /// Runs `sound` (the same on both channels) through a remover taking
    /// out `amount` percent, in buffers of changing sizes. Returns the
    /// right channel and how late it is.
    private func removed(_ sound: [Float], amount: Double) throws -> (sound: [Float], delay: Int) {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 2))
        let remover = try #require(VocalRemover(effectID: UUID(), format: format.streamDescription.pointee, maxFrames: 4096))
        var effect = Effect(kind: .vocalRemoval)
        effect.controls[0].setComponent(0, to: amount, at: .zero)
        remover.apply(effect, from: .zero, to: .zero)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096))
        var out: [Float] = [], at = 0
        let sizes = [512, 4096, 37, 1024, 471]
        while at < sound.count {
            let frames = min(sizes[out.count % sizes.count], sound.count - at)
            buffer.frameLength = AVAudioFrameCount(frames)
            for channel in 0..<2 {
                sound.withUnsafeBufferPointer { buffer.floatChannelData![channel].update(from: $0.baseAddress! + at, count: frames) }
            }
            remover.process(buffer.mutableAudioBufferList, frames: frames)
            out += UnsafeBufferPointer(start: buffer.floatChannelData![1], count: frames)
            at += frames
        }
        return (out, remover.delay)
    }

    private func power(_ sound: ArraySlice<Float>) -> Double {
        sound.reduce(0) { $0 + Double($1) * Double($1) } / Double(max(1, sound.count))
    }

    /// Made for whatever a song's file is, or it would play whole: an
    /// effect whose unit can't be made is left out of the mix.
    @Test(arguments: [22_050.0, 44_100, 48_000, 96_000], [1, 2] as [AVAudioChannelCount])
    func itIsMadeAtEveryRate(rate: Double, channels: AVAudioChannelCount) throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels))
        for frames in [512, 4096] {
            let made = SoundEffects.processor(effectID: UUID(), kind: .vocalRemoval, format: format.streamDescription.pointee, maxFrames: frames)
            let remover = try #require(made as? VocalRemover)
            // What the mix makes up for is measured at 48 kHz.
            #expect(abs(Double(remover.delay) / rate - AudioEffectUnit.latency(of: .vocalRemoval)) < 0.002)
        }
    }

    /// With nothing taken out the sound is itself, held back by the unit's
    /// delay to the sample, however it is cut into buffers.
    @Test func takingNothingOutGivesTheSoundBack() throws {
        var generator = SeededGenerator(state: 7)
        let noise = (0..<48_000).map { _ in Float.random(in: -0.5...0.5, using: &generator) }
        let (out, delay) = try removed(noise, amount: 0)
        #expect(delay > 1000)
        #expect(out[..<delay].allSatisfy { $0 == 0 })
        #expect(Array(out[delay...]) == Array(noise[..<(noise.count - delay)]))
    }

    /// Switched off as it plays, the voice comes back over one buffer, with
    /// no step, and from then on the sound is itself.
    @Test func switchedOffAsItPlaysTheVoiceFadesBackIn() throws {
        let words = try speech()
        let size = 1024, turn = 60
        try #require(words.count > (turn + 20) * size)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(size)))
        buffer.frameLength = AVAudioFrameCount(size)
        func run(switchedOffAt turn: Int?) throws -> (sound: [Float], delay: Int) {
            let remover = try #require(VocalRemover(effectID: UUID(), format: format.streamDescription.pointee, maxFrames: size))
            var effect = Effect(kind: .vocalRemoval)
            var out: [Float] = []
            for index in 0..<80 {
                if index == turn { effect.enabled = false }
                words.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress! + index * size, count: size) }
                remover.apply(effect, from: .zero, to: .zero)
                remover.process(buffer.mutableAudioBufferList, frames: size)
                out += UnsafeBufferPointer(start: buffer.floatChannelData![0], count: size)
            }
            return (out, remover.delay)
        }
        let (switched, delay) = try run(switchedOffAt: turn)
        let kept = try run(switchedOffAt: nil).sound
        let at = turn * size
        // The buffer it is switched in starts as if it hadn't been.
        #expect(abs(switched[at] - kept[at]) < 1e-4)
        #expect(Array(switched[(at + size)...]) == Array(words[(at + size - delay)..<(80 * size - delay)]))
    }

    /// Its place in the mix makes up for the delay: a tone through it is
    /// heard from the start, and as loud, since no one is singing.
    @Test func aToneIsKeptInAWholeMix() async throws {
        let url = try AudioMixSupport.tone(frequency: 440, seconds: 2)
        defer { try? FileManager.default.removeItem(at: url) }
        var (project, layerID) = try song(playing: url, seconds: 2)
        project.setVocalsRemoved(true, ofLayer: layerID, in: project.rootTimelineID)
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        #expect(composed.audioTracks.first.map { $0.latency > 0.03 } ?? false)
        let level = try await AudioMixSupport.loudest(of: project, after: 0.5)
        #expect(abs(level.x - 0.25) < 0.05)
        #expect(abs(level.y - 0.25) < 0.05)
    }

    /// Whole, from a song's file at 44.1 kHz on a Music layer: the switch
    /// takes the voice out of the mix that is read as playback hears it,
    /// and out of an export.
    @Test func theSwitchIsHeardInPlaybackAndExports() async throws {
        let words = try speech(rate: 44_100)
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-vocals-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "song.wav")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(words.count)))
        buffer.frameLength = AVAudioFrameCount(words.count)
        for channel in 0..<2 { buffer.floatChannelData![channel].update(from: words, count: words.count) }
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        let seconds = Double(words.count) / 44_100
        try #require(seconds > 2)

        var (project, layerID) = try song(playing: url, seconds: seconds)
        let main = project.rootTimelineID
        func exported(_ name: String) async throws -> Double {
            let mix = folder.appending(path: name)
            try await AudioExport.exportMix(project: project, timelineID: main, loudness: .asMixed, to: mix)
            let file = try AVAudioFile(forReading: mix)
            let read = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
            try file.read(into: read)
            return power(Array(UnsafeBufferPointer(start: read.floatChannelData![0], count: Int(read.frameLength)))[48_000...])
        }
        let (heard, saved) = (try await AudioMixSupport.loudest(of: project, after: 1), try await exported("with.wav"))
        project.setVocalsRemoved(true, ofLayer: layerID, in: main)
        let (heardAfter, savedAfter) = (try await AudioMixSupport.loudest(of: project, after: 1), try await exported("without.wav"))
        #expect(heardAfter.x < heard.x * 0.6, "\(heardAfter.x) of \(heard.x)")
        #expect(10 * log10(savedAfter / saved) < -10)
    }

    /// Spoken words from the system's voice.
    private func speech(rate: Int = 48_000) throws -> [Float] {
        let folder = FileManager.default.temporaryDirectory
        let aiff = folder.appending(path: "amv-vocals-\(UUID().uuidString).aiff")
        let wav = aiff.deletingPathExtension().appendingPathExtension("wav")
        defer { for url in [aiff, wav] { try? FileManager.default.removeItem(at: url) } }
        for (path, arguments) in [
            ("/usr/bin/say", ["-o", aiff.path, "The quick brown fox jumps over the lazy dog, again and again and again."]),
            ("/usr/bin/afconvert", ["-f", "WAVE", "-d", "LEF32@\(rate)", "-c", "1", aiff.path, wav.path]),
        ] {
            let process = Process()
            process.executableURL = URL(filePath: path)
            process.arguments = arguments
            try process.run()
            process.waitUntilExit()
        }
        let file = try AVAudioFile(forReading: wav)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }

    /// A voice is taken out, and half of it at half the amount: what is
    /// subtracted lines up with it, or little would cancel.
    @Test func aVoiceIsTakenOut() throws {
        let words = try speech()
        try #require(words.count > 96_000 && power(words[...]) > 1e-5, "The system's voice said nothing")
        func left(_ amount: Double) throws -> Double {
            let (out, delay) = try removed(words, amount: amount)
            // From 1 s: the unit hears a moment before it knows a voice.
            return 10 * log10(power(out[(48_000 + delay)...]) / power(words[48_000..<(words.count - delay)]))
        }
        let whole = try left(100), half = try left(50)
        #expect(whole < -10, "\(whole) dB of the voice is left")
        #expect(abs(half + 6) < 1.5, "\(half) dB of the voice is left at half")
    }
}
