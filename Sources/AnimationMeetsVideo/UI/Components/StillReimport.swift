import SwiftUI

/// Reimport as Video, in the menus of files and clips anywhere in an
/// editor: an animated picture the project holds as a still, as those
/// brought in before the app played them are, read again as a video in its
/// place (see docs/graphic-layers.md, "Animated pictures"). The same object
/// for the editor's life, so views that read it aren't drawn again when
/// what it does is set.
@MainActor
final class StillReimport {
    var run: (_ assetID: UUID) -> Void = { _ in }

    /// The menu item's title for `media`, saying how many clips change;
    /// nil when it isn't a still of an animated picture.
    static func title(for media: MediaClip, clipCount: () -> Int) -> String? {
        guard media.kind == .image, let url = media.url, AnimatedPicture.isAnimated(url) else { return nil }
        return switch clipCount() {
        case 0: "Reimport as Video"
        case 1: "Reimport as Video (1 Clip)"
        case let count: "Reimport as Video (\(count) Clips)"
        }
    }
}

extension EnvironmentValues {
    @Entry var stillReimport: StillReimport?
}

extension MediaImportFlow {
    /// Reads the still `assetID` again as a video and puts it in its place,
    /// as one edit, listed in `imports` meanwhile. One pointed at another
    /// file, or removed, before it was read is left as it is.
    static func reimportAsVideo(
        _ assetID: UUID, packageURL: URL?, project: Binding<EditingProject>, imports: MediaImports? = nil, onError: (String) -> Void
    ) async {
        guard let url = project.wrappedValue.mediaClip(id: assetID)?.url else { return }
        let importID = imports?.begin([url]).first
        defer { if let importID { imports?.end(importID) } }
        var progress: @Sendable (Double) -> Void = { _ in }
        if let importID, let imports { progress = imports.reporter(for: importID) }
        do {
            let video = try await MediaImporter.importClip(at: url, packageURL: ProjectSession.packageNow(packageURL), progress: progress)
            guard project.wrappedValue.mediaClip(id: assetID)?.url == url else { return }
            project.wrappedValue.reimportAsVideo(assetID, as: video)
        } catch {
            onError("\(url.lastPathComponent): \(ErrorAdvice.sentence(for: error))")
        }
    }
}
