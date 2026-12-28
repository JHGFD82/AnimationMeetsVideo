import Foundation

/// What a project's package takes on disk: everything in it, the media
/// copied in, the ProRes copies of its clips, renders, analysis, backups
/// and scripts. Media left where it was imported from isn't in the
/// package, so it isn't counted.
///
/// Kept from one measure to the next, it goes through an asset's pictures
/// (`thumbs`) again only when their folder's date has changed. They are
/// nearly all of a package's files, over a thousand an episode, and are put
/// there complete and never written to again (`ProjectStore.writeThumbnails`).
/// A folder's date doesn't tell of a file that grows in it, as renders and
/// clip copies do, so every other file is looked at each time.
struct PackageSize: Sendable {
    private struct Pictures {
        var modified: Date
        var bytes: Int64
    }

    /// By their folder's path.
    private var pictures: [String: Pictures] = [:]

    private static let fileKeys: Set<URLResourceKey> = [
        .isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey,
    ]

    /// The bytes the files in `packageURL` take, allocated on disk; 0 when
    /// it can't be read.
    mutating func bytes(of packageURL: URL) -> Int64 {
        let known = pictures
        // Only those still there are kept.
        pictures = [:]
        guard let files = Self.files(in: packageURL) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in files {
            guard Self.isPictures(file), let modified = Self.modified(file) else {
                total += Self.bytes(ofFile: file)
                continue
            }
            files.skipDescendants()
            // Dated before it is gone through: a picture added meanwhile
            // has it gone through again.
            var folder = Pictures(modified: modified, bytes: 0)
            if let kept = known[file.path], kept.modified == modified {
                folder = kept
            } else if let inside = Self.files(in: file) {
                for case let picture as URL in inside { folder.bytes += Self.bytes(ofFile: picture) }
            }
            pictures[file.path] = folder
            total += folder.bytes
        }
        return total
    }

    private static func files(in folder: URL) -> FileManager.DirectoryEnumerator? {
        FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(fileKeys), options: [], errorHandler: { _, _ in true })
    }

    private static func bytes(ofFile file: URL) -> Int64 {
        guard let values = try? file.resourceValues(forKeys: fileKeys), values.isRegularFile == true else { return 0 }
        return Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0)
    }

    /// Whether `url` is an asset's `thumbs`, in `Reference/<asset id>/`.
    private static func isPictures(_ url: URL) -> Bool {
        url.lastPathComponent == ProjectStore.thumbnailFolderName
            && url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == ProjectStore.referenceFolderName
    }

    /// When a folder last had a file added or removed; nil for anything else.
    private static func modified(_ folder: URL) -> Date? {
        let values = try? folder.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
        return values?.isDirectory == true ? values?.contentModificationDate : nil
    }

    /// `bytes` as the header shows it: always in gigabytes, as Finder
    /// counts them, so the number reads the same as it grows.
    static func text(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useGB]
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: bytes)
    }
}
