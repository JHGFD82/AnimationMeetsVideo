import AVFoundation
@testable import AnimationMeetsVideo

/// A capture that hands its writer one buffer of sound when it starts, or
/// nothing at all.
final class StandInCapture: AudioCapture {
    private let avFormat = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
    private let delivers: Bool
    var format: AudioStreamBasicDescription { avFormat.streamDescription.pointee }
    let latency = 0.0

    init(delivers: Bool) {
        self.delivers = delivers
    }

    func start(writing writer: TakeWriter) throws {
        guard delivers, let buffer = AVAudioPCMBuffer(pcmFormat: avFormat, frameCapacity: 4800) else { return }
        buffer.frameLength = 4800
        buffer.floatChannelData![0].update(repeating: 0.25, count: 4800)
        writer.write(buffer.audioBufferList, frames: 4800, hostTime: 0)
    }

    func stop() {}
}
