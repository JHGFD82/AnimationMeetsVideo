import Foundation
@testable import AnimationMeetsVideo

/// A disk image of `megabytes`, attached in /Volumes as a disk is, so
/// its folder goes when it is taken away. Hidden from the Finder, and
/// detached and deleted when let go of.
final class FaultDisk {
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

    /// What was left in the disk's top folder, the volume's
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
