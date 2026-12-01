import AppKit

/// Asks, when MP3 files are imported, whether to convert them to AIFF
/// first: the app doesn't take MP3 (`MediaImporter.refuseMP3`).
enum MP3ImportPrompt {
    /// True to convert `files` and import the AIFFs, false to leave them out.
    @MainActor
    static func ask(_ files: [URL]) -> Bool {
        let alert = NSAlert()
        alert.messageText = files.count == 1
            ? "“\(files[0].lastPathComponent)” is an MP3, which can't be imported."
            : "\(files.count) files are MP3s, which can't be imported."
        alert.informativeText = "Convert \(files.count == 1 ? "it" : "them") to AIFF and import that instead. "
            + "Convert to AIFF does it now: into the project's Media folder when the project copies imports, "
            + "otherwise beside \(files.count == 1 ? "the MP3" : "each MP3"), which is left as it is."
        alert.addButton(withTitle: "Convert to AIFF")
        alert.addButton(withTitle: "Don’t Import")
        return alert.runModal() == .alertFirstButtonReturn
    }
}
