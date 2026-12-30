import AVFoundation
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

    /// A loop region drawn between two edits is a step between them, and one
    /// of the editor's once the designer has closed.
    @Test func aLoopRegionIsAStepOfItsOwn() throws {
        let (editor, pattern) = editor()
        let loop = PlaybackLoop(player: AVPlayer()), duration = CMTime(value: 10, timescale: 1)
        loop.shared = editor.state.loopRegions
        loop.show(nil, duration: duration, frameDuration: CMTime(value: 1, timescale: 24), timelineID: pattern)
        // As the editor's window gives them, the designer's first.
        loop.undoPlaces = { [design = editor.design, undo = editor.undo] in
            (design.session.map { [LoopUndo(manager: $0.draftUndo.manager, stepAdded: $0.draftUndo.stepAdded)] } ?? []) + [LoopUndo(manager: undo)]
        }
        editor.design.open(pattern)
        let session = try #require(editor.design.session)
        editor.edit(setWidth(100, of: pattern))
        let region = LoopRegion(start: CMTime(value: 1, timescale: 1), end: CMTime(value: 3, timescale: 1))
        loop.draw(region)
        // The same edit again soon after would join the first.
        editor.edit(setWidth(120, of: pattern))
        session.undo()
        editor.redraw()
        #expect(width(editor, pattern) == 100 && loop.region == region)
        session.undo()
        editor.redraw()
        #expect(width(editor, pattern) == 100 && loop.region == nil)
        session.redo()
        editor.redraw()
        #expect(loop.region == region && !editor.undo.canUndo)

        editor.design.done()
        editor.redraw()
        loop.undoPlacesChanged()
        #expect(loop.region == region && editor.undo.undoActionName == "Set Loop Region")
        // Apart from what was done to the pattern, though both were put on
        // the editor's stack in one event.
        editor.undo.undo()
        #expect(loop.region == nil && width(editor, pattern) == 100)
        #expect(editor.undo.undoActionName == "Edit Pattern")
        editor.undo.undo()
        #expect(editor.state.value == editor.original)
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
        #expect(editor.design.toReveal == nil)
        let made = editor.shown
        editor.design.done()
        editor.redraw()
        // The window is back at a timeline without it: the browser shows it.
        #expect(editor.state.value.timeline(id: made) != nil && editor.design.toReveal == made)
        #expect(editor.undo.undoActionName == "New Pattern")
        editor.undo.undo()
        #expect(editor.state.value == editor.original)
    }

    /// One the timeline has clips of is in sight already.
    @Test func oneInUseIsntRevealed() {
        var (project, pattern) = PatternSetupTests.project()
        _ = project.addPieces([.timeline(pattern, from: .zero, to: CMTime(value: 5, timescale: 1))], intoTimeline: project.rootTimelineID)
        let editor = Editor(project)
        editor.design.open(pattern)
        editor.edit(setWidth(100, of: pattern))
        editor.design.done()
        #expect(editor.design.toReveal == nil && width(editor, pattern) == 100)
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

    @Test func oneFromClipsIsAStepOfItsOwn() async {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let star = project.addShapeLayer(.star, to: main)!.clipID
        let editor = Editor(project)
        editor.design.makeNew(from: [star], in: main, hidingOriginals: true)
        await editor.design.fitting?.value
        editor.redraw()
        #expect(editor.undo.undoActionName == "New Pattern from Clips")
        let made = editor.shown
        #expect(editor.state.value.timeline(id: made)?.isPattern == true)
        // Its cell is the star's box.
        let box = TransformHandles.shapesRect(editor.state.value.clipAndLayer(star, in: main)!.clip.effects, at: .zero, center: .zero)
        let cell = editor.state.value.timeline(id: made)?.pattern?.resolved(at: .zero).cell
        #expect(abs((cell?.width ?? 0) - Double(box?.width ?? -1)) < 0.2 && abs((cell?.height ?? 0) - Double(box?.height ?? -1)) < 0.2)
        editor.design.cancel()
        editor.redraw()
        #expect(editor.shown == main && editor.state.value.timeline(id: made) != nil)
        #expect(editor.state.value.clipAndLayer(star, in: main)?.clip.enabled == false)
        editor.undo.undo()
        #expect(editor.state.value == project)
    }

    /// Fit Cell to Art and Check from the strip, on one with art.
    @Test func fittingAndChecking() async throws {
        let (project, pattern) = PatternMeasuringTests.project([[PatternFixture.solid(CGSize(width: 98, height: 60), at: CGPoint(x: 20, y: 0))]])
        let editor = Editor(project)
        editor.edit(setWidth(100, of: pattern))
        editor.edit { $0.editPattern(pattern) { $0.cell.setNumbers(.cellSize, [100, 60], at: .zero) } }
        editor.design.open(pattern)
        var seeks: [CMTime] = []
        func check() async {
            editor.design.check(from: .zero) { seeks.append($0) }
            await editor.design.checker.work?.value
        }
        await check()
        let opened = try #require(editor.state.value.timeline(id: pattern))
        #expect(seeks == [.zero] && editor.design.checker.report == "1 frame with gaps")
        #expect(editor.design.checker.faults(in: opened, at: .zero)?.gaps.isEmpty == false)
        editor.design.fitCell(at: .zero)
        await editor.design.fitting?.value
        editor.redraw()
        let fitted = try #require(editor.state.value.timeline(id: pattern))
        let now = try #require(fitted.pattern?.resolved(at: .zero))
        #expect(now.cell.width == 98 && now.cell.height == 60 && now.center.x == 20)
        // What was found is of the pattern as it was.
        #expect(editor.design.checker.faults(in: fitted, at: .zero) == nil)
        await check()
        #expect(seeks.count == 1 && editor.design.checker.report == "No gaps or overlaps")
        // The tile of art that fills its cell is the cell.
        await editor.design.gauge.follow(pattern, at: .zero, in: editor.state.value, copies: nil)
        #expect(editor.design.gauge.tile.count == 1 && editor.design.gauge.isCurrent(for: fitted))
        editor.design.session?.undo()
        #expect(editor.state.value.timeline(id: pattern)?.pattern?.resolved(at: .zero).cell.width == 100)
        editor.design.done()
        #expect(editor.design.gauge.tile.isEmpty && editor.design.checker.checkup == nil)
    }

    @Test func theWindowStaysOnIt() {
        let (editor, pattern) = editor()
        #expect(editor.design.allowsShowing(editor.original.rootTimelineID))
        editor.design.open(pattern)
        #expect(!editor.design.allowsShowing(editor.original.rootTimelineID) && editor.design.allowsShowing(pattern))
        // Nor does another designer open meanwhile, but on the art.
        #expect(editor.history.refusesDesigner())
        #expect(editor.history.refusesDesigner(on: editor.original.rootTimelineID))
        #expect(!editor.history.refusesDesigner(on: pattern))
        // Gone from the project, as with one read again from the disk.
        editor.state.writeRestored {}
        editor.state.unlock(UUID())
        editor.design.update(project: .empty)
        #expect(!editor.design.isActive && !editor.history.isInSession)
    }

    /// Show Ripple is of the viewer alone, and the art's views are at rest.
    @Test func theRippleIsShownOrAtRest() throws {
        let (editor, pattern) = editor()
        editor.design.open(pattern)
        editor.edit { _ = $0.addRipple(.swell, toPattern: pattern) }
        let project = editor.state.value, ripple = try #require(project.timeline(id: pattern)?.pattern?.ripples.first)
        let timeline = try #require(project.timeline(id: pattern))
        @MainActor func shown() throws -> PatternSetup? {
            let showing = try #require(editor.design.showing(of: pattern))
            return project.viewingPattern(pattern, as: showing).timeline(id: showing.copyID)?.pattern
        }
        #expect(editor.design.view == .neighbors && editor.design.showsAtRest(timeline) && !editor.design.seesRipple)
        editor.design.seesRipple = true
        #expect(editor.design.view == .pattern && !editor.design.showsAtRest(timeline))
        #expect(try shown()?.ripples == [ripple])
        editor.design.openRipple = ripple.id
        #expect(timeline.pattern.flatMap(editor.design.handledRipple)?.id == ripple.id)
        editor.design.seesRipple = false
        #expect(editor.design.view == .pattern && editor.design.showsAtRest(timeline))
        #expect(try shown()?.ripples.isEmpty == true && timeline.pattern.flatMap(editor.design.handledRipple) == nil)
        #expect(editor.state.value == project)
        editor.design.view = .art
        #expect(!editor.design.showsAtRest(timeline))
        editor.design.done()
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
