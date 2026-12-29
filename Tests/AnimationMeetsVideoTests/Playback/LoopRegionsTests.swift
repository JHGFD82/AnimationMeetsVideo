import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// One loop region per timeline across the project's players
/// (docs/loop-region.md, "In every window"): a change made through one is
/// made in the others on that timeline, as if made there.
@MainActor
@Suite struct LoopRegionsTests {
    private func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }
    private let frame = CMTime(value: 1, timescale: 24)
    private let main = UUID(), other = UUID()

    /// A player's loop in `shared`, showing `timelineID`, which records its
    /// jumps and stands in a clock at `now`.
    @MainActor
    private final class Player {
        let loop = PlaybackLoop(player: AVPlayer())
        var now = CMTime.zero
        var jumps: [CMTime] = []

        init(_ shared: LoopRegions, showing timelineID: UUID, saved: LoopRegion? = nil) {
            loop.shared = shared
            loop.show(saved, duration: CMTime(value: 60, timescale: 1), frameDuration: CMTime(value: 1, timescale: 24), timelineID: timelineID)
            loop.playerTime = { [unowned self] in self.now }
            loop.jump = { [unowned self] in self.jumps.append($0) }
        }
    }

    @Test func aRegionDrawnInOneWindowIsInTheOthers() {
        let shared = LoopRegions()
        let a = Player(shared, showing: main)
        let b = Player(shared, showing: main)
        let elsewhere = Player(shared, showing: other)

        a.loop.draw(LoopRegion(start: seconds(4), end: seconds(8)))
        #expect(b.loop.region == LoopRegion(start: seconds(4), end: seconds(8)))
        #expect(elsewhere.loop.region == nil)

        b.loop.adjust(to: LoopRegion(start: seconds(5), end: seconds(8)))
        #expect(a.loop.region?.start == seconds(5))
        b.loop.toggle()
        #expect(a.loop.region?.isOn == false)
        a.loop.remove()
        #expect(b.loop.region == nil)
    }

    @Test func aPlayingWindowTurnsBackAsItsOwnChangeWould() {
        let shared = LoopRegions()
        let a = Player(shared, showing: main)
        let b = Player(shared, showing: main)
        b.loop.playingChanged(true)
        b.now = seconds(30)

        a.loop.draw(LoopRegion(start: seconds(4), end: seconds(8)))
        #expect(b.jumps == [seconds(4)])
        #expect(a.jumps.isEmpty)
        #expect(b.loop.watchedRange == CMTimeRange(start: seconds(4), end: seconds(8)))

        // Moved around where it plays: no jump there.
        b.now = seconds(6)
        a.loop.adjust(to: LoopRegion(start: seconds(5), end: seconds(9)))
        #expect(b.jumps == [seconds(4)])
    }

    @Test func aWindowOpenedLaterShowsTheSharedRegionNotItsOwn() {
        let shared = LoopRegions()
        let a = Player(shared, showing: main, saved: LoopRegion(start: seconds(1), end: seconds(3)))
        a.loop.adjust(to: LoopRegion(start: seconds(2), end: seconds(6)))
        // What this window last saved is older than what the others have.
        let b = Player(shared, showing: main, saved: LoopRegion(start: seconds(1), end: seconds(3)))
        #expect(b.loop.region == LoopRegion(start: seconds(2), end: seconds(6)))
        // A timeline no player has shown takes what was saved for it.
        let c = Player(shared, showing: other, saved: LoopRegion(start: seconds(7), end: seconds(9)))
        #expect(c.loop.region?.start == seconds(7))
    }

    /// Two views keeping "on only while its bar shows" both ask, from
    /// different players: it ends off, not toggled back on.
    @Test func setOnFromTwoWindowsIsOnce() {
        let shared = LoopRegions()
        let a = Player(shared, showing: main)
        let b = Player(shared, showing: main)
        a.loop.draw(LoopRegion(start: seconds(4), end: seconds(8)))
        a.loop.setOn(false)
        b.loop.setOn(false)
        #expect(a.loop.region?.isOn == false && b.loop.region?.isOn == false)
    }

    @Test func aPlayerGoneIsLetGo() {
        let shared = LoopRegions()
        let a = Player(shared, showing: main)
        do {
            let b = Player(shared, showing: main)
            _ = b
        }
        a.loop.draw(LoopRegion(start: seconds(4), end: seconds(8)))
        #expect(shared.region(of: main) == LoopRegion(start: seconds(4), end: seconds(8)))
    }

    // MARK: Undo

    /// An undo stack that makes a step of each registration.
    private func stack() -> UndoManager {
        let undo = UndoManager()
        undo.groupsByEvent = false
        return undo
    }

    @Test func drawingMovingAndDeletingAreUndoneInEveryWindow() {
        let shared = LoopRegions(), undo = stack()
        let a = Player(shared, showing: main), b = Player(shared, showing: main)
        var steps = 0
        a.loop.undoPlaces = { [LoopUndo(manager: undo, stepAdded: { steps += 1 })] }

        a.loop.draw(LoopRegion(start: seconds(4), end: seconds(8)))
        #expect(undo.undoActionName == "Set Loop Region")
        a.loop.adjust(to: LoopRegion(start: seconds(5), end: seconds(8)))
        a.loop.remove()
        #expect(steps == 3 && b.loop.region == nil)

        undo.undo()
        #expect(a.loop.region == LoopRegion(start: seconds(5), end: seconds(8)) && b.loop.region == a.loop.region)
        undo.undo()
        #expect(b.loop.region?.start == seconds(4))
        undo.undo()
        #expect(a.loop.region == nil && b.loop.region == nil && !undo.canUndo)
        undo.redo()
        undo.redo()
        #expect(b.loop.region == LoopRegion(start: seconds(5), end: seconds(8)))
        undo.redo()
        #expect(a.loop.region == nil && !undo.canRedo)
    }

    /// Turning it on or off and its color aren't steps, and stay through an
    /// undo; but drawn over a region that was off, undone it is off again.
    @Test func onOffAndColorAreNoSteps() {
        let shared = LoopRegions(), undo = stack()
        let a = Player(shared, showing: main)
        a.loop.undoPlaces = { [LoopUndo(manager: undo)] }
        a.loop.draw(LoopRegion(start: seconds(4), end: seconds(8)))
        a.loop.adjust(to: LoopRegion(start: seconds(5), end: seconds(8)))
        a.loop.toggle()
        a.loop.setColor(BarColor(0x112233))
        undo.undo()
        #expect(a.loop.region?.start == seconds(4))
        #expect(a.loop.region?.isOn == false && a.loop.region?.color == BarColor(0x112233))

        a.loop.draw(LoopRegion(start: seconds(10), end: seconds(12)))
        #expect(a.loop.isOn)
        undo.undo()
        #expect(a.loop.region?.start == seconds(4) && a.loop.isOn == false)
    }

    @Test func undoneWhilePlayingItGoesBackInside() {
        let shared = LoopRegions(), undo = stack()
        let a = Player(shared, showing: main)
        a.loop.undoPlaces = { [LoopUndo(manager: undo)] }
        a.loop.draw(LoopRegion(start: seconds(4), end: seconds(8)))
        a.loop.playingChanged(true)
        a.now = seconds(10)
        a.loop.adjust(to: LoopRegion(start: seconds(9), end: seconds(12)))
        #expect(a.jumps.isEmpty)
        undo.undo()
        #expect(a.jumps == [seconds(4)])
    }

    /// In a designer the steps are the designer's; once it closes, what it
    /// changed is one step of the editor's.
    @Test func aDesignersStepsBecomeOneAsItCloses() {
        let shared = LoopRegions(), editor = stack(), draft = stack()
        let a = Player(shared, showing: main)
        var isOpen = true
        a.loop.undoPlaces = { (isOpen ? [LoopUndo(manager: draft)] : []) + [LoopUndo(manager: editor)] }
        a.loop.draw(LoopRegion(start: seconds(4), end: seconds(8)))
        a.loop.adjust(to: LoopRegion(start: seconds(5), end: seconds(8)))
        a.loop.undoPlacesChanged()
        #expect(draft.canUndo && !editor.canUndo)
        draft.undo()
        #expect(a.loop.region?.start == seconds(4))

        isOpen = false
        a.loop.undoPlacesChanged()
        #expect(editor.canUndo)
        editor.undo()
        #expect(a.loop.region == nil && !editor.canUndo)

        // Put back before it closed, there is nothing to undo.
        isOpen = true
        a.loop.draw(LoopRegion(start: seconds(4), end: seconds(8)))
        a.loop.remove()
        editor.removeAllActions()
        isOpen = false
        a.loop.undoPlacesChanged()
        #expect(!editor.canUndo)
    }
}
