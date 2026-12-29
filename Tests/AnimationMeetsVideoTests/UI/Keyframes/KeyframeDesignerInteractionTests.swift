import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct KeyframeDesignerInteractionTests {
    @MainActor private struct Fixture {
        let hud: KeyframeGraphHUDs
        let state: ProjectState
        let history: ProjectHistory
        let undo: UndoManager
        let key: KeyframeDesignerKey
        let target: KeyframingTarget
        let graph: ParameterKey

        init(method: EffectKind? = nil) throws {
            var project = EditingProject.empty
            let timelineID = project.rootTimelineID
            let added = project.addShapeLayer(.rectangle, to: timelineID)
            let shape = try #require(added)
            let effect = project.addEffect(.transform, toClip: shape.clipID, in: timelineID)
            let effectID = try #require(effect)
            let clip = try #require(project.clipAndLayer(shape.clipID, in: timelineID)?.clip)
            let control = try #require(clip.effect(id: effectID)?.control(.position))
            key = KeyframeDesignerKey(timelineID: timelineID, clipID: shape.clipID)
            target = .control(effectID: effectID, controlID: control.id)
            graph = try #require(KeyframeDesigner.parameterKey(of: target, in: clip, timelineID: timelineID))
            project.setKeyframing(method, driving: target, onClip: shape.clipID, in: timelineID)
            let state = ProjectState(project)
            let history = ProjectHistory(project: state.value)
            let undo = UndoManager()
            history.undoManager = undo
            history.current = { state.value }
            history.restore = { state.value = $0 }
            let hud = KeyframeGraphHUDs()
            hud.projectState = state
            hud.history = history
            hud.undoManager = undo
            hud.update(project: state.value)
            hud.onSeek = { [weak hud] in hud?.playhead = $0 }
            hud.onEdit = { [weak hud] change in
                change(&state.value)
                history.projectDidChange(state.value)
                hud?.update(project: state.held ?? state.value)
            }
            self.hud = hud
            self.state = state
            self.history = history
            self.undo = undo
        }

        /// Opens the designer's card and shows what it holds, 900 by 620,
        /// filling a window of its own, which the card works in as it does
        /// along the bottom of the editor's (`DraftCardStage` draws it
        /// there; here the points stay those of the designer itself).
        func open() throws -> EventHarness {
            hud.showDesigner(key, target: target)
            let card = try #require(hud.designerCard)
            let size = CGSize(width: 900, height: 620)
            // Done and Cancel are in the card's title strip, which isn't
            // here: behind the designer, for their keys.
            let harness = EventHarness(card.content.background { card.exits }.environment(\.isInDraftCard, true), size: size)
            card.frame = CGRect(origin: .zero, size: size)
            card.attach(to: harness.window)
            return harness
        }
    }

    @Test func anAudioBoxDragIsHeldAndUndoesInOneStep() async throws {
        let f = try Fixture(method: .audioKeys)
        defer { f.hud.closeAll() }
        let harness = try f.open()
        try await harness.settle(250)
        let before = f.state.value
        // Inside the default 40–120 Hz, -50 to -10 dB box, below the
        // transport and control picker. Both frequency and level change.
        let start = CGPoint(x: 405, y: 140)
        let middle = CGPoint(x: 430, y: 150)
        let end = CGPoint(x: 450, y: 160)
        try await harness.press(at: start, dragTo: middle)
        #expect(f.history.isInGesture)
        #expect(f.state.held != nil)
        #expect(f.state.value == before)
        // Longer than history's normal coalescing interval.
        try await harness.settle(700)
        harness.mouse(.leftMouseDragged, at: end)
        try await harness.settle()
        harness.mouse(.leftMouseUp, at: end)
        try await harness.settle(250)
        #expect(!f.history.isInGesture)
        #expect(f.state.held == nil)
        #expect(f.state.value != before)
        let after = f.state.value
        // One step of the designer's own, which the editor holds back.
        let session = try #require(f.hud.designerSession)
        #expect(!f.undo.canUndo)
        #expect(session.canUndo)
        session.undo()
        #expect(f.state.value == before)
        #expect(!session.canUndo)
        session.redo()
        #expect(f.state.value == after)
        // Done makes the run one step of the editor's.
        f.hud.closeDesigner()
        #expect(f.undo.canUndo)
        f.undo.undo()
        #expect(f.state.value == before)
        #expect(!f.undo.canUndo)
    }

    /// Done pressed by its key, a real event, after an edit to another
    /// clip: both steps are recorded in that event, which the editor's
    /// undo manager groups, so the event's group is ended between them
    /// and one undo takes back the designer's change alone (F144). No
    /// group is opened around the press: the event's own closes.
    @Test func doneByItsKeyIsUndoneApartFromAnEditElsewhere() async throws {
        let f = try Fixture()
        defer { f.hud.closeAll() }
        var added: UUID?
        f.hud.onEdit { added = $0.addShapeLayer(.ellipse, to: $0.rootTimelineID)?.clipID }
        let other = try #require(added)
        try await waitUntil("the added clip's event group closed") { f.undo.groupingLevel == 0 }
        f.undo.removeAllActions()
        let opened = f.state.value
        let harness = try f.open()
        try await harness.settle(250)

        let key = f.key, target = f.target
        f.hud.onEdit { $0.setKeyframing(.wiggler, driving: target, onClip: key.clipID, in: key.timelineID) }
        f.hud.onEdit { $0.editClip(other, in: key.timelineID) { $0.volume = AnimatedValue(-6.0) } }
        let edited = f.state.value
        var editedElsewhere = edited
        editedElsewhere.editClip(key.clipID, in: key.timelineID) { $0 = opened.clipAndLayer(key.clipID, in: key.timelineID)!.clip }
        #expect(!f.undo.canUndo)
        try await harness.settle()

        // ⌘Return.
        harness.key(code: 36, characters: "\r", flags: .command)
        try await waitUntil("Done's event group closed") { f.hud.designerCard == nil && f.undo.groupingLevel == 0 }
        #expect(!f.history.isInSession)
        #expect(f.state.value == edited)

        f.undo.undo()
        #expect(f.state.value == editedElsewhere)
        #expect(f.undo.canUndo)
        f.undo.undo()
        #expect(f.state.value == opened)
        #expect(!f.undo.canUndo)
        f.undo.redo()
        #expect(f.state.value == editedElsewhere)
        f.undo.redo()
        #expect(f.state.value == edited)
    }

    @Test func emptyAndSingleKeyframeGraphsKeepAddingAndSeeking() async throws {
        let f = try Fixture()
        defer { f.hud.closeAll() }
        let harness = try f.open()
        try await harness.settle()
        // The ruler remains operable even before the first keyframe.
        try await harness.press(at: CGPoint(x: 550, y: 155), dragTo: CGPoint(x: 570, y: 155))
        harness.mouse(.leftMouseUp, at: CGPoint(x: 570, y: 155))
        try await harness.settle()
        #expect(f.hud.playhead > .zero)
        let first = f.hud.playhead
        try await harness.click(at: CGPoint(x: 875, y: 95))
        #expect(f.state.value.components(of: f.graph)?.keyframes.count == 1)
        try await harness.press(at: CGPoint(x: 750, y: 155), dragTo: CGPoint(x: 770, y: 155))
        harness.mouse(.leftMouseUp, at: CGPoint(x: 770, y: 155))
        try await harness.settle()
        #expect(f.hud.playhead > first)
        try await harness.click(at: CGPoint(x: 875, y: 95))
        #expect(f.state.value.components(of: f.graph)?.keyframes.count == 2)
    }

    /// Puts the clip at 10 s, playing to 15 s, with keyframes at `times` on
    /// the timeline.
    private func place(_ f: Fixture, keyframesAt times: [Double]) throws {
        f.state.value.editClip(f.key.clipID, in: f.key.timelineID) { $0.startOffset = CMTime(value: 10, timescale: 1) }
        let axis = try #require(f.state.value.timeAxis(of: f.graph))
        f.state.value.editComponents(of: f.graph) { value in
            value = AnimatedValue(value.value, keyframes: times.map {
                Keyframe(time: axis.keyTime(atTimeline: CMTime(seconds: $0, preferredTimescale: 600)), value: value.value)
            })
        }
        f.hud.update(project: f.state.value)
    }

    private func keyframes(_ f: Fixture) throws -> [Double] {
        let axis = try #require(f.state.value.timeAxis(of: f.graph))
        return try #require(f.state.value.components(of: f.graph)).keyframes.map { axis.timelineTime(atKey: $0.time).seconds }
    }

    /// The keyframes outside a clip are in reach of the graph, and with
    /// Past Clip Ends on more can be set there.
    @Test func theGraphReachesKeyframesOutsideTheClipAndSetsThemThereWhenLet() async throws {
        let f = try Fixture()
        defer { f.hud.closeAll() }
        try place(f, keyframesAt: [7, 18])
        let harness = try f.open()
        try await harness.settle(250)
        // The ruler's left end says where the graph starts.
        func left() async throws -> Double {
            try await harness.click(at: CGPoint(x: 344, y: 155))
            return f.hud.playhead.seconds
        }
        let fitClip = CGPoint(x: 775, y: 608), fitKeyframes = CGPoint(x: 850, y: 608)
        #expect(try await left() > 9.5)
        try await harness.click(at: fitKeyframes)
        try await harness.settle(150)
        #expect(try await abs(left() - 6.56) < 0.1)
        harness.keepPicture("keyframes-outside")
        try await harness.click(at: fitClip)
        try await harness.settle(150)
        #expect(try await abs(left() - 9.8) < 0.1)

        try await harness.click(at: fitKeyframes)
        try await harness.settle(150)
        let empty = CGPoint(x: 460, y: 250)
        try await harness.doubleClick(at: empty)
        try await harness.settle(150)
        #expect(try keyframes(f) == [7, 18])
        #expect(RefusalNotice.shared.note?.message.contains("Past Clip Ends") == true)
        f.hud.goesPastClip = true
        try await harness.settle(150)
        harness.keepPicture("keyframes-outside-let")
        try await harness.doubleClick(at: empty)
        try await harness.settle(150)
        let after = try keyframes(f)
        #expect(after.count == 3)
        #expect(after[1] > 7 && after[1] < 10)
    }

    /// A keyframe is moved no further out than the clip's end, until let.
    @Test func aKeyframeStopsAtTheClipsEndUntilLetPastIt() async throws {
        let f = try Fixture()
        defer { f.hud.closeAll() }
        try place(f, keyframesAt: [14.75])
        let harness = try f.open()
        try await harness.settle(250)
        harness.key(code: 0, characters: "a", flags: .command)
        func right() async throws {
            harness.key(code: 124, characters: "\u{F703}", flags: .shift)
            try await harness.settle(120)
        }
        // The arrows are the graph's while it has the focus.
        try await harness.click(at: CGPoint(x: 460, y: 250))
        harness.key(code: 0, characters: "a", flags: .command)
        try await harness.settle(120)
        try await right()
        try await right()
        #expect(try keyframes(f) == [15])
        f.hud.goesPastClip = true
        try await harness.settle(120)
        try await right()
        #expect(try abs(keyframes(f)[0] - 15.4167) < 0.001)
        // Off again, it is left there, and only comes back in.
        f.hud.goesPastClip = false
        try await harness.settle(120)
        try await right()
        #expect(try abs(keyframes(f)[0] - 15.4167) < 0.001)
        harness.key(code: 123, characters: "\u{F702}", flags: .shift)
        try await harness.settle(120)
        #expect(try keyframes(f) == [15])
    }

    // A method's keyframes, baked, copy and paste with the Edit menu's keys
    // without the graph having been clicked first.
    @Test func bakedKeyframesCopyAndPasteAtThePlayhead() async throws {
        let f = try Fixture(method: .wiggler)
        defer { f.hud.closeAll() }
        let driver = try #require(f.state.value.clipAndLayer(f.key.clipID, in: f.key.timelineID)?.clip.effects.first { $0.kind == .wiggler })
        f.state.value.bakeKeyframing(driver.id, ofClip: f.key.clipID, in: f.key.timelineID)
        // Two keyframes, half a second apart, are enough to tell.
        let axis = try #require(f.state.value.timeAxis(of: f.graph))
        let start = axis.keyTime(atTimeline: .zero), half = axis.keyTime(atTimeline: CMTime(value: 1, timescale: 2))
        f.state.value.editComponents(of: f.graph) { value in
            let width = value.value.values.count
            value = AnimatedValue(value.value, keyframes: [
                Keyframe(time: start, value: ComponentValue(values: Array(repeating: 1, count: width))),
                Keyframe(time: half, value: ComponentValue(values: Array(repeating: 2, count: width)), easeIn: .easy),
            ])
        }
        f.hud.update(project: f.state.value)
        let harness = try f.open()
        try await harness.settle()
        harness.key(code: 0, characters: "a", flags: .command)
        harness.key(code: 8, characters: "c", flags: .command)
        #expect(EditorClipboard.shared.keyframes?.count == 2)
        f.hud.playhead = CMTime(value: 1, timescale: 1)
        try await harness.settle()
        harness.key(code: 9, characters: "v", flags: .command)
        try await harness.settle()
        let keyframes = try #require(f.state.value.components(of: f.graph)).keyframes
        #expect(keyframes.map { axis.timelineTime(atKey: $0.time).seconds } == [0, 0.5, 1, 1.5])
        #expect(keyframes.compactMap(\.value.values.first) == [1, 2, 1, 2])
        #expect(keyframes.last?.easeIn == .easy)
        // What was pasted is what is selected: cut, only it goes.
        harness.key(code: 7, characters: "x", flags: .command)
        try await harness.settle()
        #expect(f.state.value.components(of: f.graph)?.keyframes.map(\.time) == [start, half])
    }

    @Test func removingAudioKeysDuringADragReleasesTheProject() async throws {
        let f = try Fixture(method: .audioKeys)
        defer { f.hud.closeAll() }
        let harness = try f.open()
        try await harness.settle(250)
        try await harness.press(at: CGPoint(x: 405, y: 140), dragTo: CGPoint(x: 430, y: 150))
        #expect(f.state.isHolding)
        f.state.value.setKeyframing(nil, driving: f.target, onClip: f.key.clipID, in: f.key.timelineID)
        f.hud.update(project: f.state.value)
        try await harness.settle(250)
        #expect(!f.state.isHolding)
        #expect(f.state.held == nil)
        #expect(!f.history.isInGesture)
        harness.mouse(.leftMouseUp, at: CGPoint(x: 430, y: 150))
    }

    @Test func spaceLeavesFocusedButtonsAloneButPlaysFromTheGraph() async throws {
        let f = try Fixture()
        defer { f.hud.closeAll() }
        let harness = try f.open()
        try await harness.settle()
        var plays = 0
        f.hud.onTogglePlayback = { plays += 1 }
        // A native button exercises the same focus guard as the Control
        // picker, without opening a menu that tracks the mouse modally.
        let button = KeyCountingButton(title: "Test control", target: nil, action: nil)
        harness.window.contentView?.addSubview(button)
        let focused = harness.window.makeFirstResponder(button)
        #expect(focused)
        harness.key(code: 49, characters: " ")
        #expect(plays == 0)
        #expect(button.spaces == 1)
        harness.window.makeFirstResponder(nil)
        harness.key(code: 49, characters: " ")
        #expect(plays == 1)
    }
}
}

/// A button that counts the Spaces it is given instead of clicking: what
/// it does with one is AppKit's, which by macOS 27.2 no longer asks its
/// cell to click (F192). A real click's flash also runs a nested event
/// loop that leaves a stop for the main run loop behind; Swift Testing's
/// main actor runs on that loop, so the stop ended the whole test process,
/// quietly and with a passing exit status, partway through `UI_EVENTS=1
/// swift test` (F2).
private final class KeyCountingButton: NSButton {
    private(set) var spaces = 0

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 { spaces += 1 } else { super.keyDown(with: event) }
    }
}
