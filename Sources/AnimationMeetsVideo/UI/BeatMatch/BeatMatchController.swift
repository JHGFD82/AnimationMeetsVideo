import AppKit
import CoreMedia
import Observation
import SwiftUI

/// Opens beat matching for a song, in a card along the bottom of the editor
/// window (`DraftCard`). While it is open the rest of the editor is
/// darkened and takes no input (`isActive`); clicking it gives the card
/// the keyboard. The card edits a draft with its own undo;
/// **Confirm** writes it to the project as one undo step and turns on that
/// song's beat markers in the timeline, while **Cancel** (or closing the
/// panel) leaves the project as it was, asking first if anything changed.
/// One song at a time.
@MainActor @Observable
final class BeatMatchController {
    private(set) var session: BeatMatchSession?
    var isActive: Bool { session != nil }

    /// The last song confirmed, for the timeline to show its beats. The
    /// serial tells two confirmations of the same song apart.
    struct Confirmation: Equatable {
        var assetID: UUID
        var serial: Int
    }
    private(set) var confirmation: Confirmation?

    /// Applies an edit to the project, as one undo step.
    @ObservationIgnored var onEdit: ((inout EditingProject) -> Void) -> Void = { _ in }
    /// Stops the editor's own playback, so only the song plays.
    @ObservationIgnored var onOpen: () -> Void = {}
    /// The editor's history, which says whether another designer is open.
    @ObservationIgnored var history: ProjectHistory?

    /// The card Beat Match works in, while it is open, which the editor
    /// draws.
    private(set) var card: DraftCard?

    /// Where confirmed songs are kept for other projects (`BeatLibrary`).
    @ObservationIgnored var library = BeatLibrary.current
    /// The open song's file, how much later a moment is in it than in the
    /// original, and its length.
    @ObservationIgnored private var song: (url: URL, alignment: CMTime, duration: Double)?
    /// Tells the person a song couldn't be saved to the library; settable
    /// so tests can listen.
    @ObservationIgnored var onLibraryFailure: (String, Error) -> Void = { name, error in
        let alert = NSAlert()
        alert.messageText = "The Beats of \u{201C}\(name)\u{201D} Weren\u{2019}t Added to Your Beat Library"
        alert.informativeText = "They are on the timeline, and saved with the project. \(ErrorAdvice.sentence(for: error))"
        alert.runModal()
    }

    /// Opens the panel for an asset, or brings it to the front if it is
    /// open for that asset already. Nothing happens for an offline asset.
    func open(assetID: UUID, in project: EditingProject) {
        guard history?.refusesDesigner() != true else { return }
        if let session, session.assetID == assetID {
            bringToFront()
            return
        }
        if session != nil { discardAndClose() }
        guard let asset = project.mediaClip(id: assetID), let url = asset.url, asset.hasAudio else { return }
        onOpen()
        let session = BeatMatchSession(asset: asset, url: url, library: library)
        song = (url, asset.alignmentOffset, asset.duration.seconds)
        self.session = session

        let card = DraftCard(
            title: "Beat Match: \(asset.name)", name: "Beat Match", defaultHeight: 420, minimumHeight: 340,
            heightKey: Preferences.beatMatchCardHeight,
            undo: DraftUndo(
                manager: session.undoManager,
                canUndo: { [weak session] in session?.canUndo ?? false },
                canRedo: { [weak session] in session?.canRedo ?? false },
                undo: { [weak session] in session?.undo() },
                redo: { [weak session] in session?.redo() }
            ),
            content: BeatMatchView(session: session),
            exits: AnyView(BeatMatchFooter(
                session: session, onConfirm: { [weak self] in self?.confirm() }, onCancel: { [weak self] in self?.requestClose() }
            )),
            onClose: { [weak self] in self?.requestClose() }
        )
        card.onQuit = { [weak self] in self?.closeForQuitting() ?? true }
        self.card = card
    }

    /// Before the app quits: closes, asking first when the draft differs
    /// from the project whether to confirm it (when it can be) or discard
    /// it; false to stay open.
    private func closeForQuitting() -> Bool {
        guard let session, let card else { return true }
        guard session.isChanged else {
            tearDown()
            return true
        }
        switch card.askBeforeQuitting(canKeep: session.canConfirm || session.removesBeats) {
        case .keep:
            confirm()
            // Confirm may stop to ask about beats changed meanwhile.
            return self.session == nil
        case .discard:
            tearDown()
            return true
        case .stay:
            return false
        }
    }

    /// Closes the panel if the song is gone from the project.
    func update(project: EditingProject) {
        guard let session, project.mediaClip(id: session.assetID) == nil else { return }
        discardAndClose()
    }

    /// Gives the card the keyboard.
    func bringToFront() {
        card?.focus()
    }

    /// Writes the draft to the project, as one undo step, shows the song's
    /// beats on the timeline, and closes. A draft emptied by Start Over
    /// removes the song's beats instead (the panel's Remove Beats).
    func confirm() {
        guard let session else { return }
        let assetID = session.assetID
        let map = session.map.isEmpty ? BeatMap() : session.map
        if session.isChanged {
            // The song's beats changed elsewhere while the panel was open
            // (a script, another window of the project, the file on disk):
            // asked first, rather than written over, which the draft, made
            // from the map as it was, did.
            var changedMeanwhile = false
            onEdit { project in
                changedMeanwhile = !Self.write(map, over: session.original, assetID: assetID, in: &project)
            }
            if changedMeanwhile {
                guard confirmReplacingChangedBeats(session.assetName) else { return }
                onEdit { project in
                    guard let index = project.clips.firstIndex(id: assetID) else { return }
                    project.clips[index].beatMap = map
                }
            }
        }
        if map.isSettled { keepInLibrary(map, of: session) }
        if map.hasConfirmedBeats {
            confirmation = Confirmation(assetID: assetID, serial: (confirmation?.serial ?? 0) + 1)
        }
        tearDown()
    }

    /// Saves the confirmed beats to the library, over those the song had
    /// there. At once when the song's digest is known, which it is soon
    /// after the panel opens, so quitting doesn't leave it behind.
    private func keepInLibrary(_ map: BeatMap, of session: BeatMatchSession) {
        guard let library, let song else { return }
        let map = map.shifted(by: song.alignment), name = session.assetName
        let save = { @Sendable (digest: String) throws in
            _ = try library.save(map, title: name, audio: song.url, digest: digest, duration: song.duration)
        }
        if let digest = session.digest {
            do { try save(digest) } catch { onLibraryFailure(name, error) }
            return
        }
        Task { [weak self] in
            do {
                try await Task.detached { try save(BeatLibrary.digest(of: song.url)) }.value
            } catch {
                self?.onLibraryFailure(name, error)
            }
        }
    }

    /// Writes `map` as the song's beat map if the song still has
    /// `original`, the map the panel opened on; returns false, changing
    /// nothing, when it has another.
    static func write(_ map: BeatMap, over original: BeatMap, assetID: UUID, in project: inout EditingProject) -> Bool {
        guard let index = project.clips.firstIndex(id: assetID) else { return true }
        guard project.clips[index].beatMap == original else { return false }
        project.clips[index].beatMap = map
        return true
    }

    /// Asks whether to replace beats changed elsewhere while the panel was
    /// open; settable so tests can answer.
    @ObservationIgnored var confirmReplacingChangedBeats: (String) -> Bool = { name in
        let alert = NSAlert()
        alert.messageText = "The Beats of \u{201C}\(name)\u{201D} Changed Meanwhile"
        alert.informativeText = "While the panel was open, the song\u{2019}s beats were changed elsewhere (by a script, in another window, or in the project file). Confirming replaces those changes with the panel\u{2019}s."
        alert.addButton(withTitle: "Keep Editing")
        alert.addButton(withTitle: "Replace Them")
        return alert.runModal() == .alertSecondButtonReturn
    }

    /// Removes a song's beat map from the project, as one undo step,
    /// without opening the panel: the timeline goes back to the detected
    /// beats.
    func removeBeats(assetID: UUID) {
        onEdit { project in
            guard let index = project.clips.firstIndex(id: assetID) else { return }
            project.clips[index].beatMap = BeatMap()
        }
    }

    /// Cancel and the close button: closes, asking first when the draft
    /// differs from the project.
    func requestClose() {
        guard let session, let card else { return }
        guard session.isChanged else { return tearDown() }
        card.askToDiscard { [weak self] in self?.tearDown() }
    }

    /// Closes without asking: the project has moved on without the song.
    func discardAndClose() {
        tearDown()
    }

    private func tearDown() {
        session?.end()
        session = nil
        song = nil
        card?.end()
        card = nil
    }
}
