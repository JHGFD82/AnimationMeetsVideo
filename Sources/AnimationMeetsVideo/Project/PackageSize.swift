import Foundation

/// What a project's package takes on disk: everything in it, the media
/// copied in, the ProRes copies of its clips, renders, analysis, backups
/// and scripts. Media left where it was imported from isn't in the
/// package, so it isn't counted.
enum PackageSize {
    /// The bytes the files in `packageURL` take, allocated on disk; 0 when
    /// it can't be read.
    static func bytes(of packageURL: URL) -> Int64 {
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey]
        guard let files = FileManager.default.enumerator(at: packageURL, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true })
        else { return 0 }
        var total: Int64 = 0
        for case let file as URL in files {
            guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0)
        }
        return total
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
