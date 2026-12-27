import AppKit
import SwiftUI

/// What Cut, Copy, Paste, Duplicate, Delete and Select All in the Edit menu do for
/// what is selected in one part of the editor, which publishes it with
/// `focusedSceneValue`. A nil command leaves it to the next part (see
/// `EditCommands`).
struct EditMenuActions {
    var cut: (() -> Void)?
    var copy: (() -> Void)?
    var paste: (() -> Void)?
    /// Puts the copied clip's effects on the selected clips.
    var pasteEffects: (() -> Void)?
    /// Pastes a copied pattern clip with a pattern of its own.
    var pasteAsNewPattern: (() -> Void)?
    var duplicate: (() -> Void)?
    var delete: (() -> Void)?
    var selectAll: (() -> Void)?
    /// What the commands act on, such as the selection and what was copied:
    /// sets with the same `state` and the same commands do the same.
    var state: AnyHashable
}

extension EditMenuActions: Equatable {
    /// Closures don't compare; the state they act on and which of them
    /// there are does. A new set for every redraw would rebuild the menu
    /// bar on every redraw.
    nonisolated static func == (lhs: EditMenuActions, rhs: EditMenuActions) -> Bool {
        lhs.state == rhs.state && lhs.offered == rhs.offered
    }

    private nonisolated var offered: [Bool] {
        [cut != nil, copy != nil, paste != nil, pasteEffects != nil, pasteAsNewPattern != nil, duplicate != nil, delete != nil, selectAll != nil]
    }
}

private struct BeatMatchEditKey: FocusedValueKey { typealias Value = EditMenuActions }
private struct EffectsEditKey: FocusedValueKey { typealias Value = EditMenuActions }
private struct TimelineEditKey: FocusedValueKey { typealias Value = EditMenuActions }
private struct BrowserEditKey: FocusedValueKey { typealias Value = EditMenuActions }
private struct ClipBinEditKey: FocusedValueKey { typealias Value = EditMenuActions }

extension FocusedValues {
    /// Beat Match's beats and sections, while it is open.
    var beatMatchEditActions: EditMenuActions? {
        get { self[BeatMatchEditKey.self] }
        set { self[BeatMatchEditKey.self] = newValue }
    }

    /// The effects panel's effects, while it shows a clip.
    var effectsEditActions: EditMenuActions? {
        get { self[EffectsEditKey.self] }
        set { self[EffectsEditKey.self] = newValue }
    }

    /// The timeline's clips, layers and sections.
    var timelineEditActions: EditMenuActions? {
        get { self[TimelineEditKey.self] }
        set { self[TimelineEditKey.self] = newValue }
    }

    /// The browser's clips or timelines, while their tab is showing.
    var browserEditActions: EditMenuActions? {
        get { self[BrowserEditKey.self] }
        set { self[BrowserEditKey.self] = newValue }
    }

    /// The clip bin's clips, while its drawer is open.
    var clipBinEditActions: EditMenuActions? {
        get { self[ClipBinEditKey.self] }
        set { self[ClipBinEditKey.self] = newValue }
    }
}

/// The Edit menu's Cut, Copy, the Pastes, Duplicate, Delete and Select All, for
/// text and for the editor alike.
///
/// Text being typed in has them first, as everywhere on the Mac. Then
/// Beat Match or the Shape Designer while it is open, then the active panel
/// (`ActivePanel`, the one with the light border). With the browser, the clip bin or the effects panel
/// active a command is that panel's or nothing: never the timeline's clip,
/// greyed out behind it. The timeline and the viewer share theirs with the
/// effects panel, which shows what is selected in them; each command goes
/// to the first that offers it (`parts`).
///
/// The panels' own key handling (`KeyPressMonitor`) still sees the keys
/// first and claims those it has always handled; what it leaves arrives
/// here.
struct EditCommands: Commands {
    @FocusedValue(\.beatMatchEditActions) private var beatMatch
    @FocusedValue(\.designerEditActions) private var designer
    @FocusedValue(\.effectsEditActions) private var effects
    @FocusedValue(\.timelineEditActions) private var timeline
    @FocusedValue(\.browserEditActions) private var browser
    @FocusedValue(\.clipBinEditActions) private var clipBin
    @FocusedValue(\.activePanel) private var activePanel

    var body: some Commands {
        CommandGroup(replacing: .pasteboard) {
            command("Cut", key: "x", text: #selector(NSText.cut(_:)), \.cut, refusal: "Nothing is selected to cut.")
            command("Copy", key: "c", text: #selector(NSText.copy(_:)), \.copy, refusal: "Nothing is selected to copy.")
            command("Paste", key: "v", text: #selector(NSText.paste(_:)), \.paste, refusal: "Nothing has been copied to paste here.")
            Button("Paste Effects") { editorAction(\.pasteEffects)?() }
                .disabled(editorAction(\.pasteEffects) == nil)
                .help("Put the copied clip\u{2019}s effects, or the copied effects, on the selected clips")
            // There only while a pattern's clip is what was copied, as in a
            // clip's own menu.
            if EditorClipboard.shared.hasPattern {
                Button("Paste as New Pattern") { editorAction(\.pasteAsNewPattern)?() }
                    .disabled(editorAction(\.pasteAsNewPattern) == nil)
            }
            Divider()
            // Text has no Duplicate of its own; while typing, ⌘D does
            // nothing rather than duplicate what is selected behind it.
            Button("Duplicate") {
                guard !isTyping else {
                    return RefusalNotice.shared.tell("Duplicate works on clips and effects, not on text being typed.")
                }
                editorAction(\.duplicate)?()
            }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(editorAction(\.duplicate) == nil)
            Button("Delete") {
                guard !sendToText(#selector(NSText.delete(_:))) else { return }
                perform(editorAction(\.delete), refusal: "Nothing is selected to delete.")
            }
            .menuKey(.delete)
            Button("Select All") {
                if sendToText(#selector(NSText.selectAll(_:))) { return }
                if let action = editorAction(\.selectAll) { return action() }
                _ = NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
            }
            .keyboardShortcut("a", modifiers: .command)
        }
    }

    private func command(_ name: String, key: KeyEquivalent, text selector: Selector, _ pick: KeyPath<EditMenuActions, (() -> Void)?>, refusal: String) -> some View {
        Button(name) {
            if !sendToText(selector) { perform(editorAction(pick), orSend: selector, refusal: refusal) }
        }
        .keyboardShortcut(key, modifiers: .command)
    }

    /// The first part of the editor's command, in order.
    private func editorAction(_ pick: KeyPath<EditMenuActions, (() -> Void)?>) -> (() -> Void)? {
        let panels = Self.parts(for: activePanel).map { part in
            switch part {
            case .timeline: timeline
            case .effects: effects
            case .browser: browser
            case .clipBin: clipBin
            }
        }
        for actions in [beatMatch, designer] + panels {
            if let action = actions?[keyPath: pick] { return action }
        }
        return nil
    }

    /// A part of the editor with commands of its own.
    enum Part { case timeline, effects, browser, clipBin }

    /// The parts asked for a command, in order, while `panel` is active.
    nonisolated static func parts(for panel: EditorPanel?) -> [Part] {
        switch panel {
        case .timeline: [.timeline, .effects]
        case .browser: [.browser]
        case .clipBin: [.clipBin]
        case .sidePanel: [.effects]
        case .effectsLibrary: []
        case .viewer, nil: [.effects, .timeline]
        }
    }

    /// Whether text is being typed in.
    private var isTyping: Bool { NSApp.keyWindow?.firstResponder is NSText }

    /// Sends `selector` to text being typed in; false when none is.
    private func sendToText(_ selector: Selector) -> Bool {
        guard isTyping else { return false }
        return NSApp.sendAction(selector, to: nil, from: nil)
    }

    /// Runs `action`, or else offers `selector` to whatever has the
    /// keyboard (a list that copies its rows, say), or else says
    /// `refusal`, where a Mac app would only beep.
    private func perform(_ action: (() -> Void)?, orSend selector: Selector? = nil, refusal: String) {
        if let action { return action() }
        if let selector, NSApp.sendAction(selector, to: nil, from: nil) { return }
        RefusalNotice.shared.tell(refusal)
    }
}
