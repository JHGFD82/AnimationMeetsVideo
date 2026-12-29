import CoreMedia
import SwiftUI

/// What the Edit menu and a clip's context menu do with a clip.
enum ClipboardCommand: Equatable {
    case cut, copy, paste, duplicate
    /// Pastes with the patterns of the copied clips as new ones.
    case pasteAsNewPattern
    /// Takes the clip, or the clips picked with it, into a timeline of
    /// their own, which stands in their place.
    case nest
    /// New Pattern from Clips: makes a pattern of copies of them and opens it.
    case newPattern(hidingOriginals: Bool)
    /// Deletes the clip, or the clips picked with it, without copying.
    case delete
}

// Cutting, copying, pasting and duplicating clips (see docs/timeline.md,
// "Copy, paste and duplicate").
extension TimelineView {
    /// The selected clip in this timeline, unless one of its transitions
    /// is selected instead.
    private var selectedClip: (layerID: UUID, clipID: UUID)? {
        guard let selection, selection.timelineID == timelineID, selection.transitionEdge == nil else { return nil }
        return (selection.layerID, selection.timelineClipID)
    }

    /// The clips Paste puts copied effects on: those picked together, or
    /// the one selected.
    private var clipsTakingEffects: Set<UUID> {
        groupSelection.isEmpty ? Set(selectedClip.map { [$0.clipID] } ?? []) : groupSelection
    }

    /// Whether Paste puts copied effects on the selected clips: only
    /// effects were copied, so there are no clips to paste.
    private var pastesEffects: Bool {
        let clipboard = EditorClipboard.shared
        return clipboard.effects != nil && !clipboard.hasClips && !clipsTakingEffects.isEmpty
    }

    /// Paste Effects: the copied effects added to each of the clips that
    /// has a stack for them, and a copied clip's time and shutter put in
    /// place of theirs where different, as one edit.
    func pasteEffects(onto ids: Set<UUID>) {
        let clipboard = EditorClipboard.shared
        let bundle = clipboard.effects, source = clipboard.clip?.clip
        guard bundle != nil || source != nil else { return }
        host.dispatch(.editProject { project in
            for id in ids {
                guard let clip = project.clipAndLayer(id, in: timelineID)?.clip,
                      project.hasEffectStack(clip) || project.playsAudio(clip)
                else { continue }
                if let bundle { project.paste(bundle, ontoClip: id, in: timelineID) }
                if let source { project.pasteTimeAndShutter(of: source, ontoClip: id, in: timelineID) }
            }
        })
    }

    /// Whether any of the clips has a stack for effects.
    private func takesEffects(_ ids: Set<UUID>) -> Bool {
        ids.contains { id in
            project.clipAndLayer(id, in: timelineID).map { project.hasEffectStack($0.clip) || project.playsAudio($0.clip) } ?? false
        }
    }

    /// What the Edit menu does in this timeline. See `EditCommands`.
    var editActions: EditMenuActions {
        let clip = selectedClip
        let picked = !groupSelection.isEmpty
        let canPaste = EditorClipboard.shared.clip.map { project.canPaste($0, into: timelineID) }
            ?? EditorClipboard.shared.group.map { project.canPaste($0, into: timelineID) } ?? false
        // With only effects copied, Paste puts them on the selected clips;
        // Paste Effects does whatever else was copied with them.
        let mayTakeEffects = !clipsTakingEffects.isEmpty && lockedClipIDs.isDisjoint(with: clipsTakingEffects)
        let pastesEffects = pastesEffects && mayTakeEffects
        let canPasteEffects = EditorClipboard.shared.canPasteEffects && mayTakeEffects && takesEffects(clipsTakingEffects)
        let effectTargets = clipsTakingEffects
        let hasSelection = selection?.timelineID == timelineID || selectedLayerID != nil || !pickedSections.isEmpty || picked
        let onClip = { (command: ClipboardCommand) -> (() -> Void)? in
            if picked { return { groupClipboard(command) } }
            return clip.map { clip in { clipboard(command, layerID: clip.layerID, clipID: clip.clipID) } }
        }
        // Clips open in the motion designer can't be changed: what would
        // change one isn't offered (Copy still is).
        let ids = picked ? groupSelection : Set(clip.map { [$0.clipID] } ?? [])
        let changesLocked = !ids.isDisjoint(with: lockedClipIDs)
        let pasteLeavesLocked = canPaste && leavesLockedClips { project in
            if let group = EditorClipboard.shared.group {
                _ = project.paste(group, in: timelineID, at: playheadTime)
            } else if let bundle = EditorClipboard.shared.clip {
                _ = project.paste(bundle, in: timelineID, onto: clip?.layerID ?? selectedLayerID, at: playheadTime)
            }
        }
        let hasPattern = EditorClipboard.shared.hasPattern
        let newPatternLeavesLocked = hasPattern && leavesLockedClips { project in
            if let group = EditorClipboard.shared.group?.asNewPatterns(in: project) {
                _ = project.paste(group, in: timelineID, at: playheadTime)
            } else if let bundle = EditorClipboard.shared.clip?.asNewPattern(in: project) {
                _ = project.paste(bundle, in: timelineID, onto: clip?.layerID ?? selectedLayerID, at: playheadTime)
            }
        }
        let duplicateLeavesLocked = !changesLocked && leavesLockedClips { project in
            if picked { _ = project.duplicateClips(groupSelection, in: timelineID) }
            else if let clip { _ = project.duplicateClip(clip.clipID, in: timelineID) }
        }
        // A selected layer may hold one too (`menuSelection`).
        let canDelete = hasSelection && !changesLocked && (lockedClipIDs.isEmpty || menuSelection.canDelete)
        return EditMenuActions(
            cut: changesLocked ? nil : onClip(.cut),
            copy: onClip(.copy),
            paste: pastesEffects ? { pasteEffects(onto: effectTargets) }
                : pasteLeavesLocked ? { clipboard(.paste, layerID: clip?.layerID ?? selectedLayerID, clipID: nil) } : nil,
            pasteEffects: canPasteEffects ? { pasteEffects(onto: effectTargets) } : nil,
            pasteAsNewPattern: newPatternLeavesLocked ? { clipboard(.pasteAsNewPattern, layerID: clip?.layerID ?? selectedLayerID, clipID: nil) } : nil,
            duplicate: duplicateLeavesLocked ? onClip(.duplicate) : nil,
            delete: canDelete ? { _ = deleteSelection() } : nil,
            selectAll: timeline.hasClips ? { _ = selectAllClips() } : nil,
            state: [timelineID, clip?.clipID, selectedLayerID, pickedSections.items, hasSelection, canPaste, groupSelection,
                    changesLocked, pasteLeavesLocked, newPatternLeavesLocked, duplicateLeavesLocked, canDelete, pastesEffects] as [AnyHashable?]
        )
    }

    /// Clips open in the motion designer, which nothing here may change.
    var lockedClipIDs: Set<UUID> { projectState?.lockedClipIDs ?? [] }

    /// Whether `edit` would leave the clips open in the motion designer
    /// alone, tried on a copy of the project; true with none open.
    private func leavesLockedClips(_ edit: (inout EditingProject) -> Void) -> Bool {
        guard let projectState, !projectState.lockedClipIDs.isEmpty else { return true }
        var trial = project
        edit(&trial)
        return projectState.allows(trial, from: windowID)
    }

    /// An Option-drag of a clip: a copy lands where the drag would have
    /// moved it, onto `target` or its own layer, or onto a new layer at
    /// `place`, and is selected. The clip itself stays.
    func copyClip(_ clipID: UUID, from layerID: UUID, to start: CMTime, onto target: UUID?, newLayer place: NewLayerPlace?) {
        var placed: (layerID: UUID, clip: TimelineClip)?
        host.dispatch(.editProject { project in
            guard let bundle = project.clipBundle(clipID, in: timelineID) else { return }
            let pasted = if let place {
                project.paste(bundle, in: timelineID, newLayer: place.kind, end: place.end, at: start)
            } else {
                project.paste(bundle, in: timelineID, onto: target ?? layerID, at: start)
            }
            guard let pasted, let clip = project.clipAndLayer(pasted.clipID, in: timelineID)?.clip else { return }
            placed = (pasted.layerID, clip)
        })
        guard let placed else { return }
        if place != nil { layerEdge.layerWasMade() }
        host.dispatch(.selectClip(layer: placed.layerID, clip: placed.clip))
    }

    /// Cuts, copies or duplicates a clip, or pastes the copied clip at the
    /// playhead, onto `layerID` when that layer takes it. A pasted or
    /// duplicated clip is selected, and a paste leaves the playhead at its
    /// end, so pasting again puts the next copy after it.
    func clipboard(_ command: ClipboardCommand, layerID: UUID?, clipID: UUID?) {
        // Several clips copied together paste together; a command on one of
        // several picked together is on all of them.
        let pastes = command == .paste || command == .pasteAsNewPattern
        if pastes, EditorClipboard.shared.group != nil { return pasteGroup(asNewPatterns: command == .pasteAsNewPattern) }
        if !pastes, let clipID, groupSelection.contains(clipID) { return groupClipboard(command) }
        switch command {
        case .copy, .cut:
            let project = host.readProject()
            guard let layerID, let clipID, let bundle = project.clipBundle(clipID, in: timelineID) else { return }
            EditorClipboard.shared.copy(clip: bundle, effects: project.bundle(ofEffects: nil, fromClip: clipID, in: timelineID))
            if command == .cut { host.dispatch(.deleteClip(layer: layerID, clip: clipID)) }
        case .paste, .pasteAsNewPattern:
            let isNew = command == .pasteAsNewPattern, before = host.readProject()
            guard let copied = EditorClipboard.shared.clip, let bundle = isNew ? copied.asNewPattern(in: before) : copied else { return }
            var placed: (layerID: UUID, clip: TimelineClip)?
            host.dispatch(.editProject { project in
                guard let pasted = project.paste(bundle, in: timelineID, onto: layerID, at: playheadTime),
                      let clip = project.clipAndLayer(pasted.clipID, in: timelineID)?.clip
                else { return }
                placed = (pasted.layerID, clip)
            })
            guard let placed else { return RefusalNotice.shared.tellUnlessJustTold(RefusalReason.paste) }
            host.dispatch(.selectClip(layer: placed.layerID, clip: placed.clip))
            parkPlayhead(at: placed.clip.endOffset)
            if let note = before.differenceNote(pasting: [bundle]) { RefusalNotice.shared.tell(note) }
        case .nest:
            if let clipID { nest([clipID]) }
        case .newPattern(let hidingOriginals):
            if let clipID { makePattern(from: [clipID], hidingOriginals: hidingOriginals) }
        case .delete:
            guard let layerID, let clipID else { return }
            host.dispatch(.deleteClip(layer: layerID, clip: clipID))
        case .duplicate:
            guard let clipID else { return }
            var copy: (clip: TimelineClip, layer: TimelineLayer)?
            host.dispatch(.editProject { project in
                copy = project.duplicateClip(clipID, in: timelineID).flatMap { project.clipAndLayer($0, in: timelineID) }
            })
            if let copy { host.dispatch(.selectClip(layer: copy.layer.id, clip: copy.clip)) }
        }
    }
}
