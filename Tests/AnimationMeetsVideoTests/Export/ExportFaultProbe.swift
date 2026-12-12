import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Exports that can't finish: a full disk, a folder the app can't write
/// to, a disk taken away while it writes, and a stop. Each must end, say
/// what to do (`ErrorAdvice`), and leave nothing in the folder, neither
/// a file at the destination nor its hidden partial (plan, phase 8,
/// "Export"; code-review-notes.md). The disks are small images it makes
/// and attaches itself, hidden from the Finder, so it runs alone and
/// only when asked:
///
///     EXPORT_FAULTS=1 swift test --filter ExportFaultProbe
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["EXPORT_FAULTS"] != nil))
struct ExportFaultProbe {
    /// A disk image of `megabytes`, attached in /Volumes as a disk is, so
    /// its folder goes when it is taken away.
    private final class Disk {
        let image: URL
        let mount: URL
        private(set) var attached = false

        init(megabytes: Int) throws {
            let base = FileManager.default.temporaryDirectory.appending(path: "amv-fault-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            image = base.appending(path: "disk.dmg")
            let name = "AMVFault-\(UUID().uuidString.prefix(8))"
            try Self.hdiutil(["create", "-size", "\(megabytes)m", "-fs", "HFS+", "-volname", name, "-type", "UDIF", image.path])
            try Self.hdiutil(["attach", "-nobrowse", image.path])
            mount = URL(filePath: "/Volumes/\(name)", directoryHint: .isDirectory)
            attached = true
        }

        func detach() throws {
            guard attached else { return }
            try Self.hdiutil(["detach", "-force", mount.path])
            attached = false
        }

        deinit {
            try? detach()
            try? FileManager.default.removeItem(at: image.deletingLastPathComponent())
        }

        /// What the export left in the disk's top folder, the volume's
        /// own hidden folders aside.
        var leftOver: [String] {
            let own: Set = [".fseventsd", ".Trashes", ".Spotlight-V100", ".TemporaryItems", ".DS_Store"]
            return ((try? FileManager.default.contentsOfDirectory(atPath: mount.path)) ?? []).filter { !own.contains($0) }
        }

        static func hdiutil(_ arguments: [String]) throws {
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/hdiutil")
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw CompositionError.exportFailed("hdiutil \(arguments.first ?? "") ended with \(process.terminationStatus)")
            }
        }
    }

    private final class Progress: @unchecked Sendable {
        private let lock = NSLock()
        private var fraction = 0.0
        func set(_ value: Double) { lock.withLock { fraction = max(fraction, value) } }
        var value: Double { lock.withLock { fraction } }
    }

    /// A timeline playing a tone `seconds` long: picture and sound to
    /// write as a movie, sound for a mix.
    private func project(seconds: Double) throws -> (EditingProject, tone: URL) {
        let tone = try AudioMixSupport.tone(frequency: 440, seconds: seconds)
        let (project, _, _) = try AudioMixSupport.project(playing: tone, seconds: seconds)
        return (project, tone)
    }

    /// A 4K timeline holding a 4K still for `seconds`: frames to composite
    /// and encode at full size, slow enough to be stopped or have its disk
    /// taken away partway.
    private func movieProject(seconds: Double) throws -> (EditingProject, still: URL) {
        let size = CGSize(width: 3840, height: 2160)
        let still = FileManager.default.temporaryDirectory.appending(path: "amv-fault-still-\(UUID().uuidString).png")
        try GraphicsProbe.writeBox(to: still, frame: size, box: CGSize(width: 1920, height: 1080))
        var project = EditingProject.empty
        let root = try #require(project.timelines.firstIndex(id: project.rootTimelineID))
        project.timelines[root].frameSize = size
        let media = MediaClip(
            name: "Still", kind: .image, url: still, duration: CMTime(seconds: seconds, preferredTimescale: 600),
            frameRate: 0, colorSpace: .rec709, codecName: "PNG"
        )
        _ = project.importClip(media, intoTimeline: project.rootTimelineID)
        print("ExportFaultProbe movie timeline: \(project.timelines[root].duration.seconds) s at \(size)")
        return (project, still)
    }

    private func report(_ what: String, _ error: Error) {
        print("ExportFaultProbe \(what): cause \(String(describing: ErrorAdvice.cause(of: error))), says \u{201C}\(ErrorAdvice.sentence(for: error))\u{201D}; \(ErrorAdvice.chain(of: error))")
    }

    @Test func aFullDiskSaysSoAndLeavesNothing() async throws {
        let (project, tone) = try project(seconds: 60)
        defer { try? FileManager.default.removeItem(at: tone) }
        for movie in [true, false] {
            let disk = try Disk(megabytes: 4)
            let url = disk.mount.appending(path: movie ? "Cut.mov" : "Cut.wav")
            do {
                if movie {
                    try await CompositionExporter.export(project: project, timelineID: project.rootTimelineID, preset: .proRes422, to: url)
                } else {
                    try await AudioExport.exportMix(project: project, timelineID: project.rootTimelineID, loudness: .asMixed, to: url)
                }
                Issue.record("A \(movie ? "movie" : "mix") of a minute fitted in 4 MB")
            } catch {
                report(movie ? "full disk, movie" : "full disk, mix", error)
                #expect(ErrorAdvice.cause(of: error) == .noSpace)
            }
            #expect(disk.leftOver.isEmpty, "left \(disk.leftOver)")
        }
    }

    @Test func aFolderItCantWriteToSaysSoAndLeavesNothing() async throws {
        let (project, tone) = try project(seconds: 2)
        defer { try? FileManager.default.removeItem(at: tone) }
        let disk = try Disk(megabytes: 32)
        let folder = disk.mount.appending(path: "Locked", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        for movie in [true, false] {
            let url = folder.appending(path: movie ? "Cut.mov" : "Cut.wav")
            do {
                if movie {
                    try await CompositionExporter.export(project: project, timelineID: project.rootTimelineID, preset: .proRes422, to: url)
                } else {
                    try await AudioExport.exportMix(project: project, timelineID: project.rootTimelineID, loudness: .asMixed, to: url)
                }
                Issue.record("A \(movie ? "movie" : "mix") was written into a folder without write permission")
            } catch {
                report(movie ? "no permission, movie" : "no permission, mix", error)
                #expect(ErrorAdvice.cause(of: error) == .noPermission)
            }
            #expect(((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).isEmpty)
        }
    }

    /// The disk detached by force while the movie is written: the export
    /// must end, not wait for good, and say the disk can't be reached.
    @Test func aDiskTakenAwayEndsTheExportAndSaysSo() async throws {
        let (project, still) = try movieProject(seconds: 600)
        defer { try? FileManager.default.removeItem(at: still) }
        let disk = try Disk(megabytes: 2048)
        let url = disk.mount.appending(path: "Cut.mov")
        let progress = Progress()
        let export = Task {
            try await CompositionExporter.export(
                project: project, timelineID: project.rootTimelineID, preset: .proRes422, to: url,
                progress: { progress.set($0) }
            )
        }
        let began = ContinuousClock.now
        try await waitUntil("the movie to be under way", limit: .seconds(120)) { progress.value > 0.15 }
        let at = progress.value
        let underWay = ContinuousClock.now - began
        try disk.detach()
        print("ExportFaultProbe disk taken away: at \(at) after \(underWay), detached at \(progress.value), \(ContinuousClock.now - began) in")
        let started = ContinuousClock.now
        do {
            try await export.value
            Issue.record("The export finished on a disk taken away, \(ContinuousClock.now - started) after; the file is there: \(FileManager.default.fileExists(atPath: url.path))")
        } catch {
            report("disk taken away", error)
            print("ExportFaultProbe disk taken away: ended \(ContinuousClock.now - started) after, at progress \(progress.value)")
            #expect(ErrorAdvice.cause(of: error) == .unreachable)
        }
    }

    /// Stopped partway, the export throws `CancellationError` and leaves
    /// no partial file.
    @Test func aStoppedExportLeavesNothing() async throws {
        let (movieProject, still) = try movieProject(seconds: 600)
        let (project, tone) = try project(seconds: 600)
        defer {
            try? FileManager.default.removeItem(at: still)
            try? FileManager.default.removeItem(at: tone)
        }
        let disk = try Disk(megabytes: 2048)
        for movie in [true, false] {
            let url = disk.mount.appending(path: movie ? "Cut.mov" : "Cut.wav")
            let progress = Progress()
            let export = Task {
                if movie {
                    try await CompositionExporter.export(
                        project: movieProject, timelineID: movieProject.rootTimelineID, preset: .proRes422, to: url,
                        progress: { progress.set($0) }
                    )
                } else {
                    try await AudioExport.exportMix(
                        project: project, timelineID: project.rootTimelineID, loudness: .asMixed, to: url,
                        progress: { progress.set($0) }
                    )
                }
            }
            try await waitUntil("the export to be under way", limit: .seconds(120)) { progress.value > 0.15 }
            let at = progress.value
            export.cancel()
            let started = ContinuousClock.now
            do {
                try await export.value
                Issue.record("A stopped \(movie ? "movie" : "mix") finished: stopped at \(at), ended \(ContinuousClock.now - started) after, left \(disk.leftOver)")
            } catch {
                print("ExportFaultProbe stopped \(movie ? "movie" : "mix"): at \(at), ended \(ContinuousClock.now - started) after with \(error)")
                #expect(error is CancellationError, "\(error)")
            }
            #expect(disk.leftOver.isEmpty, "left \(disk.leftOver)")
        }
    }
}
