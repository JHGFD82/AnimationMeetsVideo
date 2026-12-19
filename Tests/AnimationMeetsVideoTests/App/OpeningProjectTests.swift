import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Opening a project (`ProjectSession.open`).
@MainActor
@Suite(.serialized) struct OpeningProjectTests {
    /// Another tool's folder holding a `project.json` is refused, and left
    /// as it was: it was marked a package, which Finder then shows as one
    /// document, and given a `.lock`, before its file was refused
    /// (code-review-notes.md, F74). The refusal names it.
    @Test func aFolderThatIsntAProjectIsLeftAsItWas() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-not-a-project-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data(#"{"x": 1}"#.utf8).write(to: folder.appending(path: ProjectStore.projectFileName))

        final class Said { var titles: [String] = [] }
        let said = Said()
        let session = ProjectSession()
        session.presentAlert = { title, _ in said.titles.append(title) }
        #expect(!(await session.open(folder)))
        #expect(said.titles.count == 1)
        #expect(said.titles.first?.contains(folder.lastPathComponent) == true)
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: ProjectStore.lockFileName).path))
        let values = try folder.resourceValues(forKeys: [.isPackageKey])
        #expect(values.isPackage != true)
    }

    /// Closed before it has loaded, a window lets go of its project: it
    /// kept the lock for as long as the app ran, so the project was "already
    /// open" with no window to show for it (code-review-notes.md, F217).
    @Test func closingWhileAProjectLoadsLetsItGo() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-closing-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let package = folder.appending(path: "Cut.amv", directoryHint: .isDirectory)
        var project = EditingProject.empty
        project.addMedia(try await MediaImporter.importClip(at: TestFixtures.openGOP("h264", in: "mkv"), packageURL: nil))
        try await ProjectStore.save(project, to: package)

        let session = ProjectSession()
        session.presentAlert = { title, message in Issue.record("\(title): \(message)") }
        let opening = Task { await session.open(package) }
        let lock = package.appending(path: ProjectStore.lockFileName).path
        while !FileManager.default.fileExists(atPath: lock) { await Task.yield() }
        #expect(session.isEmpty)
        session.close()
        // As closing a window does to what it was doing.
        opening.cancel()
        #expect(await opening.value == false)
        #expect(session.isEmpty)

        let again = ProjectSession()
        again.presentAlert = { title, message in Issue.record("\(title): \(message)") }
        #expect(await again.open(package))
        again.close()
    }
}
