import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// What the cache's writers do as the disk the project is on fills up:
/// ProRes copies of its footage (`ViewerCopies`) far larger than what is
/// free. The project's own saves share that disk, so what matters is
/// whether they still land while a copy is being made, and what is said
/// and tried again after it fails (plan, phase 9; code-review-notes.md).
/// On small disk images it makes itself, so only when asked:
///
///     CACHE_SPACE=1 swift test --filter CacheSpaceProbe
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["CACHE_SPACE"] != nil))
struct CacheSpaceProbe {
    private func free(_ url: URL) -> Int {
        var fresh = URL(filePath: url.path)
        fresh.removeAllCachedResourceValues()
        return (try? fresh.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity ?? -1
    }

    @Test func aCopyLargerThanTheDisk() async throws {
        let footage = FileManager.default.temporaryDirectory.appending(path: "amv-space-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: footage) }
        let frames = 1200
        try await ReviewFixtures.writeCompressedMovie(
            to: footage, picture: .held(hold: 1), timing: .constant(CMTime(value: 1, timescale: 24)), count: frames
        )
        let whole = footage.deletingPathExtension().appendingPathExtension("copy.mov")
        defer { try? FileManager.default.removeItem(at: whole) }
        let length = CMTime(value: Int64(frames), timescale: 24)
        try await ViewerCopies.copy(footage, range: CMTimeRange(start: .zero, duration: length), to: whole) { _ in }
        let needed = try #require(try whole.resourceValues(forKeys: [.fileSizeKey]).fileSize)

        let disk = try FaultDisk(megabytes: 64)
        let package = disk.mount.appending(path: "Cut.amv", directoryHint: .isDirectory)
        var project = EditingProject.empty
        let placed = project.importClip(MediaClip(
            name: "Footage", kind: .video, url: footage, duration: length, frameRate: 24, colorSpace: .rec709, codecName: "H.264"
        ), intoTimeline: project.rootTimelineID)
        _ = try #require(placed)
        try await ProjectStore.save(project, to: package)
        // Fills the disk until half of what the copy needs is free.
        let spacer = disk.mount.appending(path: "spacer")
        try Data(count: max(0, free(disk.mount) - needed / 2)).write(to: spacer)
        print("CacheSpaceProbe: a copy takes \(needed) bytes, the disk has \(free(disk.mount)) free")

        let copies = ViewerCopies()
        copies.packageURL = package
        for edit in 1...3 {
            // As the editor does after an edit that changes nothing the
            // copies are made from.
            project.name = "Edit \(edit)"
            copies.update(project: project)
            let started = copies.progressNote != nil
            var lowest = Int.max, saved = 0
            var refused: [String] = []
            while copies.progressNote != nil {
                lowest = min(lowest, free(disk.mount))
                do {
                    try await ProjectStore.save(project, to: package)
                    saved += 1
                } catch {
                    refused.append(ErrorAdvice.chain(of: error))
                }
                await Task.yield()
            }
            print("CacheSpaceProbe edit \(edit): copying started \(started); lowest free \(lowest); saves landed \(saved), refused \(refused.count) \(refused.first ?? ""); settled \(copies.isSettled), unmade \(copies.unmade.count), copies' bytes \(ViewerCopies.bytes(in: package)), free after \(free(disk.mount))")
        }
        copies.packageURL = nil
    }
}
