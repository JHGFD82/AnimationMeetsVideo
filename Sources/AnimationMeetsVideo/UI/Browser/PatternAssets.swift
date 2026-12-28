import AppKit
import CoreMedia
import SwiftUI

/// The project's patterns at the end of the browser's Assets tab, a tile
/// each with its picture and name, after the shapes and text. A pattern is
/// a timeline underneath, so it goes on a timeline, is renamed and is
/// skimmed as those of the Timelines tab are, which leaves patterns out.
/// See docs/browser.md, "Patterns".
struct PatternAssets: View {
    /// The pattern being designed, which can't go in itself and isn't
    /// listed.
    let designed: UUID?
    let width: CGFloat
    let actions: PatternAssetActions
    /// One to pick, once finished; nil once picked.
    @Binding var revealing: UUID?

    @AppStorage(Preferences.browserSort) private var sort = BrowserSort.added
    @State private var renamingID: UUID?
    /// Picked: what Return adds, and Delete deletes.
    @FocusState private var focused: UUID?
    /// Read here and not handed in, as for the shapes.
    @Environment(ProjectState.self) private var projectState: ProjectState?

    var body: some View {
        let project = projectState?.value ?? .empty
        let patterns = project.listedPatterns(designing: designed, sort: sort)
        if !patterns.isEmpty {
            AssetSection(title: "Patterns") {
                LazyVGrid(columns: AssetTiles.columns(in: width), spacing: Design.Space.step) {
                    ForEach(patterns) { pattern in
                        PatternAssetTile(
                            pattern: pattern, project: project, actions: actions, focused: $focused,
                            isRenaming: Binding(
                                get: { renamingID == pattern.id },
                                set: { editing in renamingID = editing ? pattern.id : nil }
                            ),
                            pick: { pick(pattern.id) }
                        )
                    }
                }
            }
            .onChange(of: focused) { old, new in
                if let old { actions.focus(old, false) }
                if let new { actions.focus(new, true) }
            }
            .onChange(of: revealing, initial: true) { _, id in
                guard let id, patterns.contains(where: { $0.id == id }) else { return }
                revealing = nil
                pick(id)
            }
        }
    }

    private func pick(_ id: UUID) {
        actions.pick()
        focused = id
    }
}

/// What can be done with the patterns listed; nil for what there is no menu
/// item for.
struct PatternAssetActions {
    /// Puts one on the active timeline, or says why it can't go there.
    let embed: (UUID) -> Void
    let rename: (UUID, String) -> Void
    let duplicate: (UUID) -> Void
    let findAll: (UUID) -> Void
    /// The button went down on one, for the list around them to leave its
    /// click to them.
    var press: () -> Void = {}
    /// One was picked, in place of what is picked elsewhere.
    var pick: () -> Void = {}
    /// One got the keys, or lost them.
    var focus: (UUID, Bool) -> Void = { _, _ in }
    /// Opens one in the Pattern Designer.
    var design: ((UUID) -> Void)?
    var openInNewWindow: ((UUID) -> Void)?
    /// Deletes one, once agreed to.
    var delete: ((UUID) -> Void)?
}

extension EditingProject {
    /// The patterns the Assets tab lists, in the browser's order.
    func listedPatterns(designing designed: UUID?, sort: BrowserSort = .added) -> [Timeline] {
        let ids = timelines.filter { $0.isPattern && $0.id != designed }.map(\.id)
        return sort.ordered(ids, in: self).compactMap { timeline(id: $0) }
    }
}

private struct PatternAssetTile: View {
    let pattern: Timeline
    let project: EditingProject
    let actions: PatternAssetActions
    let focused: FocusState<UUID?>.Binding
    @Binding var isRenaming: Bool
    let pick: () -> Void

    @State private var isHovering = false
    @AppStorage(Preferences.browserSkimming) private var skimming = true
    @Environment(\.isEnabled) private var isEnabled
    @Environment(ActivePanel.self) private var activePanel: ActivePanel?
    /// The editor's, which the clips of a pattern on the timeline show too.
    @Environment(NestedTimelinePreviews.self) private var previews: NestedTimelinePreviews?
    @Environment(BrowserSkim.self) private var skim: BrowserSkim?

    private var isPicked: Bool { focused.wrappedValue == pattern.id }

    var body: some View {
        let preview = previews?.preview(of: pattern.id)
        VStack(spacing: Design.Space.close) {
            picture(preview)
            InlineNameField(
                name: pattern.name, isEditing: $isRenaming, isSelected: isPicked, onCommit: { actions.rename(pattern.id, $0) }
            )
            .font(Design.Typeface.micro)
            .foregroundStyle(isPicked ? Design.accent : Design.textSecondary)
        }
        .contentShape(Rectangle())
        // Inside the press below, whose drag gesture would otherwise take
        // the mouse first (see `TimelinesList.row`).
        .onDrag {
            skim?.end()
            return TimelinesList.dragItem(from: pattern.id, picked: BrowserSelection(), order: [pattern.id], in: project)
        }
        .onMouseDown { clicks in
            actions.press()
            guard !isRenaming else { return }
            pick()
            if clicks == 2, actions.design != nil {
                open()
            } else if !skimming, let preview {
                show(preview, at: 0)
            }
        }
        .onHover { isHovering = $0 }
        .focusable()
        .focused(focused, equals: pattern.id)
        .focusEffectDisabled()
        .onKeyPress(.return) {
            guard ownsKeys else { return .ignored }
            actions.embed(pattern.id)
            return .handled
        }
        .onKeyPress(keys: [.delete, .deleteForward]) { press in
            guard ownsKeys, let delete = actions.delete, press.modifiers.isDisjoint(with: [.control, .option, .shift]) else { return .ignored }
            delete(pattern.id)
            return .handled
        }
        .contextMenu {
            if actions.design != nil { Button("Edit in Pattern Designer", action: open) }
            if let openInNewWindow = actions.openInNewWindow { Button("Open in New Window") { openInNewWindow(pattern.id) } }
            Button("Embed in Active Timeline") { actions.embed(pattern.id) }
            Divider()
            Button("Rename Pattern") {
                pick()
                isRenaming = true
            }
            Button("Duplicate Pattern") { actions.duplicate(pattern.id) }
            Button("Find All") { actions.findAll(pattern.id) }
            if let delete = actions.delete {
                Divider()
                Button("Delete Pattern") { delete(pattern.id) }
            }
        }
        .help(actions.design == nil ? "\(pattern.name). Drag it onto the timeline." : "\(pattern.name). Double-click: edit in the Pattern Designer.")
        .accessibilityElement(children: isRenaming ? .contain : .ignore)
        .accessibilityLabel("\(pattern.name), pattern, \(pattern.timebaseSummary)")
        .accessibilityAddTraits(isPicked ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint("Puts it on the active timeline.")
        .accessibilityAction { actions.embed(pattern.id) }
        .accessibilityActions {
            if actions.design != nil { Button("Edit in pattern designer", action: open) }
            Button("Rename pattern") { isRenaming = true }
            Button("Duplicate pattern") { actions.duplicate(pattern.id) }
            Button("Find All") { actions.findAll(pattern.id) }
            if let delete = actions.delete { Button("Delete pattern") { delete(pattern.id) } }
        }
    }

    /// The browser keeps the focus while another panel is worked in, whose
    /// the keys are then.
    private var ownsKeys: Bool { !isRenaming && ActivePanel.hasKeys(.browser, activePanel) }

    private func picture(_ preview: TimelinePreview?) -> some View {
        TimelineFrame(preview: preview, time: .zero, height: AssetTiles.height)
            .frame(maxWidth: .infinity)
            .frame(height: AssetTiles.height)
            .overlay { skimLine }
            .clipShape(RoundedRectangle(cornerRadius: Design.Radius.control, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Design.Radius.control, style: .continuous)
                    .strokeBorder(isPicked ? Design.accent : isHovering ? Design.textTertiary : .clear, lineWidth: isPicked ? 2 : 1)
            }
            .overlay {
                // Skimmed across, as a strip is.
                GeometryReader { proxy in
                    Color.clear
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            guard case .active(let point) = phase, isEnabled, skimming, let preview else { return }
                            show(preview, at: point.x / max(proxy.size.width, 1))
                        }
                }
            }
    }

    private var skimLine: some View {
        GeometryReader { proxy in
            if let skim, skim.target?.item == AnyHashable(TimelineStripID(timelineID: pattern.id)), pattern.duration.seconds > 0 {
                Rectangle()
                    .fill(Design.skim)
                    .frame(width: 2)
                    .offset(x: skim.seconds / pattern.duration.seconds * proxy.size.width - 1)
            }
        }
        .allowsHitTesting(false)
    }

    /// Shows it in the viewer, `fraction` of the way through.
    private func show(_ preview: TimelinePreview, at fraction: Double) {
        let seconds = pattern.duration.seconds, rate = max(pattern.frameRate, 1)
        let last = max(0, seconds - 1 / rate)
        let at = min(last, (max(0, fraction) * seconds * rate).rounded(.down) / rate)
        let target = BrowserSkim.Target(
            item: TimelineStripID(timelineID: pattern.id),
            source: .timeline(preview, name: pattern.name, frameRate: pattern.frameRate),
            start: .zero, duration: pattern.duration
        )
        skim?.skim(target, at: at)
    }

    private func open() {
        isRenaming = false
        skim?.end()
        actions.design?(pattern.id)
    }
}
