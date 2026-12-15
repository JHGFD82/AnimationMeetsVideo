import Foundation

/// How much of a disk the app's own background work leaves free: ProRes
/// copies of footage (`ViewerCopies`) and background renders
/// (`RenderScheduler`) are written beside the project, on the disk its
/// saves go to, and can be many gigabytes. Let run to the disk's last
/// byte, they made saving the project fail (F182 in
/// code-review-notes.md). Both can be made again at any time, so they
/// stop while there is still room for what can't.
enum CacheSpace {
    /// What is left free: far more than saves and the system's own
    /// housekeeping take, and than is written between two checks.
    static let reserve: Int64 = 2 << 30

    /// Thrown by a write stopped to leave the reserve free. Says what a
    /// full disk does (`ErrorAdvice`).
    static func shortage() -> Error { CocoaError(.fileWriteOutOfSpace) }

    /// The bytes free on the disk holding `url`, counting what the system
    /// would clear to make room; nil when the disk doesn't say.
    static func free(at url: URL) -> Int64? {
        // A new URL, since one keeps the values it was first asked for.
        let values = try? URL(filePath: url.path).resourceValues(
            forKeys: [.volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        )
        let plain = values?.volumeAvailableCapacity.map(Int64.init)
        // Zero on disks that don't keep count of it.
        let clearable = values?.volumeAvailableCapacityForImportantUsage
        return [plain, clearable].compactMap { $0 }.max()
    }
}
