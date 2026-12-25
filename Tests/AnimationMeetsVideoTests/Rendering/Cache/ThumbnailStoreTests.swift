import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Thumbnails kept on disk between runs (docs/browser.md, "Filmstrips").
struct ThumbnailStoreTests {
    private let time = CMTime(value: 1001, timescale: 24_000)

    private func folder() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "Thumbnails-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    private func picture(gray: CGFloat = 0.5, alpha: CGFloat = 1) throws -> CGImage {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: gray, green: gray, blue: gray, alpha: alpha)
        context.fill(CGRect(x: 0, y: 0, width: 160, height: 90))
        return try #require(context.makeImage())
    }

    private func names(in folder: URL) -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
    }

    @Test func aThumbnailIsThereForTheNextRun() async throws {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ThumbnailStore(folder: folder, freeSpace: { _ in nil })
        let place = store.place(inFolder: "file", time: time, pixels: 90)
        #expect(await store.image(at: place) == nil)
        await store.keep(try picture(), at: place)

        let next = ThumbnailStore(folder: folder, freeSpace: { _ in nil })
        let read = try #require(await next.image(at: place))
        #expect(read.width == 160 && read.height == 90)
        // Another time or size of the file is another picture.
        #expect(await next.image(at: next.place(inFolder: "file", time: .zero, pixels: 90)) == nil)
        #expect(await next.image(at: next.place(inFolder: "file", time: time, pixels: 180)) == nil)
    }

    /// JPEG has no see-through: such a picture would come back otherwise.
    @Test func aSeeThroughPictureIsntKept() async throws {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let solid = try picture(), seeThrough = try picture(alpha: 0.5)
        #expect(ThumbnailStore.isPlain(solid))
        #expect(!ThumbnailStore.isPlain(seeThrough))
        let store = ThumbnailStore(folder: folder, freeSpace: { _ in nil })
        let place = store.place(inFolder: "file", time: time, pixels: 90)
        await store.keep(seeThrough, at: place)
        #expect(await store.image(at: place) == nil)
    }

    @Test func theLeastRecentlyUsedFilesGoUntilTheRestFit() throws {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for (name, days) in ["a": 9.0, "b": 5, "c": 1] {
            let home = folder.appending(path: name, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            try Data(count: 1000).write(to: home.appending(path: "1-1-90.jpg"))
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -days * 86_400)], ofItemAtPath: home.path)
        }
        ThumbnailStore(folder: folder, limit: 3000, freeSpace: { _ in nil }).trim()
        #expect(names(in: folder) == ["a", "b", "c"])
        ThumbnailStore(folder: folder, limit: 2000, freeSpace: { _ in nil }).trim()
        #expect(names(in: folder) == ["b", "c"])
        // A disk almost full takes back half as well.
        ThumbnailStore(folder: folder, limit: 2000, freeSpace: { _ in CacheSpace.reserve - 1 }).trim()
        #expect(names(in: folder) == ["c"])
    }

    @Test func nothingIsWrittenOnADiskAlmostFull() async throws {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ThumbnailStore(folder: folder, freeSpace: { _ in CacheSpace.reserve - 1 })
        await store.keep(try picture(), at: store.place(inFolder: "file", time: time, pixels: 90))
        #expect(names(in: folder).isEmpty)
    }

    /// Those of files in the temporary folder, as tests write, aren't kept.
    @Test func filesSoonGoneHaveNoPlace() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "thumb-\(UUID().uuidString).mov")
        try Data(count: 10).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = ThumbnailStore(folder: folder(), freeSpace: { _ in nil })
        #expect(await store.place(of: url, time: time, pixels: 90) == nil)
    }
}
