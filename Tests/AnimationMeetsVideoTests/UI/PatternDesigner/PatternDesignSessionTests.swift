import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The Pattern Designer's session (docs/pattern-designer.md, "Undo, Done and
/// Cancel"), without its window: the controller over a project's state and
/// history, told of each change as the editor's window tells it.
@MainActor
struct PatternDesignSessionTests {
    @MainActor
    private final class Editor {
        let state: ProjectState
        let history: ProjectHistory
        let undo = UndoManager()
        let window = UUID(), other = UUID()
        let design = PatternDesignController()
        var shown: UUID
        let original: EditingProject

        init(_ project: EditingProject) {
            state = ProjectState(project)
            original = project
            history = ProjectHistory(project: project)
            shown = project.rootTimelineID
            history.undoManager = undo
            history.current = { [state] in state.value }
            history.restore = { [state] project in state.writeRestored { state.value = project } }
            state.onRefused = { _ in }
            design.connect(PatternDesignController.Editor(
                project: LiveProject(read: { [state] in state.value }, write: { [state, window] in state[from: window] = $0 }),
                projectState: state, windowID: window, history: history,
                shownTimeline: { [unowned self] in shown }, show: { [unowned self] in shown = $0 }, stopPlaying: {}
            ))
        }

        /// An edit, then what the window does as it redraws.
        func edit(from window: UUID? = nil, _ change: (inout EditingProject) -> Void) {
            change(&state[from: window ?? self.window])
            redraw()
        }

        func redraw() {
            history.projectDidChange(state.value)
            design.update(project: state.value)
        }
    }

    private func editor() -> (Editor, UUID) {
        let (project, pattern) = PatternSetupTests.project()
        return (Editor(project), pattern)
    }

    private func setWidth(_ width: Double, of pattern: UUID) -> (inout EditingProject) -> Void {
        { $0.editPattern(pattern) { PatternSetupTests.set(.cellSize, [width, 80], in: &$0.cell) } }
    }

    private func width(_ editor: Editor, _ pattern: UUID) -> Double? {
        editor.state.value.timeline(id: pattern)?.pattern?.cell.control(.cellSize)?.number.value(at: .zero).values.first
    }

    @Test func doneIsOneStepAndCancelNone() throws {
        let (editor, pattern) = editor()
        editor.design.open(pattern)
        #expect(editor.shown == pattern && editor.design.mode == .designingPattern(pattern))
        #expect(!editor.design.isChanged)
        editor.edit(setWidth(100, of: pattern))
        editor.edit { $0.renameTimeline(pattern, to: "Scales") }
        #expect(editor.design.isChanged && !editor.undo.canUndo)
        #expect(editor.design.card?.title == "Pattern Designer: Scales")
        editor.design.done()
        editor.redraw()
        #expect(editor.shown == editor.original.rootTimelineID && editor.design.mode == .editing && editor.design.card == nil)
        #expect(editor.undo.undoActionName == "Edit Pattern")
        #expect(width(editor, pattern) == 100)
        editor.undo.undo()
        #expect(editor.state.value == editor.original)

        editor.design.open(pattern)
        editor.edit(setWidth(100, of: pattern))
        let session = try #require(editor.design.session)
        #expect(session.withoutChanges(editor.state.value) == editor.original)
        // Nothing left to ask about.
        session.undo()
        editor.redraw()
        editor.design.cancel()
        editor.redraw()
        #expect(!editor.design.isActive && editor.state.value == editor.original)
    }

    @Test func itsUndoIsItsOwn() throws {
        let (editor, pattern) = editor()
        editor.edit { $0.name = "Before" }
        editor.design.open(pattern)
        let session = try #require(editor.design.session)
        #expect(!session.canUndo)
        let first = width(editor, pattern)
        editor.edit(setWidth(100, of: pattern))
        editor.edit { $0.renameTimeline(pattern, to: "Scales") }
        session.undo()
        editor.redraw()
        #expect(editor.state.value.timeline(id: pattern)?.name == "Pattern" && width(editor, pattern) == 100)
        session.undo()
        editor.redraw()
        #expect(width(editor, pattern) == first && !session.canUndo && !editor.design.isChanged)
        session.redo()
        editor.redraw()
        #expect(width(editor, pattern) == 100 && session.canRedo)
        // The editor's own steps wait.
        #expect(editor.state.value.name == "Before")
    }

    @Test func aNewOneIsKeptOrLeavesNothing() {
        let (editor, _) = editor()
        editor.design.makeNew(like: editor.original.rootTimelineID)
        editor.redraw()
        #expect(editor.state.value.timelines.count == editor.original.timelines.count + 1)
        #expect(editor.state.value.timeline(id: editor.shown)?.layers.map(\.cellReach) == [.overhangs, .cutToCell])
        #expect(editor.design.session?.canUndo == false)
        editor.design.cancel()
        editor.redraw()
        #expect(editor.state.value == editor.original && !editor.undo.canUndo)

        editor.design.makeNew(like: editor.original.rootTimelineID)
        editor.redraw()
        editor.design.done()
        editor.redraw()
        #expect(editor.undo.undoActionName == "New Pattern")
        editor.undo.undo()
        #expect(editor.state.value == editor.original)
    }

    /// A file imported and an edit in another window are a step before the
    /// pattern's, and outlast Cancel.
    @Test func whatHappensElsewhereIsAStepBefore() {
        for keeps in [true, false] {
            let (editor, pattern) = editor()
            let media = MediaClip(name: "Reel", kind: .video, url: URL(filePath: "/tmp/reel.mov"), duration: CMTime(value: 5, timescale: 1), frameRate: 24, colorSpace: .rec709, codecName: "avc1", hasAudio: true)
            editor.design.open(pattern)
            editor.edit { $0.clips.append(media) }
            #expect(editor.design.session?.canUndo == false)
            editor.edit(setWidth(100, of: pattern))
            editor.edit(from: editor.other) { $0.name = "Theirs" }
            editor.edit(from: editor.other, setWidth(7, of: pattern))
            #expect(width(editor, pattern) == 100)
            if keeps {
                editor.design.done()
            } else {
                editor.design.session?.undo()
                editor.redraw()
                editor.design.cancel()
            }
            editor.redraw()
            #expect(editor.state.value.clips.count == 1 && editor.state.value.name == "Theirs")
            #expect(editor.undo.canUndo)
            if !keeps { #expect(editor.state.value.timeline(id: pattern) == editor.original.timeline(id: pattern)) }
        }
    }

    /// Clips put in it stay deletable by nobody until it closes, taken out of
    /// it or not: undo may put them back.
    @Test func whatAStepHoldsIsKept() {
        let (editor, pattern) = editor()
        let media = MediaClip(name: "Reel", kind: .video, url: URL(filePath: "/tmp/reel.mov"), duration: CMTime(value: 5, timescale: 1), frameRate: 24, colorSpace: .rec709, codecName: "avc1", hasAudio: true)
        editor.edit { $0.clips.append(media) }
        editor.design.open(pattern)
        editor.edit { _ = $0.addPieces([MediaPiece(assetID: media.id, start: .zero, end: media.duration)], intoTimeline: pattern) }
        #expect(editor.state.value.timeline(id: pattern)?.itemsUsed == [media.id])
        editor.design.session?.undo()
        editor.redraw()
        editor.edit { $0.clips = [] }
        #expect(editor.state.value.clips.count == 1)
        editor.design.session?.redo()
        editor.redraw()
        #expect(editor.state.value.timeline(id: pattern)?.itemsUsed == [media.id])
        editor.design.done()
    }

    @Test func oneFromClipsIsAStepOfItsOwn() {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let star = project.addShapeLayer(.star, to: main)!.clipID
        let editor = Editor(project)
        editor.design.makeNew(from: [star], in: main, hidingOriginals: true)
        editor.redraw()
        #expect(editor.undo.undoActionName == "New Pattern from Clips")
        let made = editor.shown
        #expect(editor.state.value.timeline(id: made)?.isPattern == true)
        editor.design.cancel()
        editor.redraw()
        #expect(editor.shown == main && editor.state.value.timeline(id: made) != nil)
        #expect(editor.state.value.clipAndLayer(star, in: main)?.clip.enabled == false)
        editor.undo.undo()
        #expect(editor.state.value == project)
    }

    @Test func theWindowStaysOnIt() {
        let (editor, pattern) = editor()
        #expect(editor.design.allowsShowing(editor.original.rootTimelineID))
        editor.design.open(pattern)
        #expect(!editor.design.allowsShowing(editor.original.rootTimelineID) && editor.design.allowsShowing(pattern))
        // Nor does another designer open meanwhile.
        #expect(editor.history.refusesDesigner)
        // Gone from the project, as with one read again from the disk.
        editor.state.writeRestored {}
        editor.state.unlock(UUID())
        editor.design.update(project: .empty)
        #expect(!editor.design.isActive && !editor.history.isInSession)
    }

    @Test func theViewsAreTheSamePictureEachTime() {
        let (editor, pattern) = editor()
        #expect(editor.design.showing(of: pattern) == nil)
        editor.design.open(pattern)
        #expect(editor.design.showing(of: pattern)?.view == .neighbors)
        let project = editor.state.value
        let viewed = project.viewingPattern(pattern, as: editor.design.showing(of: pattern)!)
        #expect(viewed == project.viewingPattern(pattern, as: editor.design.showing(of: pattern)!))
        #expect(viewed.timeline(id: pattern)?.isPattern == false && viewed.timeline(id: pattern)?.duration == project.timeline(id: pattern)?.duration)
        editor.design.view = .art
        #expect(editor.design.showing(of: pattern) == nil)
        editor.design.done()
    }
}
