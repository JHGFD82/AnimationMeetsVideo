import Foundation

/// Keeps the copies of sound in the person's Caches folder (the stereo
/// ones of `StereoProxies`, the decoded ones of `DecodedSoundCopies`)
/// within a size. A copy is named for its file's path, size and date, so
/// every file changed, moved or no longer used left one behind for good,
/// at about 1 GB an hour of sound (F184 in docs/code-review-notes.md).
///
/// The least recently used go first, but never one used since the app
/// opened, which an open timeline may be reading, nor in the last day,
/// which another copy of the app may be.
final class SoundCopyStore: @unchecked Sendable {
    static let shared = SoundCopyStore(folder: StereoProxies.folder)

    /// The most the copies take, about ten hours of stereo sound.
    static let defaultLimit: Int64 = 10 << 30
    private static let spared: TimeInterval = 24 * 60 * 60

    let folder: URL
    private let limit: Int64
    private let freeSpace: @Sendable (URL) -> Int64?
    private let lock = NSLock()
    private var used: Set<String> = []

    init(
        folder: URL, limit: Int64 = SoundCopyStore.defaultLimit, freeSpace: @escaping @Sendable (URL) -> Int64? = CacheSpace.free(at:)
    ) {
        self.folder = folder
        self.limit = limit
        self.freeSpace = freeSpace
    }

    /// Notes that the copy named `name` is about to be read, or made. Noted
    /// before looking whether it is there, it can't go in between. The date is kept as
    /// the file's date of last access: its date of change is part of what
    /// tells one file from another (`FileStamp`).
    func markUsed(_ name: String) {
        guard lock.withLock({ used.insert(name).inserted }) else { return }
        var url = folder.appending(path: name)
        var values = URLResourceValues()
        values.contentAccessDate = Date()
        try? url.setResourceValues(values)
    }

    /// Deletes the least recently used copies until the rest fit in the
    /// limit, or all it may when the disk is almost full (`CacheSpace`),
    /// with what copies never finished left.
    func evict(now: Date = Date()) {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentAccessDateKey, .contentModificationDateKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys)) else { return }
        let used = lock.withLock { self.used }
        var total: Int64 = 0
        var removable: [(url: URL, size: Int64, last: Date)] = []
        for url in urls where url.pathExtension == "caf" {
            let values = try? url.resourceValues(forKeys: keys)
            let size = Int64(values?.fileSize ?? 0)
            total += size
            // Unreadable dates count as just now: kept.
            let last = max(values?.contentAccessDate ?? now, values?.contentModificationDate ?? now)
            guard now.timeIntervalSince(last) > Self.spared, !used.contains(url.lastPathComponent) else { continue }
            if url.lastPathComponent.hasSuffix(".partial.caf") {
                if remove(url) { total -= size }
            } else {
                removable.append((url, size, last))
            }
        }
        let isShort = freeSpace(folder).map { $0 < CacheSpace.reserve } ?? false
        for copy in removable.sorted(by: { $0.last < $1.last }) where isShort || total > limit {
            if remove(copy.url) { total -= copy.size }
        }
    }

    /// Deletes a copy unless it has come into use since it was looked at.
    private func remove(_ url: URL) -> Bool {
        lock.withLock {
            !used.contains(url.lastPathComponent) && (try? FileManager.default.removeItem(at: url)) != nil
        }
    }
}
