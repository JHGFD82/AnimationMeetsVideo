import AVFoundation
import Foundation
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// MP3 isn't imported (`MediaImporter.refuseMP3`): importing one asks to
/// convert it to AIFF, and imports that, or leaves it out.
@MainActor @Suite struct MP3ImportTests {
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-mp3-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// The fixture, copied into `folder` as `name`.
    private func mp3(named name: String = "tone-1s.mp3", in folder: URL) throws -> URL {
        let url = folder.appending(path: name)
        try FileManager.default.copyItem(at: TestFixtures.mp3Tone, to: url)
        return url
    }

    @Test func mp3IsRefusedAndOtherSoundIsNot() async throws {
        await #expect(throws: MediaImportError.mp3(movie: false)) { try await MediaImporter.refuseMP3(at: TestFixtures.mp3Tone) }
        try await MediaImporter.refuseMP3(at: TestFixtures.ac3Tone)
        // A file that can't be read is left to the import to report.
        try await MediaImporter.refuseMP3(at: URL(fileURLWithPath: "/nonexistent/gone.mp3"))
    }

    @Test func anMP3IsConvertedToAnAIFFOfItsSound() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let aiff = try await MP3Conversion.aiff(from: TestFixtures.mp3Tone, into: folder)
        #expect(aiff.lastPathComponent == "tone-1s.aiff")
        let file = try AVAudioFile(forReading: aiff)
        #expect(file.fileFormat.settings[AVFormatIDKey] as? UInt32 == kAudioFormatLinearPCM)
        #expect(file.fileFormat.channelCount == 2)
        #expect(file.length == 48_000)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let peak = (0..<Int(buffer.frameLength)).reduce(Float(0)) { max($0, abs(buffer.floatChannelData![0][$1])) }
        #expect(abs(peak - 0.25) < 0.02, "peak \(peak)")
        // A name already taken gets a number.
        let again = try await MP3Conversion.aiff(from: TestFixtures.mp3Tone, into: folder)
        #expect(again.lastPathComponent == "tone-1s 2.aiff")
        #expect(try await MediaImporter.importClip(at: again, packageURL: nil).kind == .audio)
    }

    /// Converted beside the MP3 when the project references its media in
    /// place, asked once for all of them, and the MP3 left as it was.
    @Test func importingMP3sAsksOnceAndImportsTheirAIFFs() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try mp3(named: "First.mp3", in: folder), second = try mp3(named: "Second.mp3", in: folder)
        let wav = try AudioMixSupport.tone(frequency: 440, seconds: 0.5)
        defer { try? FileManager.default.removeItem(at: wav) }
        var project = EditingProject.empty
        let binding = Binding(get: { project }, set: { project = $0 })
        var asked: [[URL]] = []
        var errors: [String] = []
        let imported = await MediaImportFlow.importFiles(
            [first, wav, second], copying: [], packageURL: nil, project: binding,
            convertingMP3: { asked.append($0); return true }, onError: { errors.append($0) }
        )
        #expect(asked == [[first, second]])
        #expect(errors.isEmpty)
        #expect(imported.map(\.name) == ["First", wav.deletingPathExtension().lastPathComponent, "Second"])
        #expect(imported.map { $0.url?.lastPathComponent } == ["First.aiff", wav.lastPathComponent, "Second.aiff"])
        #expect(imported[0].url?.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL)
        #expect(FileManager.default.fileExists(atPath: first.path))
    }

    @Test func declinedMP3sAreLeftOutWithoutAnError() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let mp3 = try mp3(in: folder)
        var project = EditingProject.empty
        let binding = Binding(get: { project }, set: { project = $0 })
        var errors: [String] = []
        let imported = await MediaImportFlow.importFiles(
            [mp3], copying: [], packageURL: nil, project: binding, convertingMP3: { _ in false }, onError: { errors.append($0) }
        )
        #expect(imported.isEmpty)
        #expect(errors.isEmpty)
        #expect(project.clips.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["tone-1s.mp3"])
    }

    /// A project that copies its imports gets the AIFF in its `Media/`
    /// folder, made there, with nothing left beside the MP3.
    @Test func aProjectCopyingImportsGetsTheAIFFInItsMediaFolder() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let mp3 = try mp3(in: folder)
        let package = folder.appending(path: "Project.amv", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        var project = EditingProject.empty
        let binding = Binding(get: { project }, set: { project = $0 })
        let imported = await MediaImportFlow.importFiles(
            [mp3], copying: [mp3], packageURL: package, project: binding, convertingMP3: { _ in true }, onError: { _ in }
        )
        let url = try #require(imported.first?.url)
        #expect(url.standardizedFileURL == package.appending(path: "Media/tone-1s.aiff").standardizedFileURL)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["Project.amv", "tone-1s.mp3"])
    }
}
