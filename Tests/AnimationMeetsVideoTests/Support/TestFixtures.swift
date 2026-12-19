import Foundation

/// Files the tests read from `Support/Fixtures`, made with ffmpeg in
/// codecs macOS can read but not write, so they can't be made here.
enum TestFixtures {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "Fixtures")

    /// A second of a 440 Hz tone at 0.25, 48 kHz stereo, as MP3 (128 kb/s,
    /// its priming marked, so it reads as 48,000 frames).
    static let mp3Tone = folder.appending(path: "tone-1s.mp3")

    /// The same tone as AC-3 (192 kb/s) in an MPEG-4 file, 49,152 frames.
    static let ac3Tone = folder.appending(path: "tone-1s-ac3.m4a")

    /// Four seconds of numbered frames as `h264` or `hevc` whose keyframes
    /// are open and listed as if they weren't (`OpenKeyframeMovieTests`).
    /// The H.264 is there as Matroska too.
    static func openGOP(_ codec: String, in container: String = "mp4") -> URL {
        folder.appending(path: "open-gop-\(codec).\(container)")
    }
}
