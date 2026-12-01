import AVFoundation
import Foundation

/// Converts an MP3, which the app doesn't import (`MediaImporter.refuseMP3`),
/// to an AIFF it does, when the person asks it to on importing one.
enum MP3Conversion {
    /// Writes the sound of the MP3 at `url` to a 24-bit AIFF in `folder`,
    /// at its rate and channels, named as it is with `.aiff`, or with a
    /// number added where that name is taken, and returns where. Nothing
    /// is left in `folder` if it fails.
    static func aiff(from url: URL, into folder: URL) async throws -> URL {
        let handed = HandedOver(value: (url, folder))
        return try await Task.detached(priority: .userInitiated) {
            try convert(handed.value.0, into: handed.value.1)
        }.value
    }

    private static func convert(_ url: URL, into folder: URL) throws -> URL {
        let input = try AVAudioFile(forReading: url)
        let format = input.processingFormat
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVLinearPCMBitDepthKey: 24,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: true,
            AVLinearPCMIsNonInterleaved: false,
        ]
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = available(url.deletingPathExtension().lastPathComponent, in: folder)
        do {
            // Closed, and so finished, before it is imported.
            try withExtendedLifetime(try AVAudioFile(
                forWriting: destination, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false
            )) { output in
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 65_536) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                while input.framePosition < input.length {
                    try input.read(into: buffer)
                    guard buffer.frameLength > 0 else { break }
                    try output.write(from: buffer)
                }
            }
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        return destination
    }

    /// `name.aiff` in `folder`, or `name 2.aiff` and on where it is taken.
    private static func available(_ name: String, in folder: URL) -> URL {
        var candidate = folder.appending(path: "\(name).aiff")
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appending(path: "\(name) \(number).aiff")
            number += 1
        }
        return candidate
    }
}
