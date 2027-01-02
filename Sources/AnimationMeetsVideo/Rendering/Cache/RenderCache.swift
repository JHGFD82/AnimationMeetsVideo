import CoreMedia
import Foundation

/// A stretch of a timeline drawn the same way throughout: the unit the
/// render cache stores. Planned by `CompositionExporter` on every build.
struct RenderSegment: Equatable, @unchecked Sendable {
    /// Where it sits in the timeline.
    var range: CMTimeRange
    /// Names its render in the cache; empty when it needs none.
    var key: String
    /// False for a single layer drawn the same way throughout, which plays
    /// straight from its file, and for gaps.
    var needsRender: Bool
    /// The clips of the built timeline drawn in it.
    var clipIDs: Set<UUID>
    /// What each of its frames shows, for other pieces to be played from
    /// its render; empty where that can't be told frame by frame.
    var frames: [FrameKey] = []
    /// The render that has its frames already, made for another piece,
    /// while it is there; `key` names one of its own, made if it goes.
    var part: RenderPart?

    /// The renders it may play from.
    var renderKeys: Set<String> { needsRender ? Set([key] + (part.map { [$0.render] } ?? [])) : [] }

    /// Whether one of them is among `finished`.
    func isRendered(in finished: Set<String>) -> Bool {
        finished.contains(key) || part.map { finished.contains($0.render) } == true
    }

    /// The longest a rendered segment gets, so a render stopped by an edit
    /// loses little and finished parts play as soon as they're done.
    static let maxFrames = 96
    /// Bumped when drawing changes in a way the key doesn't capture, so old
    /// renders stop matching. 5: footage is read a tick late (F91), ramped
    /// times round to the nearest tick (F104), and Blend mixes in nothing
    /// past the trim (F105). 6: a backwards clip shows its own frames,
    /// from its last included one, not the next shot's (F106). 7: footage
    /// is converted from its own colors to its timeline's (F153, F157).
    /// 8: once, not twice from its second frame on (F235), and read where
    /// Core Image placed it (F234).
    static let formatVersion = 8
}

/// Rendered segments in a package's `Cache/Renders/` folder, one ProRes
/// movie per key. Anything here can be deleted at any time.
struct RenderCache: Sendable {
    let folder: URL
    private let packageURL: URL

    static let folderName = "Renders"
    /// How much the renders may take before the least recently used go.
    static let defaultLimit: Int64 = 20 * 1024 * 1024 * 1024

    init(packageURL: URL) {
        self.packageURL = packageURL
        folder = packageURL
            .appending(path: ProjectStore.cacheFolderName, directoryHint: .isDirectory)
            .appending(path: Self.folderName, directoryHint: .isDirectory)
    }

    /// Whether the folder is the package's own, not a link out of it:
    /// clearing a `Cache/Renders` linked to Movies would delete the
    /// person's movies, least recently used first.
    private var isInPackage: Bool { ProjectStore.isInside(folder, package: packageURL) }

    func url(for key: String) -> URL {
        folder.appending(path: "\(key).mov")
    }

    /// The finished render for `key`, if there is one.
    func file(for key: String) -> URL? {
        let url = url(for: key)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// The file naming each frame of a render (`FrameKey`), beside it.
    private func framesURL(for key: String) -> URL { folder.appending(path: "\(key).frames") }

    /// What each frame of a finished render shows; nil for one made before
    /// that was kept.
    func frames(of key: String) -> [FrameKey]? {
        (try? Data(contentsOf: framesURL(for: key))).flatMap(FrameKey.keys(in:))
    }

    func keep(_ frames: [FrameKey], of key: String) {
        guard !frames.isEmpty, isInPackage else { return }
        try? FrameKey.data(frames).write(to: framesURL(for: key), options: .atomic)
    }

    private func removeFile(of key: String) -> Bool {
        try? FileManager.default.removeItem(at: framesURL(for: key))
        return (try? FileManager.default.removeItem(at: url(for: key))) != nil
    }

    /// The keys of the finished renders in the folder, from one look at it.
    func finishedKeys() -> Set<String> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return Set(names.filter { $0.hasSuffix(".mov") && !$0.hasSuffix(".partial.mov") }.map { String($0.dropLast(".mov".count)) })
    }

    /// How many bytes the finished renders take.
    func finishedBytes() -> Int64 {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return urls.reduce(0) { total, url in
            guard url.pathExtension == "mov", !url.lastPathComponent.hasSuffix(".partial.mov") else { return total }
            return total + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
    }

    /// Where a render in progress is written; renamed into place when done,
    /// so a file under its key is always complete.
    func partialURL(for key: String) throws -> URL {
        try ProjectStore.makeFolder(folder, inPackage: packageURL)
        return folder.appending(path: "\(key).partial.mov")
    }

    func finish(_ key: String, frames: [FrameKey] = []) throws {
        // First, so a render is never there without them.
        keep(frames, of: key)
        let partial = folder.appending(path: "\(key).partial.mov")
        let final = url(for: key)
        try? FileManager.default.removeItem(at: final)
        try FileManager.default.moveItem(at: partial, to: final)
    }

    /// Records that a render was played, which keeps it from being evicted
    /// before ones that weren't.
    func markUsed(_ key: String) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url(for: key).path)
    }

    /// Deletes the least recently used renders until the rest fit in
    /// `limit`, never one in `keeping`. Leftover partial files go too.
    func evict(toFit limit: Int64 = defaultLimit, keeping: Set<String> = []) {
        let fileManager = FileManager.default
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard isInPackage, let urls = try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys) else { return }
        var entries: [(url: URL, key: String, size: Int64, used: Date)] = []
        for url in urls where url.pathExtension == "mov" {
            let name = url.deletingPathExtension().lastPathComponent
            guard !name.hasSuffix(".partial") else { continue }
            let values = try? url.resourceValues(forKeys: Set(keys))
            entries.append((url, name, Int64(values?.fileSize ?? 0), values?.contentModificationDate ?? .distantPast))
        }
        var total = entries.reduce(Int64(0)) { $0 + $1.size }
        for entry in entries.sorted(by: { $0.used < $1.used }) where total > limit {
            guard !keeping.contains(entry.key) else { continue }
            if removeFile(of: entry.key) { total -= entry.size }
        }
    }

    /// Deletes every finished render whose key isn't in `keeping`: those
    /// neither the project nor its last undo step uses (`RenderUse`).
    /// Partial renders are left to the render writing them.
    func prune(keeping: Set<String>) {
        remove(finishedKeys().subtracting(keeping))
    }

    /// Deletes the finished renders of `keys`.
    func remove(_ keys: Set<String>) {
        guard !keys.isEmpty, isInPackage else { return }
        for key in keys { _ = removeFile(of: key) }
    }

    /// Deletes partial renders left by a render that never finished.
    func removePartials(except active: String? = nil) {
        guard isInPackage, let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
        for name in names where name.hasSuffix(".partial.mov") && name != active.map({ "\($0).partial.mov" }) {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
        // And what names the frames of renders that aren't there.
        let finished = Set(names.filter { $0.hasSuffix(".mov") }.map { $0.dropLast(".mov".count) })
        for name in names where name.hasSuffix(".frames") && !finished.contains(name.dropLast(".frames".count)) {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
    }
}
