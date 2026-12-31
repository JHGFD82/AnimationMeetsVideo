import AppKit
import CoreMedia
import SwiftUI

/// The clip bin: clips put by in the project until they are used, in one
/// row that scrolls sideways, in the order of the media they are from
/// (docs/clip-bin.md). Each is one thumbnail, as tall as the drawer lets it
/// be. A clip dragged out, or added from the menu or with E, goes to the
/// timeline whole and leaves the bin; the pointer resting on one plays it
/// in the viewer.
struct ClipBinDrawer: View {
    @Binding var project: EditingProject
    @Binding var height: CGFloat
    let maxHeight: CGFloat
    /// Puts clips of the bin on the open timeline, taking them out of it.
    let onAddToTimeline: ([UUID]) -> Void

    @State private var picked = BrowserSelection<UUID>()
    /// The clip the arrow keys go on from.
    @State private var cursor: UUID?
    @State private var isTargeted = false
    /// The clip to scroll to, once it is in the row.
    @State private var showing: UUID?
    @State private var hover = ClipBinHover()
    @FocusState private var focused: Bool
    @AppStorage(Preferences.browserSkimAudio) private var skimAudio = true
    @Environment(BrowserSkim.self) private var skim: BrowserSkim?
    @Environment(ActivePanel.self) private var activePanel: ActivePanel?
    /// Off while a designer is open: the bin then lies behind it.
    @Environment(\.isEnabled) private var isEnabled

    /// A clip of the bin as the viewer's skimmer knows it, which no item of
    /// the browser is.
    private struct SkimID: Hashable { let clipID: UUID }

    static func skimID(_ clipID: UUID) -> AnyHashable { AnyHashable(SkimID(clipID: clipID)) }

    /// Whether `skim` is on a clip of the bin.
    static func isPlaying(in skim: BrowserSkim?) -> Bool { skim?.target?.item.base is SkimID }

    private var isSkimming: Bool { Self.isPlaying(in: skim) }

    var body: some View {
        let items = ClipBinItem.items(of: project)
        let order = items.map(\.id)
        VStack(spacing: 0) {
            ClipBinGrip(count: items.count, height: $height, maxHeight: maxHeight)
            row(items, order: order)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .sunken(.sunken)
        }
        .overlay {
            if isTargeted {
                Rectangle().strokeBorder(Design.accent, lineWidth: 2).decorative()
            }
        }
        .contentShape(Rectangle())
        .onDrop(of: [.text], delegate: ClipBinDropDelegate(
            takes: { [project] in $0.contains(where: project.canStow) }, isTargeted: $isTargeted, onDrop: stow
        ))
        // What the pointer had started stops as a designer opens.
        .onChange(of: isEnabled) { _, enabled in
            if !enabled { endSkim() }
        }
        .focusable()
        .focused($focused)
        .listFocus(of: .clipBin, $focused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow, .home, .end, .escape, "e"]) { press in
            handleKey(press, items: items, order: order) ? .handled : .ignored
        }
        .onDeleteKey(while: focused) {
            guard hasKeys else { return false }
            let ids = picked.ordered(in: order)
            if ids.isEmpty { RefusalNotice.shared.tell("Nothing is selected in the clip bin to remove.") }
            remove(ids)
            return true
        }
        .focusedSceneValueUnlessDrafting(\.clipBinEditActions, EditMenuActions(
            delete: picked.items.isEmpty ? nil : { remove(picked.ordered(in: order)) },
            selectAll: items.isEmpty ? nil : { picked.selectAll(in: order) },
            state: [AnyHashable(picked.revision), AnyHashable(order)]
        ))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Clip Bin")
        .onChange(of: order) { _, order in
            picked.keep(only: order)
            if let cursor, !order.contains(cursor) { self.cursor = nil }
            // A clip gone while it played: used, or undone.
            if let id = (skim?.target?.item.base as? SkimID)?.clipID, !order.contains(id) { endSkim() }
        }
        // Another panel clicked: the frame a key showed goes.
        .onChange(of: focused) { _, focused in
            if !focused, hover.clipID == nil { endSkim() }
        }
        .onDisappear {
            endSkim()
            activePanel?.closed(.clipBin)
        }
    }

    // MARK: - The row

    @ViewBuilder
    private func row(_ items: [ClipBinItem], order: [UUID]) -> some View {
        if items.isEmpty {
            Text("Drag clips here to keep them until you need them.")
                .font(Design.Typeface.label)
                .foregroundStyle(Design.textTertiary)
                .multilineTextAlignment(.center)
        } else {
            let scrollBar = ClipBinMetrics.scrollBar
            let tall = ClipBinMetrics.thumbnailHeight(inDrawer: height, scrollBar: scrollBar)
            GeometryReader { geometry in
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: Design.Space.close) {
                            ForEach(items) { item in
                                cell(item, height: tall, order: order)
                            }
                        }
                        .frame(height: tall)
                        .padding(ClipBinMetrics.padding)
                        // A scroll bar that always shows does so only for a
                        // row wider than its view: without the point more,
                        // few clips had none, and the row moved up as one
                        // more brought it in.
                        .frame(minWidth: scrollBar > 0 ? geometry.size.width + 1 : 0, alignment: .leading)
                    }
                    // From the start too: the row is made anew for the first
                    // clip put in an empty bin.
                    .onChange(of: showing, initial: true) { _, id in
                        guard let id else { return }
                        proxy.scrollTo(id)
                        showing = nil
                    }
                }
            }
        }
    }

    private func cell(_ item: ClipBinItem, height: CGFloat, order: [UUID]) -> some View {
        HStack(alignment: .top, spacing: Design.Space.close) {
            if !item.markers.isEmpty { ClipBinMarkers(markers: item.markers, height: height) }
            thumbnail(item, height: height, order: order)
        }
        .id(item.id)
    }

    private func thumbnail(_ item: ClipBinItem, height: CGFloat, order: [UUID]) -> some View {
        let isSelected = picked.contains(item.id)
        return ClipBinThumbnail(
            item: item, height: height, isSelected: isSelected, skim: skim,
            onPress: { press in
                if case .click(_, let flags, _) = press { pick(item.id, flags: flags, order: order) }
            },
            dragText: { layout, flags in dragText(item, layout: layout, flags: flags, order: order) },
            onHover: { inside in hovered(item, inside: inside) }
        )
        .help(item.media.name)
        .contextMenu { DeferredMenu { menu(for: item, order: order) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.spokenName)
        .accessibilityValue(isSelected ? "selected" : "")
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction { pick(item.id, flags: ClickKeys.current, order: order) }
        .accessibilityAction(named: "Play") { play(item) }
        .accessibilityAction(named: "Add to Timeline") { onAddToTimeline(picked.dragged(from: item.id, in: order)) }
        .accessibilityAction(named: "Remove from Clip Bin") { remove(picked.dragged(from: item.id, in: order)) }
        .accessibilityAction(named: "Show in Assets") { showInBrowser(item) }
    }

    @ViewBuilder
    private func menu(for item: ClipBinItem, order: [UUID]) -> some View {
        let ids = picked.dragged(from: item.id, in: order)
        Button(ids.count > 1 ? "Add \(ids.count) Clips to Timeline" : "Add to Timeline") { onAddToTimeline(ids) }
        Button("Show in Assets") { showInBrowser(item) }
        Divider()
        Button(ids.count > 1 ? "Remove \(ids.count) Clips from Clip Bin" : "Remove from Clip Bin") { remove(ids) }
    }

    // MARK: - Editing

    private func stow(_ pieces: [MediaPiece]) {
        let added = ClipBinNotice.stow(pieces, in: project) { project = $0 }
        guard !added.isEmpty else { return }
        // What was just put in, picked and in sight, wherever its place is.
        let order = project.orderedClipBin.map(\.id)
        picked.clickAll(order.filter(added.contains), adding: false, extending: false, in: order)
        showing = order.first(where: added.contains)
    }

    private func remove(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        var edited = project
        edited.takeFromBin(ids)
        project = edited
    }

    private func showInBrowser(_ item: ClipBinItem) {
        endSkim()
        NotificationCenter.default.post(name: .revealInBrowser, object: item.clip.piece)
    }

    // MARK: - Picking and dragging

    private func pick(_ id: UUID, flags: NSEvent.ModifierFlags, order: [UUID]) {
        if flags.contains(.shift) {
            picked.shiftClick(id, in: order)
        } else if flags.contains(.command) {
            picked.commandClick(id)
        } else {
            picked.click(id)
        }
        cursor = id
    }

    /// A drag of the clip, or of all those picked with it, in the bin's
    /// order, each whole.
    private func dragText(
        _ item: ClipBinItem, layout: FilmstripLayout, flags: NSEvent.ModifierFlags, order: [UUID]
    ) -> (text: String, image: NSImage)? {
        // The viewer goes back to the timeline the clip is dragged to.
        endSkim()
        picked.joinForDrag(item.id, adding: flags.contains(.command), extending: flags.contains(.shift), in: order)
        let ids = picked.dragged(from: item.id, in: order)
        let pieces = project.binPieces(ids)
        guard !pieces.isEmpty else { return nil }
        let picture: NSImage? = item.media.kind.hasPictures ? item.media.url.flatMap {
            FrameThumbnails.nearestCached(
                url: $0, time: item.media.fileTime(forSourceTime: item.clip.start),
                height: ClipBinMetrics.pictureHeight(for: layout.cellSize.height)
            )
        } : nil
        let image = BrowserDragImage.make(
            picture: picture, symbol: "waveform", tone: NSColor(Design.ClipTone.of(.media(item.media), streams: .videoAndAudio).color),
            size: layout.cellSize, count: pieces.count
        )
        return (MediaDragPayload.beginDrag(pieces, binClipIDs: ids).text, image)
    }

    // MARK: - Playing in the viewer

    /// The pointer resting on a clip plays it from its start; leaving it
    /// gives the viewer back to the timeline. The rest is so that crossing
    /// the row doesn't start one clip after another.
    private func hovered(_ item: ClipBinItem, inside: Bool) {
        guard inside else {
            if hover.clipID == item.id { endSkim() }
            return
        }
        guard isEnabled, hover.clipID != item.id, !MediaDragSession.shared.isFromBin else { return }
        hover.rest(on: item.id) { play(item) }
    }

    private func play(_ item: ClipBinItem) {
        guard let skim, show(item) else { return }
        // As it is skimmed in the browser: silent with Skim Audio off.
        // Only for this start; Space plays it with its sound.
        skim.soundOverride = skimAudio ? nil : false
        skim.togglePlay()
        skim.soundOverride = nil
    }

    /// Shows the clip's first frame, or the still, in the viewer; false for
    /// one whose file is gone.
    @discardableResult
    private func show(_ item: ClipBinItem) -> Bool {
        guard let skim, BrowserSkim.canSkim(item.media) else { return false }
        let target = BrowserSkim.Target(item: Self.skimID(item.id), clip: item.media, start: item.clip.start, duration: item.clip.duration)
        skim.skim(target, at: 0, audible: false)
        return true
    }

    /// Ends what the bin is showing, leaving alone what the browser is.
    private func endSkim() {
        hover.leave()
        if isSkimming { skim?.end() }
    }

    // MARK: - Keys

    /// Whether the keys are the bin's: it is the active panel, and no text
    /// is being typed.
    private var hasKeys: Bool {
        ActivePanel.hasKeys(.clipBin, activePanel) && !(NSApp.keyWindow?.firstResponder is NSText)
    }

    /// The arrows, Home and End pick a clip and show it, for Space to play;
    /// E adds what is picked to the timeline and Escape lets go of it.
    private func handleKey(_ press: KeyPress, items: [ClipBinItem], order: [UUID]) -> Bool {
        guard hasKeys, press.modifiers.isDisjoint(with: [.command, .control, .option]) else { return false }
        let extending = press.modifiers.contains(.shift)
        switch press.key {
        case .leftArrow: return step(-1, extending: extending, items: items, order: order)
        case .rightArrow: return step(1, extending: extending, items: items, order: order)
        case .home: return step(-order.count, extending: extending, items: items, order: order)
        case .end: return step(order.count, extending: extending, items: items, order: order)
        case .escape:
            guard !picked.items.isEmpty || isSkimming else { return false }
            picked.clear()
            endSkim()
            return true
        default:
            guard press.key == "e", !extending else { return false }
            let ids = picked.ordered(in: order)
            if ids.isEmpty { RefusalNotice.shared.tell("Select clips in the clip bin to add them to the timeline.") } else { onAddToTimeline(ids) }
            return true
        }
    }

    private func step(_ by: Int, extending: Bool, items: [ClipBinItem], order: [UUID]) -> Bool {
        guard let id = picked.step(by, from: cursor, extending: extending, in: order), let item = items.first(where: { $0.id == id }) else { return false }
        cursor = id
        showing = id
        hover.leave()
        if !show(item) { endSkim() }
        return true
    }
}

/// The clip under the pointer, and the wait before it plays. Kept apart
/// from the drawer's state, since nothing is drawn from it.
@MainActor
final class ClipBinHover {
    private(set) var clipID: UUID?
    private var resting: Task<Void, Never>?

    /// How long the pointer rests on a clip before it plays.
    static let rest: Duration = .milliseconds(200)

    func rest(on id: UUID, then action: @escaping () -> Void) {
        clipID = id
        resting?.cancel()
        resting = Task { [weak self] in
            try? await Task.sleep(for: Self.rest)
            guard !Task.isCancelled, self?.clipID == id else { return }
            action()
        }
    }

    func leave() {
        clipID = nil
        resting?.cancel()
        resting = nil
    }
}
