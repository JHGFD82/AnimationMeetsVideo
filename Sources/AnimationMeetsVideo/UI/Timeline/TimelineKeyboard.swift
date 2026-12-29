import AppKit
import CoreMedia
import SwiftUI

// Keys, the menus' actions and deleting what is selected in a timeline.
extension TimelineView {
    /// Delete removes the selected loop region, else the clips and sections
    /// picked, the selected layer, transition or clip.
    func deleteSelection() -> Bool {
        // Not under a drag, which may be of what would go (see `handleKey`).
        guard !DragEscape.isActive else { return false }
        // The effects panel has the key while it is the active panel and
        // something in it is selected.
        if activePanel?.current == .sidePanel, showsEffects, effectsState.hasSelection { return false }
        if isLoopSelected {
            isLoopSelected = false
            guard playback.loop.region != nil else { return false }
            deleteLoop()
            return true
        }
        if !groupSelection.isEmpty || !pickedSectionIDs.isEmpty {
            deletePicked()
            return true
        }
        if let selectedLayerID, timeline.layer(id: selectedLayerID) != nil {
            deleteLayer(selectedLayerID)
            return true
        }
        guard let selection, selection.timelineID == timelineID else { return false }
        if let edge = selection.transitionEdge {
            host.dispatch(.removeTransition(layer: selection.layerID, clip: selection.timelineClipID, edge))
        } else {
            host.dispatch(.deleteClip(layer: selection.layerID, clip: selection.timelineClipID))
        }
        return true
    }

    /// The timeline's keys, listed in docs/accessibility.md. J, K and L
    /// shuttle (`PlaybackModel.shuttle`), or the clip skimmed in the browser
    /// while one is (`BrowserSkim.shuttle`); Shift-L shows or hides volume
    /// rows, on the selected clip's layer or on every layer with sound when
    /// nothing is selected.
    func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // Escape during a drag is the drag's (`DragEscape`), whose monitor
        // may hear it after this one: held back with the rest, it left the
        // drag going, now and then.
        if event.keyCode == 53, DragEscape.isActive { return false }
        // The rest are the active panel's, but for a drag, which holds them
        // back (below).
        guard Self.takes(event, in: activePanel?.current) else {
            return DragEscape.isActive && !(activePanel?.current == .browser && [51, 117].contains(event.keyCode))
        }
        if let handled = handleNavigationKey(event, flags: flags) { return handled }
        // Escape lets go of whatever is selected, unless it is cancelling
        // a drag.
        if event.keyCode == 53, flags.isEmpty, !ValueDragSession.isActive, hasAnythingSelected {
            clearSelection()
            return true
        }
        // While a drag runs, the keys that edit or change the tool are
        // held back: deleting the clip being dragged, or switching to the
        // blade under a trim, left the drag's previews up with nothing to
        // end them.
        if DragEscape.isActive { return true }
        // Command-A picks every clip together.
        if event.keyCode == 0, flags == .command { return selectAllClips() }
        // Delete and Forward Delete, without modifiers.
        if [51, 117].contains(event.keyCode), flags.isDisjoint(with: [.command, .control, .option, .shift]) {
            return deleteSelection()
        }
        // F9 eases, as in After Effects: Easy Ease, Shift for Ease In,
        // Command-Shift for Ease Out.
        if event.keyCode == 101, flags.isDisjoint(with: [.control, .option]) {
            let preset: KeyframeEase.Preset = flags.contains(.shift)
                ? (flags.contains(.command) ? .easeOut : .easeIn)
                : .easyEase
            return easeKeyframesAtPlayhead(preset)
        }
        // Control-Option-H holds, as After Effects' Toggle Hold Keyframe.
        if event.keyCode == 4, flags == [.control, .option] {
            return easeKeyframesAtPlayhead(.hold)
        }
        // Option-Up and Option-Down move the selected clips a layer up or
        // down, as in Premiere: the keyboard path for dragging them there.
        if [125, 126].contains(event.keyCode), flags.contains(.option), flags.isDisjoint(with: [.command, .control, .shift]),
           !controlKeepsArrowKeys(event) {
            return moveSelectionAcrossLayers(by: event.keyCode == 126 ? -1 : 1)
        }
        // With the Trim tool they do what its drags do, and the bracket keys
        // pick what they move, as in Final Cut Pro.
        if tool == .trim, let handled = handleTrimKey(event, flags: flags) { return handled }
        // With the Retime and Loop tools the nudge keys do what those do to
        // the selected clip, the keyboard path for their drags: , and .
        // move its end a frame, with Option its start, ten frames with
        // Shift.
        if tool == .retime || tool == .loop, flags.isDisjoint(with: [.command, .control]),
           let key = event.charactersIgnoringModifiers?.first,
           let frames = Self.edgeKeyFrames[key] {
            return moveSelectedEdge(flags.contains(.option) ? .leading : .trailing, byFrames: frames, retiming: tool == .retime)
        }
        // With Option they move the marker at the playhead, ten frames with
        // Shift: the keyboard path for dragging it.
        if flags.contains(.option), flags.isDisjoint(with: [.command, .control]),
           let key = event.charactersIgnoringModifiers?.first, let frames = Self.edgeKeyFrames[key] {
            return nudgeMarker(byFrames: frames)
        }
        guard flags.isDisjoint(with: [.command, .control, .option]),
              let key = event.charactersIgnoringModifiers?.lowercased().first
        else {
            return false
        }
        switch key {
        // Shift turns , and . into < and >: ten frames.
        case ",": return nudgeSelection(byFrames: -1)
        case ".": return nudgeSelection(byFrames: 1)
        case "<": return nudgeSelection(byFrames: -10)
        case ">": return nudgeSelection(byFrames: 10)
        case "=", "+": zoomAroundPlayhead(by: zoomStep); return true
        case "-": zoomAroundPlayhead(by: 1 / zoomStep); return true
        case "\\": fitToWindow(); return true
        default: break
        }
        if key == "e", flags == .shift {
            host.dispatch(.setShowsEffects(!showsEffects))
            return true
        }
        if key == "n", !flags.contains(.shift) {
            snapping.toggle()
            return true
        }
        // M marks what is selected, or the timeline, as in Final Cut Pro
        // and Premiere; Shift-M goes to the next marker.
        if key == "m" {
            if flags.contains(.shift) { return jumpToMarker(forward: true) }
            // Held down, it mustn't mark and unmark by turns.
            if !event.isARepeat { toggleMarker() }
            return true
        }
        // C, as Logic's cycle: the loop on or off, made if there is none.
        if key == "c", !flags.contains(.shift) {
            toggleLoop()
            return true
        }
        // [ and ], as Beat Match's: an end of the loop region to the
        // playhead, the keyboard path for drawing and resizing it.
        if key == "[" || key == "]" {
            if key == "[" { setLoopStartToPlayhead() } else { setLoopEndToPlayhead() }
            return true
        }
        if let chosen = TimelineTool(shortcutKey: key), !flags.contains(.shift) {
            pressToolKey(event, for: chosen)
            return true
        }
        // J, K and L, as in Final Cut Pro, Premiere and Resolve: play
        // backward, stop, play forward; J or L again plays faster.
        if !flags.contains(.shift) {
            // While the browser skims a clip they play it, as Space does;
            // with the browser active, J and L play the clip picked there.
            if let skim, ["j", "k", "l"].contains(key),
               skim.isActive || (key != "k" && activePanel?.current == .browser && skim.skimKeyboardClip()) {
                if key == "k" { skim.pause() } else { skim.shuttle(forward: key == "l") }
                return true
            }
            switch key {
            case "j": return playback.shuttle(forward: false)
            case "k": return playback.pause()
            case "l": return playback.shuttle(forward: true)
            default: break
            }
        }
        if key == "l" { return toggleVolumeRows() }
        // U, as After Effects': the animated parameters; pressed twice
        // quickly, the changed ones; again, the rows picked.
        if key == "u", !flags.contains(.shift) { return pressParameterFilter() }
        if event.keyCode == 53, parameterFilter != nil {
            parameterFilter = nil
            return true
        }
        if key == "v", !flags.contains(.shift) { return toggleSelectedClipsEnabled() }
        // Shift-F, as Final Cut's Reveal in Browser.
        if key == "f", flags == .shift { return showSelectedClipInBrowser() }
        return false
    }

    /// Whether a key is the timeline's while `panel` is the active one: all
    /// are with the timeline or the viewer. The arrows, Home and End are
    /// never another panel's: they move through what is in it, or do
    /// nothing. The effects panel has the keys that ease the keyframes at
    /// the playhead too. Everywhere, those that play and Shift-E, which
    /// shows and hides that panel. The others are the panel's own, or do
    /// nothing: they never act on what is selected in the timeline, greyed
    /// out behind it.
    static func takes(_ event: NSEvent, in panel: EditorPanel?) -> Bool {
        guard let panel, !panel.hasTimelineKeys else { return true }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased()
        if flags.isEmpty, let key, ["j", "k", "l"].contains(key) { return true }
        if flags == .shift, key == "e" { return true }
        guard panel == .sidePanel else { return false }
        switch event.keyCode {
        case 101: return flags.isDisjoint(with: [.control, .option])
        case 4: return flags == [.control, .option]
        default: return false
        }
    }

    /// Picks the selected clip's footage in the browser's Assets tab. False
    /// without a clip of media selected.
    func showSelectedClipInBrowser() -> Bool {
        guard let selection, selection.timelineID == timelineID,
              let piece = timeline.layer(id: selection.layerID)?.clips.first(where: { $0.id == selection.timelineClipID })?.footagePiece
        else { return false }
        NotificationCenter.default.post(name: .revealInBrowser, object: piece)
        return true
    }

    /// Turns the selected clips off, or on again when all of them are off:
    /// the clips picked together, else the selected clip. False with none.
    @discardableResult
    func toggleSelectedClipsEnabled() -> Bool {
        var ids = groupSelection
        if ids.isEmpty, let selection, selection.timelineID == timelineID { ids = [selection.timelineClipID] }
        guard !ids.isEmpty else { return false }
        var changed = false
        host.dispatch(.editProject { changed = $0.toggleEnabled(ofClips: ids, in: timelineID) })
        return changed
    }

    // MARK: - Playhead keys and the menus

    /// What the menus' selection items act on (see
    /// `TimelineMenuState`): the clips picked together or the selected
    /// clip, and whether Delete would remove anything, by the same rules
    /// as `deleteSelection`.
    var menuSelection: TimelineMenuState.Selection {
        var clips = groupSelection
        if clips.isEmpty, let selection, selection.timelineID == timelineID { clips = [selection.timelineClipID] }
        let effectsTakeDelete = activePanel?.current == .sidePanel && showsEffects && effectsState.hasSelection
        let sections = pickedSectionIDs
        let hasSection = !sections.isEmpty
        let layer = selectedLayerID.flatMap { timeline.layer(id: $0) }
        let hasSelected = isLoopSelected || !groupSelection.isEmpty || hasSection || layer != nil || selection?.timelineID == timelineID
        // A layer goes with its clips, which may be open in the motion
        // designer (the clips picked are checked in `TimelineMenuState`).
        let locked = projectState?.lockedClipIDs ?? []
        let deletesLocked = !isLoopSelected && groupSelection.isEmpty && !hasSection
            && layer?.clips.contains { locked.contains($0.id) } == true
        return TimelineMenuState.Selection(
            clips: clips, sections: sections, canDelete: hasSelected && !effectsTakeDelete && !deletesLocked, markerOwners: markerOwners
        )
    }

    /// What the Playback, Timeline and View menus do in this timeline. See
    /// `TimelineActions`.
    var actions: TimelineActions {
        TimelineActions(
            togglePlayback: { playback.togglePlayback() },
            shuttle: { playback.shuttle(forward: $0) },
            pause: { playback.pause() },
            step: { stepPlayhead(byFrames: $0) },
            goToStart: { parkPlayhead(at: .zero) },
            goToEnd: { parkPlayhead(at: timeline.duration) },
            previousEdit: { _ = jumpToEdit(forward: false) },
            nextEdit: { _ = jumpToEdit(forward: true) },
            splitAtPlayhead: { _ = splitAtPlayhead() },
            splitAllAtPlayhead: { _ = splitAtPlayhead(everyClip: true) },
            addFreezeFrame: { _ = addFreezeFrame() },
            nudge: { _ = nudgeSelection(byFrames: $0) },
            toggleEnabled: { toggleSelectedClipsEnabled() },
            isSnapping: snapping,
            toggleSnapping: { snapping.toggle() },
            toggleLoop: { toggleLoop() },
            setLoopStart: { setLoopStartToPlayhead() },
            setLoopEnd: { setLoopEndToPlayhead() },
            removeLoop: { deleteLoop() },
            tool: tool,
            setTool: { tool = $0 },
            zoomIn: { zoomAroundPlayhead(by: zoomStep) },
            zoomOut: { zoomAroundPlayhead(by: 1 / zoomStep) },
            zoomToFit: { fitToWindow() },
            renderNow: renderer.flatMap { renderer in renderer.canRenderNow ? { renderer.renderNow() } : nil },
            timelineID: timelineID,
            structure: project.structure,
            toggleMarker: { toggleMarker() },
            renameMarker: { renameMarkerAtPlayhead() },
            jumpToMarker: { _ = jumpToMarker(forward: $0) },
            nudgeMarker: { _ = nudgeMarker(byFrames: $0) },
            ease: { preset in
                // The key does nothing with none there; an item picked says so.
                if !easeKeyframesAtPlayhead(preset) {
                    RefusalNotice.shared.tell("There are no keyframes at the playhead to ease.")
                }
            },
            addGenerator: { addShapeLayer($0) },
            chooseSVG: { chooseSVG() },
            addAdjustmentLayer: { addAdjustmentLayer() },
            record: timeline.isPattern ? nil : { takeRecording.isShown = true },
            toggleVolumeRows: { _ = toggleVolumeRows() },
            parameterFilter: parameterFilter,
            setParameterFilter: { parameterFilter = $0 }
        )
    }

    /// ← and → step a frame (ten with Shift), ↑ and ↓ go to the previous or
    /// next edit, Home and End to the start and end. Nil for other keys.
    /// False, leaving the key alone, while a list or other control that
    /// uses these keys itself has the keyboard.
    func handleNavigationKey(_ event: NSEvent, flags: NSEvent.ModifierFlags) -> Bool? {
        let left: UInt16 = 123, right: UInt16 = 124, down: UInt16 = 125, up: UInt16 = 126
        let home: UInt16 = 115, end: UInt16 = 119
        guard [left, right, down, up, home, end].contains(event.keyCode),
              flags.isDisjoint(with: [.command, .control, .option])
        else {
            return nil
        }
        guard !controlKeepsArrowKeys(event) else { return false }
        let frames = flags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case left: stepPlayhead(byFrames: -frames)
        case right: stepPlayhead(byFrames: frames)
        case up: return jumpToEdit(forward: false)
        case down: return jumpToEdit(forward: true)
        case home: parkPlayhead(at: .zero)
        default: parkPlayhead(at: timeline.duration)
        }
        return true
    }

    /// Whether a control with the keyboard keeps the arrow keys: not one left
    /// with it in another panel than the active one, as a list is by a
    /// click on the timeline, which never takes the keyboard.
    private func controlKeepsArrowKeys(_ event: NSEvent) -> Bool {
        let responder = event.window?.firstResponder
        guard Self.keepsArrowKeys(responder) else { return false }
        guard let activePanel, let view = responder as? NSView, let panel = activePanel.panel(holding: view) else { return true }
        return panel == activePanel.current
    }

    /// Whether `responder`, having the keyboard, uses the arrow, Home and
    /// End keys itself: a control does (a list, a slider, a menu, which
    /// opens on ↑ and ↓), except a button or checkbox, which only takes
    /// Space, so one left with the keyboard on the toolbar or a rail
    /// doesn't keep them from the playhead.
    static func keepsArrowKeys(_ responder: NSResponder?) -> Bool {
        guard responder is NSControl else { return false }
        return !(responder is NSButton) || responder is NSPopUpButton
    }

    /// Pauses and puts the playhead at `time`, on a frame within the
    /// timeline.
    func parkPlayhead(at time: CMTime) {
        playback.player.pause()
        let parked = timeline.snappedToFrame(CMTimeMinimum(CMTimeMaximum(.zero, time), timeline.duration))
        host.dispatch(.scrub(parked))
        reveal(parked)
    }

    /// Pauses and moves the playhead `frames` frames, back when negative.
    func stepPlayhead(byFrames frames: Int) {
        let from = timeline.snappedToFrame(livePlayheadTime)
        parkPlayhead(at: CMTimeAdd(from, CMTimeMultiply(timeline.frameDuration, multiplier: Int32(clamping: frames))))
    }

    /// Moves the playhead to the nearest clip edge (or the timeline's end)
    /// after it, or before it. False when there is none that way.
    @discardableResult
    func jumpToEdit(forward: Bool) -> Bool {
        let now = timeline.snappedToFrame(livePlayheadTime)
        let edges = timeline.layers.flatMap { $0.clips.flatMap { [$0.startOffset, $0.endOffset] } } + [timeline.duration]
        let frames = edges.map { timeline.snappedToFrame($0) }
        guard let target = forward ? frames.filter({ $0 > now }).min() : frames.filter({ $0 < now }).max() else {
            return false
        }
        parkPlayhead(at: target)
        return true
    }

    /// Moves the selected clip `frames` frames, later when positive, by the
    /// same rules as dragging it, or the clips picked together, each on its
    /// own layer. False with no clip selected.
    /// The frames each nudge key moves an edge with the Retime or Loop
    /// tool: Shift turns , and . into < and >.
    static let edgeKeyFrames: [Character: Int] = [",": -1, ".": 1, "<": -10, ">": 10]

    /// Moves the selected clip's edge `frames` frames later (earlier if
    /// negative), as the Retime tool's drag does by changing its speed, or
    /// the Loop tool's by repeating it. One the clip refuses says why.
    /// False with no clip selected.
    func moveSelectedEdge(_ edge: ClipEdge, byFrames frames: Int, retiming: Bool) -> Bool {
        guard !timeline.isOnePicture else { return true }
        guard let selection, selection.timelineID == timelineID,
              let layer = timeline.layer(id: selection.layerID),
              let clip = layer.clips.first(id: selection.timelineClipID)
        else {
            return false
        }
        if let reason = host.readProject().refusal(of: retiming ? .retime : .loop, for: clip, on: layer.kind) {
            RefusalNotice.shared.tell(reason)
            return true
        }
        let distance = CMTimeMultiply(timeline.frameDuration, multiplier: Int32(clamping: frames))
        let time = CMTimeAdd(edge == .leading ? clip.startOffset : clip.endOffset, distance)
        host.dispatch(
            retiming ? .retimeClip(layer: layer.id, clip: clip.id, edge, to: time)
                : .loopClip(layer: layer.id, clip: clip.id, edge, to: time)
        )
        return true
    }

    @discardableResult
    func nudgeSelection(byFrames frames: Int) -> Bool {
        guard !timeline.isOnePicture else { return true }
        if !groupSelection.isEmpty || !pickedSectionIDs.isEmpty {
            return moveGroup(by: CMTimeMultiply(timeline.frameDuration, multiplier: Int32(clamping: frames)))
        }
        guard let selection, selection.timelineID == timelineID,
              let clip = timeline.layer(id: selection.layerID)?.clips.first(id: selection.timelineClipID)
        else {
            return false
        }
        let distance = CMTimeMultiply(timeline.frameDuration, multiplier: Int32(clamping: frames))
        host.dispatch(.moveClip(layer: selection.layerID, clip: clip.id, toLayer: nil, start: CMTimeAdd(clip.startOffset, distance)))
        return true
    }

    /// Splits at the playhead, as Final Cut's Blade (⌘B) and Blade All
    /// (⇧⌘B): the selected clips the playhead is in (the clip selected, or
    /// those picked together), or with nothing selected, or `everyClip`,
    /// every clip the playhead is in, on every layer. Always at the
    /// playhead, never at the skimmer. False when it splits none.
    @discardableResult
    func splitAtPlayhead(everyClip: Bool = false) -> Bool {
        let time = timeline.snappedToFrame(livePlayheadTime)
        var chosen = groupSelection
        if chosen.isEmpty, let selection, selection.timelineID == timelineID { chosen = [selection.timelineClipID] }
        let targets = timeline.clipsToSplit(at: time, selected: chosen, everyClip: everyClip)
        for target in targets { host.dispatch(.bladeClip(layer: target.layerID, clip: target.clipID, at: time)) }
        return !targets.isEmpty
    }

    /// Eases the keyframes at the playhead: the selected clip's controls
    /// while the effects panel shows, and the volume rows that are showing,
    /// under the selected clip's layer or under every layer when nothing is
    /// selected. False when there are none.
    func easeKeyframesAtPlayhead(_ preset: KeyframeEase.Preset) -> Bool {
        let time = timeline.snappedToFrame(playheadTime)
        let layers: [TimelineLayer]
        if let selection, selection.timelineID == timelineID, let layer = timeline.layer(id: selection.layerID) {
            layers = [layer]
        } else {
            layers = timeline.layers
        }
        var eased = false
        // With the effects panel open, the selected clip's controls count.
        if showsEffects, let selection, selection.timelineID == timelineID,
           let clip = project.clipAndLayer(selection.timelineClipID, in: timelineID)?.clip {
            var copy = clip
            if copy.easeKeyframes(atTimelineTime: time, frame: timeline.frameDuration, preset) {
                host.dispatch(.editProject { $0.editClip(clip.id, in: timelineID) { $0 = copy } })
                eased = true
            }
        }
        for layer in layers {
            if showsVolume(of: layer), layer.volume.keyframe(at: time) != nil {
                host.dispatch(.editVolume(layer: layer.id) { $0.applyEase(preset, at: time) })
                eased = true
            }
        }
        return eased
    }

    /// Shift-L shows volume, after levels' L in After Effects (pressing it
    /// again hides it; L alone plays forward): each clip's as a line across it, and a Sound or Music layer's as
    /// a row under it. Acts on the selected clip's layer, or on every layer
    /// with sound when nothing is selected.
    /// U: the animated parameters' rows on every layer, the changed ones'
    /// when pressed again within 0.4 s, or back to the rows picked.
    func pressParameterFilter() -> Bool {
        let now = Date()
        if parameterFilter == .animated, let last = lastParameterFilterPress, now.timeIntervalSince(last) < 0.4 {
            parameterFilter = .changed
            lastParameterFilterPress = nil
        } else {
            parameterFilter = parameterFilter == nil ? .animated : nil
            lastParameterFilterPress = now
        }
        AccessibilityNotification.Announcement(parameterFilter?.note ?? "Parameter rows picked").post()
        return true
    }

    func toggleVolumeRows() -> Bool {
        let targets: [TimelineLayer]
        if let selection, selection.timelineID == timelineID, let layer = timeline.layer(id: selection.layerID) {
            targets = project.layerPlaysAudio(layer) ? [layer] : []
        } else {
            targets = timeline.layers.filter { project.layerPlaysAudio($0) }
        }
        guard !targets.isEmpty else { return false }
        let hiding = targets.allSatisfy { volumeRevealed.contains($0.id) }
        for layer in targets {
            if hiding { volumeRevealed.remove(layer.id) } else { volumeRevealed.insert(layer.id) }
        }
        return true
    }
}
