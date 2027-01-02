import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Drives a `ProjectHistory` the way the editor does: the app owns the
/// project value, and tells the history whenever it changes.
@MainActor
private final class Harness {
    var project = EditingProject.empty
    let history: ProjectHistory
    let undoManager = UndoManager()
    private var clock = Date(timeIntervalSince1970: 1_000)

    init() {
        history = ProjectHistory(project: project)
        history.undoManager = undoManager
        history.restore = { [unowned self] in project = $0 }
    }

    /// Applies an edit `gap` seconds after the previous one.
    func edit(after gap: TimeInterval = 10, _ change: (inout EditingProject) -> Void) {
        clock = clock.addingTimeInterval(gap)
        change(&project)
        history.projectDidChange(project, now: clock)
        closeEventGroup()
    }

    /// The undo manager groups registrations per run loop event, so let the
    /// loop turn the way it would between two user actions, until the
    /// event's group has closed: one turn doesn't always close it.
    func closeEventGroup() {
        var turns = 0
        repeat {
            let turn = Timer(timeInterval: 0, repeats: false) { _ in }
            RunLoop.current.add(turn, forMode: .default)
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
            turns += 1
        } while undoManager.groupingLevel > 0 && turns < 40
    }

    /// A designer's Done `gap` seconds after the last edit: the hold ends
    /// and both steps are recorded in the one event, which then ends.
    func endDesigner(_ hold: ProjectHistory.DesignerHold, elsewhere: EditingProject, name: String? = nil, after gap: TimeInterval = 0.1) throws {
        clock = clock.addingTimeInterval(gap)
        try history.endDesigner(hold, elsewhere: elsewhere, designed: project, name: name, at: clock)
        closeEventGroup()
    }

    func undo() {
        undoManager.undo()
        closeEventGroup()
        // The app reports the restored value back; it must not be recorded.
        history.projectDidChange(project, now: clock)
    }

    func redo() {
        undoManager.redo()
        closeEventGroup()
        history.projectDidChange(project, now: clock)
    }
}

@MainActor
@Suite struct ProjectHistoryTests {
    /// Clips added at the playhead from the clip bin, pushing others along
    /// and leaving the bin: one Undo puts all of it back.
    @Test func addingAtThePlayheadIsOneStep() throws {
        func frames(_ count: Int64) -> CMTime { CMTime(value: count, timescale: 24) }
        let shot = MediaClip(
            name: "Shot", kind: .video, url: nil, duration: frames(240), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        let h = Harness()
        h.edit { project in
            project.clips = [shot]
            _ = project.addPieces([MediaPiece(assetID: shot.id, start: .zero, end: frames(48))], intoTimeline: project.rootTimelineID)
            _ = project.stow([12, 24].map { MediaPiece(assetID: shot.id, start: .zero, end: frames($0)) })
        }
        let before = h.project
        let binned = before.clipBin.map(\.id)
        h.edit { _ = $0.addAtPlayhead($0.binPieces(binned), in: $0.rootTimelineID, at: frames(6), takingFromBin: binned) }
        let after = h.project
        #expect(after.timelines[0].layers.map { $0.clips.map(\.startOffset) } == [[frames(0), frames(12), frames(36)]])
        #expect(after.clipBin.isEmpty)
        h.undo()
        #expect(h.project == before)
        h.redo()
        #expect(h.project == after)
    }

    @Test func aGestureIsOneStepHoweverLongItTakes() {
        let h = Harness()
        h.edit { $0.name = "Before" }
        h.history.beginGesture()
        // Far apart in time, and several changes: still one step.
        h.edit(after: 5) { $0.name = "A" }
        h.edit(after: 5) { $0.name = "B" }
        h.edit(after: 5) { $0.name = "C" }
        h.history.endGesture(h.project)
        h.closeEventGroup()
        h.undo()
        #expect(h.project.name == "Before")
    }

    @Test func aQuietGestureIsOneStepAndDoesNotHoldTheViewer() {
        let h = Harness()
        h.edit { $0.name = "Before" }
        // The notifications are posted on this thread, as the gesture
        // begins and ends.
        final class Count: @unchecked Sendable { var value = 0 }
        let told = Count()
        let observers = [Notification.Name.valueGestureDidBegin, .valueGestureDidEnd].map {
            NotificationCenter.default.addObserver(forName: $0, object: h.history, queue: nil) { _ in told.value += 1 }
        }
        defer { observers.forEach(NotificationCenter.default.removeObserver) }
        h.history.beginGesture(quietly: true)
        h.edit(after: 5) { $0.name = "A" }
        h.edit(after: 5) { $0.name = "B" }
        h.history.endGesture(h.project)
        h.closeEventGroup()
        #expect(told.value == 0)
        h.undo()
        #expect(h.project.name == "Before")
    }

    @Test func aGesturePutBackLeavesNoStep() {
        let h = Harness()
        h.edit { $0.name = "Before" }
        h.undoManager.removeAllActions()
        h.history.beginGesture()
        h.edit(after: 1) { $0.name = "Moved" }
        h.edit(after: 1) { $0.name = "Before" }
        h.history.endGesture(h.project)
        #expect(!h.undoManager.canUndo)
    }

    @Test func undoRestoresPreviousProjectAndRedoReappliesIt() {
        let h = Harness()
        h.edit { $0.name = "First" }
        h.edit { $0.name = "Second" }

        h.undo()
        #expect(h.project.name == "First")
        h.undo()
        #expect(h.project.name == "Untitled Project")
        #expect(!h.undoManager.canUndo)

        h.redo()
        #expect(h.project.name == "First")
        h.redo()
        #expect(h.project.name == "Second")
        #expect(!h.undoManager.canRedo)
    }

    @Test func rapidChangesMergeIntoOneStep() {
        let h = Harness()
        h.edit { $0.name = "A" }
        h.edit(after: 0.1) { $0.name = "AB" }
        h.edit(after: 0.1) { $0.name = "ABC" }

        h.undo()
        #expect(h.project.name == "Untitled Project")
        #expect(!h.undoManager.canUndo)
    }

    @Test func changesFarApartAreSeparateSteps() {
        let h = Harness()
        h.edit { $0.name = "A" }
        h.edit(after: 2) { $0.name = "B" }

        h.undo()
        #expect(h.project.name == "A")
    }

    @Test func newEditAfterUndoClearsRedo() {
        let h = Harness()
        h.edit { $0.name = "A" }
        h.undo()
        #expect(h.undoManager.canRedo)

        h.edit { $0.name = "B" }
        #expect(!h.undoManager.canRedo)
        #expect(h.project.name == "B")
    }

    @Test func unchangedProjectRecordsNothing() {
        let h = Harness()
        h.edit { _ in }
        #expect(!h.undoManager.canUndo)
    }

    @Test func resetDiscardsHistoryAndTreatsNewProjectAsBaseline() {
        let h = Harness()
        h.edit { $0.name = "A" }

        var opened = EditingProject.empty
        opened.name = "Opened"
        h.project = opened
        h.history.reset(to: opened)
        h.history.projectDidChange(h.project)

        #expect(!h.undoManager.canUndo)
        #expect(!h.undoManager.canRedo)
    }

    @Test func adoptedChangesAreNotUndoable() {
        let h = Harness()
        h.project.name = "Saved As"
        h.history.adopt { $0.name = "Saved As" }
        h.history.projectDidChange(h.project)

        #expect(!h.undoManager.canUndo)
    }

    @Test func undoAfterSaveAsKeepsMediaWhereTheSaveMovedIt() {
        let h = Harness()
        let old = URL(fileURLWithPath: "/Old.amv/Media/clip.mov")
        let new = URL(fileURLWithPath: "/New.amv/Media/clip.mov")
        let media = MediaClip(
            name: "Clip", kind: .video, url: old,
            duration: .init(seconds: 5, preferredTimescale: 600),
            frameRate: 24, colorSpace: .rec709, codecName: "Stub"
        )
        h.edit { $0.addMedia(media) }
        h.edit { $0.name = "Edited" }

        // Save As copies the file into the new package.
        let original = h.project
        var saved = original
        saved.clips[0].url = new
        h.history.adoptMediaLocations(of: original, from: saved)
        h.project.applyMediaLocations(from: saved)
        h.history.projectDidChange(h.project)

        h.undo()
        #expect(h.project.name == "Untitled Project")
        #expect(h.project.clips.first?.url == new)
        h.redo()
        #expect(h.project.clips.first?.url == new)
    }

    /// Replacing media can't be undone (media-replacement.md): it is no
    /// step of its own, and undoing or redoing the edits around it keeps
    /// the replaced file, its length and its alignment.
    @Test func undoKeepsAReplacedFile() {
        let h = Harness()
        let media = MediaClip(
            name: "Clip", kind: .video, url: URL(fileURLWithPath: "/Footage/draft.mov"),
            duration: .init(seconds: 5, preferredTimescale: 600),
            frameRate: 24, colorSpace: .rec709, codecName: "Stub"
        )
        h.edit { $0.addMedia(media) }
        h.edit { $0.name = "Edited" }

        var final = media
        final.url = URL(fileURLWithPath: "/Footage/final.mov")
        final.duration = .init(seconds: 6, preferredTimescale: 600)
        let offset = CMTime(seconds: 1, preferredTimescale: 600)
        var replaced = h.project
        replaced.replaceMedia(id: media.id, with: final, offset: offset)
        h.history.adoptReplacement(of: media.id, in: replaced)
        h.project = replaced
        h.history.projectDidChange(h.project)

        h.undo()
        #expect(h.project.name == "Untitled Project")
        #expect(h.project.clips.first?.url == final.url)
        #expect(h.project.clips.first?.duration == final.duration)
        #expect(h.project.clips.first?.alignmentOffset == offset)
        h.undo()
        #expect(h.project.clips.isEmpty)
        h.redo()
        #expect(h.project.clips.first?.url == final.url)
        h.redo()
        #expect(h.project.name == "Edited")
        #expect(h.project.clips.first?.url == final.url)
    }

    /// Saving after every change listens for edits landing: each edit, a
    /// gesture once when it ends (never during it), and undo.
    @Test func tellsWhenAnEditLands() {
        let h = Harness()
        var landed = 0
        h.history.changeLanded = { landed += 1 }
        h.edit { $0.name = "A" }
        #expect(landed == 1)

        h.history.beginGesture(quietly: true)
        h.edit(after: 5) { $0.name = "B" }
        h.edit(after: 5) { $0.name = "C" }
        #expect(landed == 1)
        h.history.endGesture(h.project)
        #expect(landed == 2)

        h.undo()
        #expect(landed == 3)
    }

    @Test func stepsAreNamedForTheEditMenu() {
        let h = Harness()
        h.edit { $0.name = "Renamed" }
        #expect(h.undoManager.undoActionName == "Rename Project to \u{201C}Renamed\u{201D}")
        h.undo()
        #expect(h.undoManager.redoActionName == "Rename Project to \u{201C}Renamed\u{201D}")
    }

    @Test func quickEditsOfDifferentKindsStaySeparate() {
        let h = Harness()
        h.edit { $0.name = "Renamed" }
        h.edit(after: 0.1) { $0.clips.append(MediaClip(
            name: "Clip", kind: .video, url: nil,
            duration: .init(seconds: 5, preferredTimescale: 600),
            frameRate: 24, colorSpace: .rec709, codecName: "Stub"
        )) }
        h.undo()
        #expect(h.project.clips.isEmpty)
        #expect(h.project.name == "Renamed")
    }

    @Test func undoingTimelineEditsRestoresClips() {
        let h = Harness()
        let media = MediaClip(
            name: "Clip", kind: .video, url: nil,
            duration: .init(seconds: 5, preferredTimescale: 600),
            frameRate: 24, colorSpace: .rec709, codecName: "Stub"
        )
        h.edit { _ = $0.importClip(media, intoTimeline: $0.rootTimelineID) }
        #expect(h.project.timelines[0].layers.count == 1)

        h.undo()
        #expect(h.project.timelines[0].layers.isEmpty)
        #expect(h.project.clips.isEmpty)

        h.redo()
        #expect(h.project.timelines[0].layers.count == 1)
        #expect(h.project.clips.count == 1)
    }
}

/// A designer's Done records what was edited elsewhere while it was open
/// and its own changes as two steps, undone one at a time, though the
/// window's undo manager groups what one event registers
/// (code-review-notes.md, F144). These use an undo manager grouping by
/// event, as the window's does, and let the run loop end each event.
@MainActor
@Suite struct DesignerDoneHistoryTests {
    /// A project of two shapes, the designer's clip and another.
    private struct Clips {
        let timelineID: UUID
        let designed: UUID
        let other: UUID
    }

    private func fixture() throws -> (Harness, Clips) {
        let h = Harness()
        var designed: UUID?, other: UUID?
        h.edit {
            designed = $0.addShapeLayer(.rectangle, to: $0.rootTimelineID)?.clipID
            other = $0.addShapeLayer(.ellipse, to: $0.rootTimelineID)?.clipID
        }
        return (h, Clips(timelineID: h.project.rootTimelineID, designed: try #require(designed), other: try #require(other)))
    }

    private func begin(_ hold: ProjectHistory.DesignerHold, in h: Harness) {
        switch hold {
        case .gesture: h.history.beginGesture(quietly: true)
        case .session: h.history.beginSession { _, _ in }
        }
    }

    /// `project` with the designer's clip as it was in `opened`.
    private func elsewhere(_ project: EditingProject, opened: EditingProject, clips: Clips) throws -> EditingProject {
        let clip = try #require(opened.clipAndLayer(clips.designed, in: clips.timelineID)?.clip)
        var project = project
        project.editClip(clips.designed, in: clips.timelineID) { $0 = clip }
        return project
    }

    @Test(arguments: [ProjectHistory.DesignerHold.gesture, .session])
    func doneIsUndoneApartFromAnEditElsewhere(hold: ProjectHistory.DesignerHold) throws {
        let (h, clips) = try fixture()
        let opened = h.project
        begin(hold, in: h)
        h.edit(after: 0.1) { $0.editClip(clips.designed, in: clips.timelineID) { $0.volume = AnimatedValue(-6.0) } }
        h.edit(after: 0.1) { $0.editClip(clips.other, in: clips.timelineID) { $0.volume = AnimatedValue(-12.0) } }
        let edited = h.project
        let editedElsewhere = try elsewhere(edited, opened: opened, clips: clips)

        try h.endDesigner(hold, elsewhere: editedElsewhere, name: "Designer")
        #expect(h.undoManager.groupingLevel == 0)
        #expect(!h.history.isInGesture && !h.history.isInSession)
        #expect(h.undoManager.undoActionName == "Designer")

        h.undo()
        #expect(h.project == editedElsewhere)
        #expect(h.undoManager.canUndo)
        h.undo()
        #expect(h.project == opened)
        h.redo()
        #expect(h.project == editedElsewhere)
        h.redo()
        #expect(h.project == edited)
    }

    /// With the designer's change alone, or the edit elsewhere alone,
    /// Done records one step; with neither, none.
    @Test(arguments: [ProjectHistory.DesignerHold.gesture, .session])
    func doneRecordsOnlyWhatChanged(hold: ProjectHistory.DesignerHold) throws {
        for (designs, editsElsewhere) in [(true, false), (false, true), (false, false)] {
            let (h, clips) = try fixture()
            h.undoManager.removeAllActions()
            let opened = h.project
            begin(hold, in: h)
            if designs { h.edit { $0.editClip(clips.designed, in: clips.timelineID) { $0.volume = AnimatedValue(-6.0) } } }
            if editsElsewhere { h.edit { $0.editClip(clips.other, in: clips.timelineID) { $0.volume = AnimatedValue(-12.0) } } }
            try h.endDesigner(hold, elsewhere: try elsewhere(h.project, opened: opened, clips: clips))
            #expect(h.undoManager.canUndo == (designs || editsElsewhere))
            h.undo()
            #expect(h.project == opened)
            #expect(!h.undoManager.canUndo)
        }
    }

    /// Cancel puts the designer's clip back first and passes the project
    /// as both: the edit elsewhere is one step, and redo brings back no
    /// designer change.
    @Test(arguments: [ProjectHistory.DesignerHold.gesture, .session])
    func cancelRecordsTheEditElsewhereAlone(hold: ProjectHistory.DesignerHold) throws {
        let (h, clips) = try fixture()
        h.undoManager.removeAllActions()
        let opened = h.project
        begin(hold, in: h)
        h.edit { $0.editClip(clips.designed, in: clips.timelineID) { $0.volume = AnimatedValue(-6.0) } }
        h.edit { $0.editClip(clips.other, in: clips.timelineID) { $0.volume = AnimatedValue(-12.0) } }
        h.project = try elsewhere(h.project, opened: opened, clips: clips)
        let cancelled = h.project
        try h.endDesigner(hold, elsewhere: cancelled)
        h.undo()
        #expect(h.project == opened)
        #expect(!h.undoManager.canUndo)
        h.redo()
        #expect(h.project == cancelled)
    }

    /// The steps Done records merge with none around them, however soon:
    /// not the edit before the designer opened, nor the same edit made
    /// again just after it closed.
    @Test(arguments: [ProjectHistory.DesignerHold.gesture, .session])
    func doneMergesWithNothingAroundIt(hold: ProjectHistory.DesignerHold) throws {
        let (h, clips) = try fixture()
        h.edit { $0.editClip(clips.other, in: clips.timelineID) { $0.volume = AnimatedValue(-3.0) } }
        let beforeOpening = h.project
        begin(hold, in: h)
        h.edit(after: 0.1) { $0.editClip(clips.designed, in: clips.timelineID) { $0.volume = AnimatedValue(-6.0) } }
        h.edit(after: 0.1) { $0.editClip(clips.other, in: clips.timelineID) { $0.volume = AnimatedValue(-12.0) } }
        let designed = h.project
        try h.endDesigner(hold, elsewhere: try elsewhere(designed, opened: beforeOpening, clips: clips))
        h.edit(after: 0.1) { $0.editClip(clips.designed, in: clips.timelineID) { $0.volume = AnimatedValue(-9.0) } }

        h.undo()
        #expect(h.project == designed)
        h.undo()
        #expect(h.project == (try elsewhere(designed, opened: beforeOpening, clips: clips)))
        h.undo()
        #expect(h.project == beforeOpening)
    }

    /// Done inside an undo group someone else opened in the event can't
    /// make steps of its own: it throws, and nothing has changed, so the
    /// designer stays open.
    @Test(arguments: [ProjectHistory.DesignerHold.gesture, .session])
    func doneInsideAnotherGroupIsRefusedWithNothingChanged(hold: ProjectHistory.DesignerHold) throws {
        let (h, clips) = try fixture()
        h.undoManager.removeAllActions()
        let opened = h.project
        begin(hold, in: h)
        h.edit { $0.editClip(clips.designed, in: clips.timelineID) { $0.volume = AnimatedValue(-6.0) } }
        h.edit { $0.editClip(clips.other, in: clips.timelineID) { $0.volume = AnimatedValue(-12.0) } }
        // Grouping by event, a group begun opens the event's around it.
        h.undoManager.beginUndoGrouping()
        let level = h.undoManager.groupingLevel
        #expect(level > 1)
        let edited = h.project
        let editedElsewhere = try elsewhere(edited, opened: opened, clips: clips)
        #expect(throws: ProjectHistory.DesignerEndError.insideUndoGroup(level: level)) {
            try h.history.endDesigner(hold, elsewhere: editedElsewhere, designed: edited)
        }
        #expect(h.history.isInGesture == (hold == .gesture))
        #expect(h.history.isInSession == (hold == .session))
        #expect(h.history.baseline == opened)
        h.undoManager.endUndoGrouping()
        h.closeEventGroup()

        // Pressed again outside it, Done records its two steps.
        h.undoManager.removeAllActions()
        try h.endDesigner(hold, elsewhere: editedElsewhere)
        h.undo()
        #expect(h.project == editedElsewhere)
        h.undo()
        #expect(h.project == opened)
    }

    /// Done and the rest again and again, each event's group closing.
    @Test func repeatedDesignersLeaveNoGroupOpen() throws {
        let (h, clips) = try fixture()
        h.undoManager.removeAllActions()
        for round in 1...4 {
            let opened = h.project
            let hold: ProjectHistory.DesignerHold = round.isMultiple(of: 2) ? .gesture : .session
            begin(hold, in: h)
            h.edit { $0.editClip(clips.designed, in: clips.timelineID) { $0.volume = AnimatedValue(Double(-round)) } }
            h.edit { $0.editClip(clips.other, in: clips.timelineID) { $0.volume = AnimatedValue(Double(-10 * round)) } }
            try h.endDesigner(hold, elsewhere: try elsewhere(h.project, opened: opened, clips: clips))
            #expect(h.undoManager.groupingLevel == 0)
        }
        var undos = 0
        while h.undoManager.canUndo {
            h.undo()
            undos += 1
        }
        #expect(undos == 8)
    }
}

/// A designer open over the Pattern Designer, on the pattern's art: a
/// session over a session.
@MainActor
@Suite struct NestedSessionTests {
    private func fixture() throws -> (h: Harness, main: UUID, clip: UUID) {
        let h = Harness()
        let main = h.project.rootTimelineID
        var clip: UUID?
        h.edit { clip = $0.addShapeLayer(.rectangle, to: main)?.clipID }
        h.undoManager.removeAllActions()
        return (h, main, try #require(clip))
    }

    /// The designer's changes are its own steps, then one of the pattern's,
    /// under its name, then part of the one the pattern is.
    @Test func theInnerOneEndsAsOneStepOfTheOuter() throws {
        let (h, main, clip) = try fixture()
        let opened = h.project
        var outer: [String] = [], inner = 0
        h.history.beginSession(hosting: main) { _, step in outer.append(step?.name ?? "") }
        #expect(h.history.hostsDesigners(on: main))
        #expect(!h.history.hostsDesigners(on: UUID()) && !h.history.hostsDesigners(on: nil))
        h.history.beginSession { _, _ in inner += 1 }
        // Nothing opens over the second.
        #expect(!h.history.hostsDesigners(on: main))
        h.edit { $0.editClip(clip, in: main) { $0.volume = AnimatedValue(-6.0) } }
        h.edit { $0.editClip(clip, in: main) { $0.volume = AnimatedValue(-12.0) } }
        #expect(inner == 2 && outer.isEmpty)
        try h.endDesigner(.session, elsewhere: opened, name: "Shape Designer")
        #expect(outer == ["Shape Designer"])
        #expect(h.history.isInSession && h.history.hostsDesigners(on: main) && !h.undoManager.canUndo)
        let edited = h.project
        try h.endDesigner(.session, elsewhere: opened, name: "Pattern Designer")
        #expect(!h.history.isInSession && h.undoManager.undoActionName == "Pattern Designer")
        h.undo()
        #expect(h.project == opened && !h.undoManager.canUndo)
        h.redo()
        #expect(h.project == edited)
    }

    /// A drag or a color whose end is never heard, as its designer closes,
    /// is over with the designer, and later edits are steps again.
    @Test func aGestureLeftHeldEndsWithItsDesigner() throws {
        let (h, main, clip) = try fixture()
        let opened = h.project
        h.history.beginSession { _, _ in }
        h.history.beginGesture()
        h.edit { $0.editClip(clip, in: main) { $0.volume = AnimatedValue(-6.0) } }
        var settled = false
        h.history.willSettle = { settled = true }
        h.history.settleGesture()
        #expect(settled && !h.history.isInGesture)
        h.history.beginGesture()
        try h.endDesigner(.session, elsewhere: opened)
        #expect(!h.history.isInGesture && !h.history.isInSession && !h.history.isHoldingChanges)
        h.edit { $0.editClip(clip, in: main) { $0.volume = AnimatedValue(-3.0) } }
        h.undo()
        h.undo()
        #expect(h.project == opened)
    }
}
