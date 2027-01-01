import AppKit
import CoreMedia
import Foundation
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

@Suite struct ClipsTabInteractionTests {
    private typealias F = ClipsTabFixtures

    private let video = ClipsTabFixtures.clip("Video", seconds: 20, frameRate: 24)
    private let song = ClipsTabFixtures.clip("Song", .audio, seconds: 30, frameRate: 0)

    /// The video as two scenes, 0–10 s and 10–20 s, then the song.
    private var snapshot: ClipsTabModel.Snapshot {
        F.snapshot([video, song], found: [video.id: F.coverage(cuts: [0, 10], end: 20)])
    }

    private func entry(_ index: Int) -> BrowserEntry { snapshot.entries[index] }

    // MARK: - Keys

    @Test func returnWithNothingPickedIsLeftAlone() {
        var interaction = ClipsTabInteraction()
        let outcome = interaction.handleKey(.return, modifiers: [], snapshot: snapshot, skim: .none)
        #expect(outcome == .unhandled)
    }

    @Test func returnRenamesTheOneClipPickedAndAddsNothing() {
        var interaction = ClipsTabInteraction()
        interaction.picked.click(.asset(song.id))
        let outcome = interaction.handleKey(.return, modifiers: [], snapshot: snapshot, skim: .none)
        #expect(outcome == .handled([.endSkim, .rename(song.id)]))
    }

    @Test func returnLeavesScenesAndSeveralClipsAlone() {
        var interaction = ClipsTabInteraction()
        interaction.picked.click(entry(0).id)
        #expect(interaction.handleKey(.return, modifiers: [], snapshot: snapshot, skim: .none) == .unhandled)
        interaction.picked.click(.asset(song.id))
        interaction.picked.commandClick(entry(0).id)
        #expect(interaction.handleKey(.return, modifiers: [], snapshot: snapshot, skim: .none) == .unhandled)
    }

    /// A double-click on a clip opens it; with Command or Shift it goes on
    /// picking.
    @Test func aDoubleClickOpensTheClip() {
        var interaction = ClipsTabInteraction()
        let scene = entry(1)
        let layout = FilmstripLayout(duration: scene.seconds, interval: .all, cellSize: CGSize(width: 80, height: 45), width: 300)
        let point = CGPoint(x: 20, y: 20)
        func press(_ flags: NSEvent.ModifierFlags, _ count: Int) -> ClipsTabInteraction.PressEffect {
            interaction.pressed(.click(point, flags, clickCount: count), entry: scene, layout: layout, snapshot: snapshot, skimming: true)
        }
        #expect(press([], 1) == .none)
        #expect(press([], 2) == .open(scene))
        #expect(interaction.picked.items == [scene.id])
        #expect(press(.shift, 2) == .none)
    }

    @Test func eAddsWhatIsPicked() {
        var interaction = ClipsTabInteraction()
        interaction.picked.click(.asset(song.id))
        let outcome = interaction.handleKey("e", modifiers: [], snapshot: snapshot, skim: .none)
        #expect(outcome == .handled([.addToTimeline([entry(2).piece()], from: .asset(song.id))]))
        // Shift-E is the timeline's (the effects panel).
        #expect(interaction.handleKey("e", modifiers: .shift, snapshot: snapshot, skim: .none) == .unhandled)
    }

    @Test func deleteWithOptionIsLeftAloneButCommandDeleteRemoves() {
        var interaction = ClipsTabInteraction()
        interaction.picked.click(.asset(song.id))
        let withOption = interaction.handleKey(.delete, modifiers: .option, snapshot: snapshot, skim: .none)
        #expect(withOption == .unhandled)
        let withCommand = interaction.handleKey(.delete, modifiers: .command, snapshot: snapshot, skim: .none)
        #expect(withCommand == .handled([.removeSelection]))
        let forward = interaction.handleKey(.deleteForward, modifiers: [], snapshot: snapshot, skim: .none)
        #expect(forward == .handled([.removeSelection]))
    }

    @Test func optionLeftOnAClipNotSkimmedStartsAtItsRangeThenSteps() {
        var interaction = ClipsTabInteraction()
        let scene = entry(1)
        interaction.picked.setRange(of: scene.id, from: 2, to: 4, duration: scene.seconds)
        let outcome = interaction.handleKey(.leftArrow, modifiers: .option, snapshot: snapshot, skim: .none)
        #expect(outcome == .handled([.skim(scene, at: 2), .step(frames: -1)]))
    }

    @Test func optionShiftRightOnAClipSkimmedStepsTenFrames() {
        var interaction = ClipsTabInteraction()
        let scene = entry(0)
        interaction.picked.click(scene.id)
        let skim = ClipsTabInteraction.Skim(item: scene.id, seconds: 3, isActive: true)
        let outcome = interaction.handleKey(.rightArrow, modifiers: [.option, .shift], snapshot: snapshot, skim: skim)
        #expect(outcome == .handled([.step(frames: 10)]))
        let withoutOption = interaction.handleKey(.rightArrow, modifiers: [], snapshot: snapshot, skim: skim)
        #expect(withoutOption == .unhandled)
    }

    @Test func iSetsTheRangeStartWhereSkimmedButNotWithShift() {
        var interaction = ClipsTabInteraction()
        let scene = entry(1)
        let skim = ClipsTabInteraction.Skim(item: scene.id, seconds: 4, isActive: true)
        let withShift = interaction.handleKey("i", modifiers: .shift, snapshot: snapshot, skim: skim)
        #expect(withShift == .unhandled)
        #expect(interaction.picked.range == nil)
        let plain = interaction.handleKey("i", modifiers: [], snapshot: snapshot, skim: skim)
        #expect(plain == .handled([]))
        #expect(interaction.picked.range == .init(item: scene.id, start: 4, end: 10))
        #expect(interaction.cursor == scene.id)
        let unskimmed = interaction.handleKey("o", modifiers: [], snapshot: snapshot, skim: .none)
        #expect(unskimmed == .unhandled)
    }

    @Test func iWithCapsLockOnStillSetsTheRangeStart() {
        var interaction = ClipsTabInteraction()
        let scene = entry(1)
        let skim = ClipsTabInteraction.Skim(item: scene.id, seconds: 4, isActive: true)
        let outcome = interaction.handleKey("i", modifiers: .capsLock, snapshot: snapshot, skim: skim)
        #expect(outcome == .handled([]))
    }

    @Test func escapeStopsSkimmingOnlyWhileSkimming() {
        var interaction = ClipsTabInteraction()
        let idle = interaction.handleKey(.escape, modifiers: [], snapshot: snapshot, skim: .none)
        #expect(idle == .unhandled)
        let skim = ClipsTabInteraction.Skim(item: nil, seconds: 0, isActive: true)
        let skimming = interaction.handleKey(.escape, modifiers: [], snapshot: snapshot, skim: skim)
        #expect(skimming == .handled([.endSkim]))
    }

    @Test func downMovesTheSelectionAndStopsSkimming() {
        var interaction = ClipsTabInteraction()
        interaction.click(entry(0).id, flags: [], snapshot: snapshot)
        let down = interaction.handleKey(.downArrow, modifiers: [], snapshot: snapshot, skim: .none)
        #expect(down == .handled([.endSkim, .show(.item(entry(1).id), goingDown: true)]))
        #expect(interaction.cursor == entry(1).id)
        #expect(interaction.picked.items == [entry(1).id])
        let shiftDown = interaction.handleKey(.downArrow, modifiers: .shift, snapshot: snapshot, skim: .none)
        #expect(shiftDown == .handled([.endSkim, .show(.item(entry(2).id), goingDown: true)]))
        #expect(interaction.picked.items == [entry(1).id, entry(2).id])
    }

    // MARK: - Presses

    private var layout: FilmstripLayout {
        FilmstripLayout(duration: 10, interval: .oneSecond, cellSize: CGSize(width: 20, height: 20), width: 400)
    }

    @Test func aPressOffTheSelectionTracksARangeAndAShortOnePicksTheClip() {
        var interaction = ClipsTabInteraction()
        let scene = entry(0)
        let tracks = interaction.pressBegan(entry: scene, layout: layout, point: CGPoint(x: 40, y: 5), flags: [], snapshot: snapshot)
        #expect(tracks)
        #expect(interaction.rangeDrag == .init(item: scene.id, anchor: 2))
        let effect = interaction.pressed(.track(CGPoint(x: 100, y: 5)), entry: scene, layout: layout, snapshot: snapshot, skimming: true)
        #expect(effect == .skim(scene, at: 5))
        #expect(interaction.picked.range == .init(item: scene.id, start: 2, end: 5))
        _ = interaction.pressed(.track(CGPoint(x: 40.2, y: 5)), entry: scene, layout: layout, snapshot: snapshot, skimming: true)
        _ = interaction.pressed(.endTrack(CGPoint(x: 40.2, y: 5)), entry: scene, layout: layout, snapshot: snapshot, skimming: true)
        #expect(interaction.rangeDrag == nil)
        #expect(interaction.picked.range == nil)
        #expect(interaction.picked.items == [scene.id])
    }

    @Test func aPressOnTheSelectionDragsAndWithCommandNeverTracks() {
        var interaction = ClipsTabInteraction()
        let scene = entry(0)
        interaction.picked.click(scene.id)
        let onSelection = interaction.pressBegan(entry: scene, layout: layout, point: CGPoint(x: 40, y: 5), flags: [], snapshot: snapshot)
        #expect(!onSelection)
        let withOption = interaction.pressBegan(entry: scene, layout: layout, point: CGPoint(x: 40, y: 5), flags: .option, snapshot: snapshot)
        #expect(withOption)
        let withCommand = interaction.pressBegan(entry: entry(1), layout: layout, point: CGPoint(x: 40, y: 5), flags: .command, snapshot: snapshot)
        #expect(!withCommand)
    }

    @Test func aClickShowsTheFrameOnlyWithoutSkimming() {
        var interaction = ClipsTabInteraction()
        let scene = entry(0)
        let click = FilmstripPress.click(CGPoint(x: 60, y: 5), [])
        let skimming = interaction.pressed(click, entry: scene, layout: layout, snapshot: snapshot, skimming: true)
        #expect(skimming == ClipsTabInteraction.PressEffect.none)
        let notSkimming = interaction.pressed(click, entry: scene, layout: layout, snapshot: snapshot, skimming: false)
        #expect(notSkimming == .skim(scene, at: 3))
        #expect(interaction.cursor == scene.id)
    }

    // MARK: - Dragging

    /// A quick Command-click that slips into a drag keeps what was picked
    /// before, adding the clip as the click would have, and carries it all.
    @Test func aCommandDragOfAClipNotSelectedAddsItAndCarriesTheSelection() {
        var interaction = ClipsTabInteraction()
        interaction.picked.click(entry(0).id)
        interaction.pickForDrag(entry: entry(2), layout: layout, at: CGPoint(x: 10, y: 5), flags: .command, snapshot: snapshot)
        #expect(interaction.picked.items == [entry(0).id, entry(2).id])
        #expect(interaction.cursor == entry(2).id)
        let pieces = interaction.draggedPieces(entry: entry(2), layout: layout, at: CGPoint(x: 10, y: 5), snapshot: snapshot)
        #expect(pieces == [entry(0).piece(), entry(2).piece()])
    }

    @Test func aShiftDragOfAClipNotSelectedExtendsTheRunToIt() {
        var interaction = ClipsTabInteraction()
        interaction.picked.click(entry(0).id)
        interaction.pickForDrag(entry: entry(2), layout: layout, at: CGPoint(x: 10, y: 5), flags: .shift, snapshot: snapshot)
        #expect(interaction.picked.ordered(in: snapshot.order) == [entry(0).id, entry(1).id, entry(2).id])
    }

    @Test func aDragFromInsideARangeCarriesTheRange() {
        var interaction = ClipsTabInteraction()
        let scene = entry(1)
        interaction.picked.setRange(of: scene.id, from: 2, to: 6, duration: scene.seconds)
        interaction.pickForDrag(entry: scene, layout: layout, at: CGPoint(x: 60, y: 5), flags: [], snapshot: snapshot)
        #expect(interaction.picked.range != nil)
        #expect(interaction.draggedPieces(entry: scene, layout: layout, at: CGPoint(x: 60, y: 5), snapshot: snapshot) == [scene.piece(from: 2, to: 6)])
    }

    /// A Command-drag carries the whole clip, not the range it had when
    /// the selection moved off it.
    @Test func aCommandDragOfAClipThatHadARangeCarriesTheWholeClip() {
        var interaction = ClipsTabInteraction()
        let scene = entry(1)
        interaction.picked.setRange(of: scene.id, from: 2, to: 6, duration: scene.seconds)
        interaction.picked.click(entry(0).id)
        interaction.pickForDrag(entry: scene, layout: layout, at: CGPoint(x: 60, y: 5), flags: .command, snapshot: snapshot)
        #expect(interaction.picked.range == nil)
        let pieces = interaction.draggedPieces(entry: scene, layout: layout, at: CGPoint(x: 60, y: 5), snapshot: snapshot)
        #expect(pieces == [entry(0).piece(), scene.piece()])
    }

    /// A click on another clip and back on this one picks its range again.
    @Test func clickingBackOnAClipPicksItsRangeAgain() {
        var interaction = ClipsTabInteraction()
        let scene = entry(1)
        interaction.picked.setRange(of: scene.id, from: 2, to: 6, duration: scene.seconds)
        let away = FilmstripPress.click(CGPoint(x: 10, y: 5), [], clickCount: 1)
        _ = interaction.pressed(away, entry: entry(2), layout: layout, snapshot: snapshot, skimming: true)
        #expect(interaction.picked.range == nil)
        let back = FilmstripPress.click(CGPoint(x: 150, y: 5), [], clickCount: 1)
        _ = interaction.pressed(back, entry: scene, layout: layout, snapshot: snapshot, skimming: true)
        #expect(interaction.picked.range == .init(item: scene.id, start: 2, end: 6))
    }

    // MARK: - Ranges over several scenes

    /// The video as scenes at 0, 4, 10 and 15 s of its 20 s, then the song.
    private var fourScenes: ClipsTabModel.Snapshot {
        F.snapshot([video, song], found: [video.id: F.coverage(cuts: [0, 4, 10, 15], end: 20)])
    }

    private func press(
        _ key: KeyEquivalent, at seconds: Double, in entry: BrowserEntry, _ interaction: inout ClipsTabInteraction, _ shown: ClipsTabModel.Snapshot
    ) {
        let skim = ClipsTabInteraction.Skim(item: entry.id, seconds: seconds, isActive: true)
        #expect(interaction.handleKey(key, modifiers: [], snapshot: shown, skim: skim) == .handled([]))
    }

    /// I in one scene and O in a later one pick all between, as one piece
    /// that stops just before the frame O was pressed on.
    @Test func iAndOPickAcrossScenes() throws {
        let shown = fourScenes, scenes = shown.entries
        var interaction = ClipsTabInteraction()
        press("i", at: 1, in: scenes[1], &interaction, shown)
        press("o", at: 2, in: scenes[3], &interaction, shown)
        #expect(interaction.picked.range == .init(item: scenes[1].id, start: 1, end: 13))
        let whole = MediaPiece(assetID: video.id, start: F.s(5), end: F.s(17))
        for scene in scenes[1...3] {
            #expect(ClipsTabModel.piecesToAdd(from: scene.id, snapshot: shown, picked: interaction.picked) == [whole])
        }
        #expect(ClipsTabModel.keywordTargets(picked: interaction.picked, snapshot: shown) == [whole])
        #expect(interaction.handleKey("e", modifiers: [], snapshot: shown, skim: .none) == .handled([.addToTimeline([whole], from: scenes[1].id)]))

        // Each strip has its own part, with a handle only where it ends.
        func part(_ index: Int) -> ClipsTabModel.RangePart? {
            ClipsTabModel.rangePart(of: scenes[index], picked: interaction.picked, snapshot: shown)
        }
        #expect(part(0) == nil)
        #expect(part(1) == .init(span: SecondsSpan(start: 1, end: 6), runsOn: .after))
        #expect(part(2) == .init(span: SecondsSpan(start: 0, end: 5), runsOn: [.before, .after]))
        #expect(part(3) == .init(span: SecondsSpan(start: 0, end: 2), runsOn: .before))
        #expect(part(4) == nil)

        // The ends move on, and back into one scene.
        press("i", at: 3, in: scenes[0], &interaction, shown)
        #expect(interaction.picked.range == .init(item: scenes[0].id, start: 3, end: 17))
        press("o", at: 5, in: scenes[1], &interaction, shown)
        #expect(interaction.picked.range == .init(item: scenes[0].id, start: 3, end: 9))
        press("i", at: 2, in: scenes[1], &interaction, shown)
        #expect(interaction.picked.range == .init(item: scenes[1].id, start: 2, end: 5))
        // The range as it was isn't come back to.
        #expect(interaction.picked.remembered.isEmpty)
    }

    /// O on a scene's first frame ends the range with the scene before.
    @Test func oOnAScenesFirstFrameLeavesThatSceneOut() {
        let shown = fourScenes, scenes = shown.entries
        var interaction = ClipsTabInteraction()
        press("i", at: 0, in: scenes[1], &interaction, shown)
        press("o", at: 0, in: scenes[3], &interaction, shown)
        #expect(ClipsTabModel.rangeEntries(picked: interaction.picked, snapshot: shown).map(\.id) == [scenes[1].id, scenes[2].id])
    }

    /// I after the range begins another, which is how an ending is marked
    /// after an opening; so does one in another file.
    @Test func iPastTheRangeStartsAnother() {
        let shown = fourScenes, scenes = shown.entries
        var interaction = ClipsTabInteraction()
        press("i", at: 1, in: scenes[0], &interaction, shown)
        press("o", at: 1, in: scenes[1], &interaction, shown)
        press("i", at: 2, in: scenes[2], &interaction, shown)
        #expect(interaction.picked.range == .init(item: scenes[2].id, start: 2, end: 5))
        press("i", at: 7, in: scenes[4], &interaction, shown)
        #expect(interaction.picked.range == .init(item: scenes[4].id, start: 7, end: 30))
        press("o", at: 1, in: scenes[3], &interaction, shown)
        #expect(interaction.picked.range == .init(item: scenes[3].id, start: 0, end: 1))
    }

    @Test func xSelectsTheWholeSceneAndForgetsTheRange() {
        let shown = fourScenes, scenes = shown.entries
        var interaction = ClipsTabInteraction()
        press("i", at: 1, in: scenes[0], &interaction, shown)
        press("o", at: 1, in: scenes[2], &interaction, shown)
        press("x", at: 1, in: scenes[1], &interaction, shown)
        #expect(interaction.picked.range == nil)
        #expect(interaction.picked.items == [scenes[1].id])
        #expect(interaction.picked.remembered.isEmpty)
    }

    /// Clicks and drags on any scene of the range act on all of it; its
    /// handles are where it starts and ends.
    @Test func theRangeIsOneOnEveryStripItCrosses() {
        let shown = fourScenes, scenes = shown.entries
        var interaction = ClipsTabInteraction()
        press("i", at: 1, in: scenes[0], &interaction, shown)
        press("o", at: 2, in: scenes[2], &interaction, shown)
        let range = interaction.picked.range
        let long = FilmstripLayout(duration: 6, interval: .oneSecond, cellSize: CGSize(width: 20, height: 20), width: 400)
        let last = FilmstripLayout(duration: 5, interval: .oneSecond, cellSize: CGSize(width: 20, height: 20), width: 400)

        let inside = CGPoint(x: 60, y: 5)
        _ = interaction.pressed(.click(inside, []), entry: scenes[1], layout: long, snapshot: shown, skimming: true)
        #expect(interaction.picked.range == range)
        let tracks = interaction.pressBegan(entry: scenes[1], layout: long, point: inside, flags: [], snapshot: shown)
        #expect(!tracks)
        let pieces = interaction.draggedPieces(entry: scenes[1], layout: long, at: inside, snapshot: shown)
        #expect(pieces == [MediaPiece(assetID: video.id, start: F.s(1), end: F.s(12))])
        // No handle at a cut the range runs on past.
        #expect(interaction.fixedEnd(entry: scenes[1], layout: long, at: CGPoint(x: 1, y: 5), snapshot: shown) == nil)

        // Its end, dragged on the last scene.
        let onEnd = interaction.pressBegan(entry: scenes[2], layout: last, point: CGPoint(x: 40, y: 5), flags: [], snapshot: shown)
        #expect(onEnd)
        _ = interaction.pressed(.track(CGPoint(x: 80, y: 5)), entry: scenes[2], layout: last, snapshot: shown, skimming: true)
        _ = interaction.pressed(.endTrack(CGPoint(x: 80, y: 5)), entry: scenes[2], layout: last, snapshot: shown, skimming: true)
        #expect(interaction.picked.range == .init(item: scenes[0].id, start: 1, end: 14))

        // A click past its end drops it, for good.
        _ = interaction.pressed(.click(CGPoint(x: 95, y: 5), []), entry: scenes[2], layout: last, snapshot: shown, skimming: true)
        #expect(interaction.picked.range == nil)
        #expect(interaction.picked.items == [scenes[2].id])
        #expect(interaction.picked.remembered.isEmpty)
    }

    /// A cut made inside the range, or taken away, changes nothing of it.
    @Test func scenesSplitOrMergedInsideTheRangeKeepIt() {
        let shown = fourScenes
        var interaction = ClipsTabInteraction()
        press("i", at: 1, in: shown.entries[0], &interaction, shown)
        press("o", at: 2, in: shown.entries[2], &interaction, shown)
        let whole = ClipsTabModel.rangePiece(picked: interaction.picked, snapshot: shown)
        for cuts in [[0.0, 4, 7, 10, 15], [0, 15]] {
            let after = F.snapshot([video, song], found: [video.id: F.coverage(cuts: cuts, end: 20)])
            var picked = interaction.picked
            picked.keep(only: after.order)
            ClipsTabModel.keepRanges(&picked, snapshot: after)
            #expect(ClipsTabModel.rangePiece(picked: picked, snapshot: after) == whole)
        }
        // Left and come back to, it is still all there.
        interaction.click(shown.entries[4].id, flags: [], snapshot: shown)
        ClipsTabModel.keepRanges(&interaction.picked, snapshot: shown)
        interaction.click(shown.entries[0].id, flags: [], snapshot: shown)
        #expect(ClipsTabModel.rangePiece(picked: interaction.picked, snapshot: shown) == whole)
    }

    // MARK: - Show in Assets

    @Test func footageAcrossScenesPicksFromTheFirstToTheLast() {
        var interaction = ClipsTabInteraction()
        let piece = MediaPiece(assetID: video.id, start: F.s(4), end: F.s(14))
        let revealed = interaction.revealSelection(for: piece, snapshot: snapshot)
        #expect(revealed == entry(0).id)
        #expect(interaction.picked.items == [entry(0).id, entry(1).id])
        #expect(interaction.picked.range == nil)
        #expect(interaction.cursor == entry(0).id)
    }

    @Test func footageWithinHalfAFrameOfASceneIsTheWholeScene() {
        var interaction = ClipsTabInteraction()
        let piece = MediaPiece(assetID: video.id, start: F.s(10.01), end: F.s(19.99))
        let revealed = interaction.revealSelection(for: piece, snapshot: snapshot)
        #expect(revealed == entry(1).id)
        #expect(interaction.picked.items == [entry(1).id])
        #expect(interaction.picked.range == nil)
    }

    @Test func partOfASceneIsARangeOfIt() throws {
        var interaction = ClipsTabInteraction()
        let piece = MediaPiece(assetID: video.id, start: F.s(12), end: F.s(15))
        let revealed = interaction.revealSelection(for: piece, snapshot: snapshot)
        #expect(revealed == entry(1).id)
        let range = try #require(interaction.picked.range)
        #expect(range.item == entry(1).id)
        #expect(abs(range.start - 2) < 1e-9)
        #expect(abs(range.end - 5) < 1e-9)
    }

    @Test func soundWithinHalfAFrameAtThirtyFramesIsTheWholeClip() {
        var interaction = ClipsTabInteraction()
        let piece = MediaPiece(assetID: song.id, start: F.s(0.01), end: F.s(29.99))
        let revealed = interaction.revealSelection(for: piece, snapshot: snapshot)
        #expect(revealed == entry(2).id)
        #expect(interaction.picked.range == nil)
    }

    @Test func anAssetNotListedPicksNothing() {
        var interaction = ClipsTabInteraction()
        let revealed = interaction.revealSelection(for: MediaPiece(assetID: UUID(), start: .zero, end: F.s(1)), snapshot: snapshot)
        #expect(revealed == nil)
        #expect(interaction.picked.items.isEmpty)
    }
}
