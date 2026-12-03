import AVFoundation
import CoreAudio
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Whether the recording code gets sound from this Mac's microphone,
/// apart from the app's own permission: run by hand with
/// `RECORDING_PROBE=1`, and only when this process (the terminal's) may
/// already use the microphone, so it never asks. Prints what it finds.
///
/// A take in the app that stays at 0:00 and ends "nothing recorded",
/// while this records, is the app's permission, not the code: an
/// ad-hoc-signed build isn't the copy macOS gave the microphone to.
///
///     RECORDING_PROBE=1 swift test --filter InputCaptureProbe
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["RECORDING_PROBE"] != nil))
struct InputCaptureProbe {
    /// Buffers and frames an input node's tap gets in 1.5 s, with the
    /// input unit set to `device` as `InputCapture` sets it, or left alone.
    private func frames(_ engine: AVAudioEngine, setDevice: AudioObjectID?) async throws -> (frames: Int, calls: Int) {
        let input = engine.inputNode
        if let setDevice, let unit = input.audioUnit {
            var id = setDevice
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, UInt32(MemoryLayout<AudioObjectID>.size))
        }
        let format = input.outputFormat(forBus: 0)
        let counted = Counter(), calls = Counter()
        // Called on AVFAudio's queue: not isolated to any actor.
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { @Sendable buffer, _ in
            calls.add()
            for _ in 0..<Int(buffer.frameLength) / 512 { counted.add() }
        }
        engine.prepare()
        try engine.start()
        try await Task.sleep(for: .seconds(1.5)) // real time: a probe: records for the time it reports on
        input.removeTap(onBus: 0)
        engine.stop()
        return (counted.value * 512, calls.value)
    }

    @Test func doesTheMicrophoneDeliverBuffers() async throws {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        print("InputCaptureProbe: microphone authorization \(status.rawValue) (3 is authorized)")
        guard status == .authorized else { return }
        let inputs = AudioDevices.inputs()
        print("InputCaptureProbe: inputs \(inputs.map(\.name))")
        let wanted = AudioDevices.defaultUID(input: true)
        let device = try #require(inputs.first(where: { $0.uid == wanted }) ?? inputs.first)

        let set = try await frames(AVAudioEngine(), setDevice: device.id)
        print("InputCaptureProbe: \(device.name), set as the app sets it: \(set.calls) buffers, \(set.frames) frames")
        let leftAlone = try await frames(AVAudioEngine(), setDevice: nil)
        print("InputCaptureProbe: default input left alone: \(leftAlone.calls) buffers, \(leftAlone.frames) frames")
    }

    /// The app's own path, as the Record button calls it, paused and
    /// playing.
    @MainActor @Test func doesARecorderTakeGetSound() async throws {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }
        for playing in [false, true] {
            let recorder = AudioRecorder()
            try await recorder.start(.input(uid: nil), player: AVPlayer(), from: .zero, playing: playing)
            try await Task.sleep(for: .seconds(1.5)) // real time: a probe: records for the time it reports on
            print("InputCaptureProbe: recorder, playing \(playing): \(recorder.seconds) s after 1.5 s")
            do {
                let take = try recorder.stop()
                try? FileManager.default.removeItem(at: take.url)
            } catch {
                print("InputCaptureProbe: stop threw \(error)")
            }
        }
    }
}
