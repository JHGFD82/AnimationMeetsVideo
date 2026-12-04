import Foundation
import Testing
@testable import AnimationMeetsVideo

struct PackageSizeTests {
    /// Every file in the package counts, however deep: media, the clip
    /// copies and renders in `Cache/`, and the rest.
    @Test func countsEveryFileInThePackage() throws {
        let package = FileManager.default.temporaryDirectory.appendingPathComponent("PackageSize-\(UUID().uuidString).amv")
        defer { try? FileManager.default.removeItem(at: package) }
        let copies = package.appendingPathComponent("Cache/ViewerCopies")
        try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
        try Data(count: 100_000).write(to: package.appendingPathComponent("project.json"))
        try Data(count: 300_000).write(to: copies.appendingPathComponent("clip.mov"))
        let bytes = PackageSize.bytes(of: package)
        // Allocated on disk: at least what was written, rounded up to blocks.
        #expect(bytes >= 400_000)
        #expect(bytes < 500_000)
    }

    @Test func aMissingPackageIsNothing() {
        let missing = URL(fileURLWithPath: "/nonexistent/\(UUID().uuidString).amv")
        #expect(PackageSize.bytes(of: missing) == 0)
    }

    /// Always gigabytes, so the number keeps its unit as it grows.
    @Test func showsGigabytes() {
        let large = PackageSize.text(4_230_000_000)
        #expect(large.hasSuffix("GB"))
        let small = PackageSize.text(12_000_000)
        #expect(small.hasSuffix("GB"))
    }
}
