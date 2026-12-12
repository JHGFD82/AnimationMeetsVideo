import Foundation
import Testing
@testable import AnimationMeetsVideo

/// What an export that failed writing says, when the writer's own error
/// says only "The operation could not be completed" or a bare status
/// (code-review-notes.md, F176; `ExportFaultProbe` tries real disks).
@Suite struct ExportFileTests {
    private struct Vague: Error {}

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-export-file-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func aFolderGoneIsADiskThatCantBeReached() {
        let url = URL(filePath: "/Volumes/amv-not-there-\(UUID().uuidString)/Cut.mov")
        let failure = ExportFile.failure(Vague(), writingTo: url)
        #expect(failure.map(ErrorAdvice.cause(of:)) == .unreachable)
    }

    @Test func aFolderTheAppCantWriteToSaysSo() throws {
        let folder = try folder()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
        }
        let failure = ExportFile.failure(Vague(), writingTo: folder.appending(path: "Cut.mov"))
        #expect(failure.map(ErrorAdvice.cause(of:)) == .noPermission)
    }

    /// A folder with room that the app can write to says nothing more:
    /// the error is reported as it came.
    @Test func aWritableFolderWithRoomAddsNothing() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(ExportFile.failure(Vague(), writingTo: folder.appending(path: "Cut.mov")) == nil)
    }

    /// An error that already says why is kept, whatever the folder.
    @Test func anErrorThatSaysWhyIsKept() {
        let full = NSError(domain: NSPOSIXErrorDomain, code: Int(POSIXErrorCode.ENOSPC.rawValue))
        let url = URL(filePath: "/Volumes/amv-not-there-\(UUID().uuidString)/Cut.mov")
        let failure = ExportFile.failure(full, writingTo: url)
        #expect(failure.map(ErrorAdvice.cause(of:)) == .noSpace)
    }
}
