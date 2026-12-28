import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Which copies of sound are deleted to keep them within a size (F184 in
/// code-review-notes.md).
struct SoundCopyStoreTests {
    /// A whole run of the suite makes about fifty copies of sounds nobody
    /// has again, and may delete some to make room: neither is done to the
    /// person's own.
    @Test func aTestRunsCopiesAreItsOwn() {
        let caches = URL.cachesDirectory.standardizedFileURL.path
        #expect(!StereoProxies.folder.standardizedFileURL.path.hasPrefix(caches))
        #expect(SoundCopyStore.shared.folder == StereoProxies.folder)
        // The app's stay where they were, run from its bundle or by SwiftPM.
        let app = StereoProxies.folder(for: "AnimationMeetsVideo")
        #expect(app == URL.cachesDirectory.appending(path: "com.jhgfd.animationmeetsvideo/StereoProxies", directoryHint: .isDirectory))
    }

    private let day: TimeInterval = 24 * 60 * 60

    /// Files of 1,000 bytes last used so many days ago, in a folder of
    /// their own.
    private func folder(_ files: [String: Double]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "SoundCopies-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, days) in files {
            var url = folder.appending(path: name)
            try Data(count: 1000).write(to: url)
            var values = URLResourceValues()
            values.contentModificationDate = Date(timeIntervalSinceNow: -days * day)
            values.contentAccessDate = Date(timeIntervalSinceNow: -days * day)
            try url.setResourceValues(values)
        }
        return folder
    }

    private func names(in folder: URL) throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
    }

    @Test func theLeastRecentlyUsedGoUntilTheRestFit() throws {
        let folder = try folder(["a.caf": 9, "b.caf": 5, "c.caf": 3, "notes.txt": 30])
        defer { try? FileManager.default.removeItem(at: folder) }
        SoundCopyStore(folder: folder, limit: 2000, freeSpace: { _ in nil }).evict()
        #expect(try names(in: folder) == ["b.caf", "c.caf", "notes.txt"])
    }

    /// One an open timeline reads, or another copy of the app may, stays
    /// however little fits.
    @Test func copiesInUseStay() throws {
        let folder = try folder(["open.caf": 9, "today.caf": 0.5, "old.caf": 3])
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = SoundCopyStore(folder: folder, limit: 0, freeSpace: { _ in nil })
        let stamp = FileStamp(url: folder.appending(path: "open.caf"))
        store.markUsed("open.caf")
        store.evict()
        #expect(try names(in: folder) == ["open.caf", "today.caf"])
        // Being used doesn't make it look like another file.
        #expect(FileStamp(url: folder.appending(path: "open.caf")) == stamp)
        // And it counts as used for an app opened later.
        SoundCopyStore(folder: folder, limit: 0, freeSpace: { _ in nil }).evict()
        #expect(try names(in: folder) == ["open.caf", "today.caf"])
    }

    @Test func aDiskAlmostFullTakesBackAllItMay() throws {
        let folder = try folder(["a.caf": 9, "b.caf": 3, "today.caf": 0.5])
        defer { try? FileManager.default.removeItem(at: folder) }
        SoundCopyStore(folder: folder, freeSpace: { _ in CacheSpace.reserve - 1 }).evict()
        #expect(try names(in: folder) == ["today.caf"])
    }

    /// A partial file being written now is left to its writer.
    @Test func copiesNeverFinishedGo() throws {
        let folder = try folder(["x.partial.caf": 2, "y.partial.caf": 0, "a.caf": 9])
        defer { try? FileManager.default.removeItem(at: folder) }
        SoundCopyStore(folder: folder, freeSpace: { _ in nil }).evict()
        #expect(try names(in: folder) == ["y.partial.caf", "a.caf"])
    }
}
