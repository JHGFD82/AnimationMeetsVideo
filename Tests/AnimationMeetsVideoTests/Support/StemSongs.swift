import AVFoundation
import Foundation
import Testing

/// Songs whose vocals are known, for `VocalRemovalBenchmark` and
/// `SungRangesBenchmark`: stem files (`*.stem.mp4`: the mix, drums, bass,
/// the rest and the vocals as five sound tracks), as the MUSDB18 set has
/// them, in the folder `VOCALS_BENCH` names, or in the zip at the address
/// it gives. They can't be kept in the repository.
enum StemSongs {
    typealias Stereo = [[Float]]

    static let areGiven = ProcessInfo.processInfo.environment["VOCALS_BENCH"] != nil

    static func files() async throws -> [URL] {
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
    static func tracks(of url: URL) async throws -> [Stereo] {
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
}
