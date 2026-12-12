import Foundation

/// Exports are written beside where they go and put there only once
/// finished, so an export that fails or is stopped leaves what was there
/// before, a file the save panel's Replace confirmed, as it was.
enum ExportFile {
    /// A hidden name beside `url` to write to, keeping its extension so the
    /// writer picks the same file type.
    static func partial(for url: URL) -> URL {
        let name = ".\(url.deletingPathExtension().lastPathComponent)-\(UUID().uuidString.prefix(8)).partial"
        let file = url.pathExtension.isEmpty ? name : "\(name).\(url.pathExtension)"
        return url.deletingLastPathComponent().appending(path: file)
    }

    /// An error saying why writing to `url` failed, for one that doesn't say
    /// (`ErrorAdvice` finds no cause in it), or nil when the place doesn't
    /// either. Writers often say only "The operation could not be
    /// completed", "Disk Full" as text, or a bare Core Audio status (F176),
    /// so the place is asked: its folder gone (the disk taken away), its
    /// disk read-only, its folder closed to the app, or its disk all but
    /// full. Call it before deleting the partial file, which may be what
    /// filled the disk. An error that already says why is returned as is.
    static func failure(_ error: Error, writingTo url: URL) -> Error? {
        if ErrorAdvice.cause(of: error) != nil { return error }
        let folder = url.deletingLastPathComponent()
        let code: POSIXErrorCode
        if !FileManager.default.fileExists(atPath: folder.path) {
            code = .ENXIO
        } else if (try? folder.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true {
            code = .EROFS
        } else if !FileManager.default.isWritableFile(atPath: folder.path) {
            code = .EACCES
        } else if let free = (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity,
                  free < nearlyFull {
            code = .ENOSPC
        } else {
            return nil
        }
        return NSError(domain: NSPOSIXErrorDomain, code: Int(code.rawValue), userInfo: [NSUnderlyingErrorKey: error as NSError])
    }

    /// Free space under which a write that failed is taken to have filled
    /// its disk: a full disk keeps a little back, and the partial file
    /// isn't deleted yet.
    static let nearlyFull = 32 * 1024 * 1024

    /// Puts the finished `partial` at `url`, replacing a file already there.
    static func finish(_ partial: URL, at url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: partial)
        } else {
            try FileManager.default.moveItem(at: partial, to: url)
        }
    }
}
