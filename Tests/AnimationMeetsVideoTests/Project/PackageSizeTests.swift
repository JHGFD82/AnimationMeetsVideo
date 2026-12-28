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
        var size = PackageSize()
        let bytes = size.bytes(of: package)
        // Allocated on disk: at least what was written, rounded up to blocks.
        #expect(bytes >= 400_000)
        #expect(bytes < 500_000)
    }

    @Test func aMissingPackageIsNothing() {
        let missing = URL(fileURLWithPath: "/nonexistent/\(UUID().uuidString).amv")
        var size = PackageSize()
        #expect(size.bytes(of: missing) == 0)
    }

    /// A package with an asset's pictures, 40,000 bytes of them, and a render.
    private func packageWithPictures() throws -> (package: URL, thumbs: URL, render: URL) {
        let package = FileManager.default.temporaryDirectory.appendingPathComponent("PackageSize-\(UUID().uuidString).amv")
        let thumbs = ProjectStore.referenceFolder(for: UUID(), in: package).appending(path: ProjectStore.thumbnailFolderName)
        let renders = package.appending(path: "Cache/Renders")
        for folder in [thumbs, renders] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        for name in ["0_600.jpg", "600_600.jpg"] { try Data(count: 20_000).write(to: thumbs.appending(path: name)) }
        let render = renders.appending(path: "a.mov")
        try Data(count: 100_000).write(to: render)
        return (package, thumbs, render)
    }

    private func grow(_ file: URL, by count: Int) throws {
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(count: count))
        try handle.synchronize()
    }

    /// An episode has over a thousand pictures, which never change once they
    /// are there: one that grew in place, as none does, goes unseen, so the
    /// folder wasn't gone through again.
    @Test func picturesMeasuredOnceArentReadAgain() throws {
        let (package, thumbs, _) = try packageWithPictures()
        defer { try? FileManager.default.removeItem(at: package) }
        var size = PackageSize()
        let first = size.bytes(of: package)
        #expect(first >= 140_000)
        try grow(thumbs.appending(path: "0_600.jpg"), by: 200_000)
        #expect(size.bytes(of: package) == first)
        // Measured afresh, it is seen.
        var fresh = PackageSize()
        #expect(fresh.bytes(of: package) >= first + 200_000)
    }

    @Test func picturesAddedAndRemovedAreCounted() throws {
        let (package, thumbs, _) = try packageWithPictures()
        defer { try? FileManager.default.removeItem(at: package) }
        var size = PackageSize()
        let first = size.bytes(of: package)
        let added = thumbs.appending(path: "1200_600.jpg")
        try Data(count: 200_000).write(to: added)
        #expect(size.bytes(of: package) >= first + 200_000)
        try FileManager.default.removeItem(at: added)
        #expect(size.bytes(of: package) == first)
        try FileManager.default.removeItem(at: thumbs)
        #expect(size.bytes(of: package) <= first - 40_000)
    }

    /// Renders and clip copies are written in place, which their folder's
    /// date doesn't tell.
    @Test func aRenderGrowingInPlaceIsCounted() throws {
        let (package, _, render) = try packageWithPictures()
        defer { try? FileManager.default.removeItem(at: package) }
        var size = PackageSize()
        let first = size.bytes(of: package)
        try grow(render, by: 200_000)
        #expect(size.bytes(of: package) >= first + 200_000)
    }

    /// Always gigabytes, so the number keeps its unit as it grows.
    @Test func showsGigabytes() {
        let large = PackageSize.text(4_230_000_000)
        #expect(large.hasSuffix("GB"))
        let small = PackageSize.text(12_000_000)
        #expect(small.hasSuffix("GB"))
    }
}
