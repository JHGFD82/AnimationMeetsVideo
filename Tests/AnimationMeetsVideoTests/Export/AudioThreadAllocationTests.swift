import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The audio taps' own mixing allocates nothing (F129, code-review-notes.md):
/// an allocation on the audio thread can wait on a lock inside malloc, and
/// a buffer late from it drops out of playback. Read offline, so it runs
/// everywhere; the taps' `process` is the same code as they play.
///
/// Counted by `AudioThreadAllocations`, which is process-wide, so the
/// suite is serialized; taps of other suites running beside it mix the
/// same code, and are counted too.
@Suite(.serialized)
struct AudioThreadAllocationTests {
    /// A project of two tones, each clip through every sound effect, with
    /// the EQ sweeping a bell and a shelf on (so its coefficients glide
    /// every buffer), a band switched on partway (so its sections change),
    /// and the compressor's threshold keyframed.
    static func heavyProject(seconds: Double) throws -> (EditingProject, [URL]) {
        var tones: [URL] = []
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        func at(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }
        for layer in 0..<2 {
            let tone = try AudioMixSupport.tone(frequency: 330 * Double(layer + 1), amplitude: 0.2, seconds: seconds)
            tones.append(tone)
            let media = MediaClip(
                name: "Tone \(layer)", kind: .audio, url: tone, duration: CMTime(seconds: seconds, preferredTimescale: 48_000),
                frameRate: 0, colorSpace: .rec709, codecName: "PCM", hasAudio: true
            )
            let imported = project.importClip(media, intoTimeline: timelineID)
            let clipID = try #require(imported).clipID
            let eqAdded = project.addEffect(.equalizer, toClip: clipID, in: timelineID)
            let eq = try #require(eqAdded)
            project.editEffect(eq, ofClip: clipID, in: timelineID) { effect in
                for (kind, from, to) in [(ControlKind.eqBell2, [500.0, -12, 2], [4000.0, 9, 4]), (.eqLowShelf, [200.0, 6, EqualizerBand.flatQ], [200.0, -6, EqualizerBand.flatQ])] {
                    guard let index = effect.controls.firstIndex(where: { $0.kind == kind }) else { continue }
                    effect.controls[index].enabled = true
                    effect.controls[index].number = AnimatedValue(ComponentValue(values: from), keyframes: [
                        Keyframe(time: at(0), value: ComponentValue(values: from)),
                        Keyframe(time: at(seconds), value: ComponentValue(values: to)),
                    ])
                }
                // Switched on halfway: off counts as flat, so its sections
                // appear then.
                if let index = effect.controls.firstIndex(where: { $0.kind == .eqHighShelf }) {
                    effect.controls[index].enabled = true
                    effect.controls[index].number = AnimatedValue(ComponentValue(values: [8000, 0, EqualizerBand.flatQ]), keyframes: [
                        Keyframe(time: at(seconds / 2), value: ComponentValue(values: [8000, 0, EqualizerBand.flatQ])),
                        Keyframe(time: at(seconds / 2 + 0.01), value: ComponentValue(values: [8000, -12, EqualizerBand.flatQ])),
                    ])
                }
            }
            let compressorAdded = project.addEffect(.compressor, toClip: clipID, in: timelineID)
            let compressor = try #require(compressorAdded)
            project.editEffect(compressor, ofClip: clipID, in: timelineID) { effect in
                guard let index = effect.controls.firstIndex(where: { $0.kind == .threshold }) else { return }
                effect.controls[index].number = AnimatedValue(ComponentValue(values: [-10]), keyframes: [
                    Keyframe(time: at(0), value: ComponentValue(values: [-10])),
                    Keyframe(time: at(seconds), value: ComponentValue(values: [-30])),
                ])
            }
            _ = project.addEffect(.limiter, toClip: clipID, in: timelineID)
            _ = project.addEffect(.vocalRemoval, toClip: clipID, in: timelineID)
            // Half wet: whole, it takes the tones away as not a voice.
            let isolationAdded = project.addEffect(.voiceIsolation, toClip: clipID, in: timelineID)
            let isolation = try #require(isolationAdded)
            project.editEffect(isolation, ofClip: clipID, in: timelineID) { effect in
                guard let index = effect.controls.firstIndex(where: { $0.kind == .isolation }) else { return }
                effect.controls[index].setComponent(0, to: 50, at: .zero)
            }
        }
        return (project, tones)
    }

    @Test func theTapsMixingAllocatesNothing() async throws {
        let (project, tones) = try Self.heavyProject(seconds: 2)
        defer { for tone in tones { try? FileManager.default.removeItem(at: tone) } }
        // Once first, uncounted: the Swift runtime fills its caches of
        // types and conformances, and its state for a thread's first checked
        // access, the first time each is needed, which a player does once
        // and not per buffer.
        _ = try await AudioMixSupport.loudest(of: project, meter: MixLevelMeter())
        let buffersBefore = AudioTapCounts.shared.snapshot.processTimes.reduce(0, +)
        AudioThreadAllocations.start()
        let read: Result<SIMD2<Float>, any Error>
        do { read = .success(try await AudioMixSupport.loudest(of: project, meter: MixLevelMeter())) } catch { read = .failure(error) }
        let counts = AudioThreadAllocations.stop()
        let loudest = try read.get()
        try #require(counts.hookCounts, "malloc's hook counted no allocation made on purpose, so this test can't count any")
        let buffers = AudioTapCounts.shared.snapshot.processTimes.reduce(0, +) - buffersBefore
        #expect(loudest.x > 0.01, "the mix was silent")

        // Every allocation's stack is kept while there are few, so each
        // can be told apart.
        try #require(counts.allocations == counts.stacks.count, "too many allocations to tell apart: \(counts.allocations)")
        // Two kinds are once per unit or thread, never per buffer: an Audio
        // Unit's own first render, and the Swift runtime's state for a
        // thread's first checked access, which an offline read's new thread
        // needs where a player's audio thread had it at its first buffer.
        func isFirstRender(_ stack: [UInt]) -> Bool { AudioThreadAllocations.symbols(of: stack).contains("AudioUnitRender") }
        func isThreadState(_ stack: [UInt]) -> Bool { AudioThreadAllocations.symbols(of: stack).contains { $0.contains("SwiftTLSContext") } }
        let firstRenders = counts.stacks.filter(isFirstRender).count
        let own = counts.stacks.filter { !isFirstRender($0) && !isThreadState($0) }

        var sites: [String: Int] = [:]
        for stack in counts.stacks { sites[AudioThreadAllocations.site(of: stack), default: 0] += 1 }
        let bySite = sites.sorted { $0.value > $1.value }.map { "\($0.value)× \($0.key)" }.joined(separator: "\n  ")
        let report = "\(counts.allocations) allocations (\(firstRenders) in units' first renders) and \(counts.frees) frees "
            + "over about \(buffers) buffers; by site:\n  \(bySite)\n"
        let file = FileManager.default.temporaryDirectory.appending(path: "audio-thread-allocations.txt")
        try? report.write(to: file, atomically: true, encoding: .utf8)
        print("AudioThreadAllocationTests: \(report)")
        #expect(own.isEmpty, "the taps' mixing allocated: \(report)")
        // Two tracks, each through a compressor, a limiter and voice
        // isolation.
        #expect(firstRenders <= 6, "Audio Units allocated past their first renders: \(report)")
    }
}
