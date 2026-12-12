import Foundation
import Testing
@testable import AnimationMeetsVideo

@Suite struct ExportDestinationsTests {
    private let folder = URL(filePath: "/Volumes/Work/Exports", directoryHint: .isDirectory)

    @Test func theSamePlaceConflictsWhateverItsCaseOrSpelling() {
        let taken = folder.appending(path: "Trailer Main.mov")
        #expect(ExportDestinations.conflict(for: folder.appending(path: "trailer main.mov"), among: [taken]) == taken)
        #expect(ExportDestinations.conflict(for: folder.appending(path: "./Trailer Main.mov"), among: [taken]) == taken)
    }

    /// A file spelled through a link to its folder is the same place, and
    /// the export saved there second would replace the first's file
    /// (code-review-notes.md, F171). Checked for a file not yet written,
    /// as a destination is, and inside a folder not yet made, as a stem is.
    @Test func theSamePlaceThroughALinkedFolderConflicts() throws {
        let real = FileManager.default.temporaryDirectory.appending(path: "amv-dest-\(UUID().uuidString)", directoryHint: .isDirectory)
        let link = FileManager.default.temporaryDirectory.appending(path: "amv-dest-link-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        defer {
            try? FileManager.default.removeItem(at: link)
            try? FileManager.default.removeItem(at: real)
        }
        let taken = real.appending(path: "Cut.mov")
        #expect(ExportDestinations.conflict(for: link.appending(path: "Cut.mov"), among: [taken]) == taken)
        let stem = real.appending(path: "Cut Stems/Cut - Music.wav")
        #expect(ExportDestinations.conflict(for: link.appending(path: "Cut Stems/Cut - Music.wav"), among: [stem]) == stem)
        #expect(ExportDestinations.conflict(for: link.appending(path: "Other.mov"), among: [taken]) == nil)
    }

    @Test func anotherExtensionOrFolderDoesNotConflict() {
        let taken = folder.appending(path: "Trailer Main.mov")
        #expect(ExportDestinations.conflict(for: folder.appending(path: "Trailer Main.wav"), among: [taken]) == nil)
        let elsewhere = URL(filePath: "/Volumes/Work/Other/Trailer Main.mov")
        #expect(ExportDestinations.conflict(for: elsewhere, among: [taken]) == nil)
    }

    @Test func aStemsFolderConflictsWithItself() {
        let stems = folder.appending(path: "Trailer Main Stems", directoryHint: .isDirectory)
        #expect(ExportDestinations.conflict(for: stems, among: [stems]) == stems)
    }

    @Test func aFreeNameSkipsNamesTakenWithTheSameExtension() {
        let taken = [folder.appending(path: "Trailer Main.mov"), folder.appending(path: "Trailer Main 2.mov")]
        #expect(ExportDestinations.freeName("Trailer Main", fileExtension: "mov", avoiding: taken) == "Trailer Main 3")
        #expect(ExportDestinations.freeName("Trailer Main", fileExtension: "wav", avoiding: taken) == "Trailer Main")
    }

    @Test func aFreeFolderNameSkipsATakenFolder() {
        let taken = [folder.appending(path: "Trailer Main Stems", directoryHint: .isDirectory)]
        #expect(ExportDestinations.freeName("Trailer Main Stems", fileExtension: nil, avoiding: taken) == "Trailer Main Stems 2")
    }

    @Test func withNothingTakenTheNameIsKept() {
        #expect(ExportDestinations.freeName("Trailer", fileExtension: "mov", avoiding: []) == "Trailer")
    }
}
