import AppKit
import SwiftUI

/// What the Clips tab's rows do when pressed, dragged, hovered or acted on
/// by VoiceOver. The tab keeps one and points it at its state as it is at
/// each redraw. The rows are Equatable and keep this object, so a row that
/// isn't drawn again never acts on an old copy of the tab: the rows of a
/// clip that didn't change would otherwise still hold the clip order, or
/// the active timeline, from when they were last drawn.
@MainActor
final class ClipRowActions {
    enum Action {
        /// VoiceOver's default action: a plain click.
        case select
        /// A press on the title, with the keys held as the event has them.
        case mouseDown
        case addToTimeline
        case skimForward
        case skimBack
        case setRangeStart
        case setRangeEnd
        case rename
        case removeFromProject
        case findAll
        /// Opens the keyword editor on the clip, or the selection it is in.
        case editKeywords
        case setRenaming(Bool)
        case commitName(String)
        /// Opens the file's info editor (`MediaInfoEditor`), or for a clip
        /// selected with others of other files, theirs (`BulkInfoEditor`).
        case editInfo
        case setEditingInfo(Bool)
        case commitInfo(ids: [UUID], edit: MediaInfoBulkEdit)
    }

    var perform: (Action, BrowserEntry) -> Void = { _, _ in }
    /// Whether the asset's name is being edited.
    var isRenaming: (UUID) -> Bool = { _ in false }
    /// Whether the asset's info editor is open.
    var isEditingInfo: (UUID) -> Bool = { _ in false }
    /// The series named in the project, for the info editor to offer.
    var seriesNames: () -> [String] = { [] }
    /// The files a file's info editor opens on: it alone, or every file
    /// selected when it is one of them.
    var infoClips: (UUID) -> [MediaClip] = { _ in [] }
    /// Whether the pointer is over a button in a file's line (its info
    /// button, a video's disclosure triangle), whose press mustn't change
    /// the selection: the info editor opens on every file selected.
    var isOverRowButton = false
    var pressBegan: (BrowserEntry, FilmstripLayout, CGPoint, NSEvent.ModifierFlags) -> Bool = { _, _, _, _ in false }
    var pressed: (FilmstripPress, BrowserEntry, FilmstripLayout) -> Void = { _, _, _ in }
    var dragText: (BrowserEntry, FilmstripLayout, CGPoint, NSEvent.ModifierFlags) -> (text: String, image: NSImage)? = { _, _, _, _ in nil }
    var isOnHandle: (BrowserEntry, FilmstripLayout, CGPoint) -> Bool = { _, _, _ in false }
    var hover: (BrowserEntry, FilmstripLayout, CGPoint?) -> Void = { _, _, _ in }
    /// A keyword dragged over the clip's strip, and dropped on it.
    var keyword: (KeywordDropEvent, BrowserEntry) -> Void = { _, _ in }
}

/// A clip's title in the Clips tab: a scene's number in a badge laid over
/// its thumbnail (`SceneBadge`), or an asset's name (renamed in place),
/// with what it is doing under it. Only the drawing and
/// the press: the tab puts its menu and what VoiceOver reads of the clip
/// around it, in that order, since those follow the whole selection.
/// Equatable, so it is drawn again only when the clip or whether it is
/// selected changes.
struct ClipTitleRow: View, Equatable {
    let entry: BrowserEntry
    let isSelected: Bool
    /// Selected whole with no range picked anywhere, so a click on an
    /// asset's name renames it, as in the Finder.
    let nameIsSelected: Bool
    let isRenaming: Bool
    let isEditingInfo: Bool
    /// Under its season's heading, which shows the season already.
    var isUnderSeason = false
    let analysis: AssetAnalysis
    let replacement: MediaReplacementController
    let actions: ClipRowActions

    nonisolated static func == (lhs: ClipTitleRow, rhs: ClipTitleRow) -> Bool {
        MainActor.assumeIsolated {
            lhs.entry == rhs.entry && lhs.isSelected == rhs.isSelected
                && lhs.nameIsSelected == rhs.nameIsSelected && lhs.isRenaming == rhs.isRenaming
                && lhs.isEditingInfo == rhs.isEditingInfo && lhs.isUnderSeason == rhs.isUnderSeason
                && lhs.analysis === rhs.analysis && lhs.replacement === rhs.replacement && lhs.actions === rhs.actions
        }
    }

    var body: some View {
        if let number = entry.sceneNumber {
            // Laid over the scene's thumbnail, which takes the clicks.
            SceneBadge(number: number, setByHand: entry.setByHand, isSelected: isSelected)
                .allowsHitTesting(false)
        } else {
            assetTitle
        }
    }

    private var assetTitle: some View {
        HStack(alignment: .firstTextBaseline, spacing: Design.Space.tight) {
            VStack(alignment: .leading, spacing: 2) {
                // A whole asset's name renames it, as in the Finder: a
                // click on it once it is selected.
                HStack(alignment: .firstTextBaseline, spacing: Design.Space.tight) {
                    HStack(alignment: .firstTextBaseline, spacing: Design.Space.tight) {
                        assetName
                            .font(Design.Typeface.label)
                            .foregroundStyle(Design.textPrimary)
                        MediaInfoLabel(info: entry.clip.info, showsSeason: !isUnderSeason, showsEpisode: entry.clip.hasGivenName)
                    }
                    .fileNameBox(isSelected: isSelected)
                    infoButton
                }
                let keywords = entry.keywordNames
                if !keywords.isEmpty {
                    KeywordNames(names: keywords)
                }
                if case .asset = entry.id {
                    // Detection shows its progress across the strip instead.
                    AssetStatusLine(analysis: analysis, replacement: replacement, clip: entry.clip, stripShowsDetection: true)
                }
            }
        }
        // The whole line takes a click, not only the name's text.
        .frame(maxWidth: .infinity, alignment: .leading)
        // On the press, with the keys held, as a strip takes it: a tap
        // gesture lost Command and Shift, and quick clicks.
        .onMouseDown(outset: ClipTitleRow.clickOutset) { _ in actions.perform(.mouseDown, entry) }
    }

    /// How far past a file's line a click still takes it: into the room
    /// between lines, so a name is easy to hit.
    static let clickOutset = CGSize(width: 0, height: 6)

    /// Opens the file's name and info for editing, as Edit Info in its
    /// menu does.
    private var infoButton: some View {
        let clipID = entry.clip.id
        return FileInfoButton(
            clip: entry.clip,
            isPresented: Binding(
                get: { [actions] in actions.isEditingInfo(clipID) },
                set: { [actions, entry] open in actions.perform(.setEditingInfo(open), entry) }
            ),
            clips: { [actions] in actions.infoClips(clipID) },
            seriesNames: { [actions] in actions.seriesNames() },
            onCommit: { [actions, entry] ids, edit in actions.perform(.commitInfo(ids: ids, edit: edit), entry) }
        )
        .onHover { [actions] in actions.isOverRowButton = $0 }
        .fixedSize()
        .layoutPriority(1)
    }

    /// The asset's name, edited in place while it is being renamed.
    private var assetName: some View {
        let clipID = entry.clip.id
        return InlineNameField(
            name: entry.clip.name,
            isEditing: Binding(
                get: { [actions] in actions.isRenaming(clipID) },
                set: { [actions, entry] editing in actions.perform(.setRenaming(editing), entry) }
            ),
            isSelected: nameIsSelected,
            onCommit: { [actions, entry] in actions.perform(.commitName($0), entry) }
        )
    }
}
