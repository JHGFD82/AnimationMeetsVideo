import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// What the timeline decides about its own state, without its view.
@Suite struct TimelineViewStateTests {
    // MARK: - Rows

    @Test func uShowsAnimatedThenChangedParametersThenTheRowsPicked() {
        var rows = RevealedRows()
        let start = Date(timeIntervalSinceReferenceDate: 0)
        rows.pressFilter(at: start)
        #expect(rows.filter == .animated)
        rows.pressFilter(at: start + 0.2)
        #expect(rows.filter == .changed)
        // A third quick press isn't another UU.
        rows.pressFilter(at: start + 0.3)
        #expect(rows.filter == nil)
    }

    @Test func twoSlowPressesOfUGoBackToTheRowsPicked() {
        var rows = RevealedRows()
        let start = Date(timeIntervalSinceReferenceDate: 0)
        rows.pressFilter(at: start)
        rows.pressFilter(at: start + 1)
        #expect(rows.filter == nil)
        rows.pressFilter(at: start + 1.1)
        #expect(rows.filter == .animated)
    }

    @Test func aFilterShowsParametersOfLayersNotOpened() {
        var rows = RevealedRows()
        let open = UUID(), closed = UUID()
        #expect(!rows.isAnyShown)
        rows.setShown(true, of: open)
        #expect(rows.showsParameters(of: open) && !rows.showsParameters(of: closed))
        rows.setFilter(.changed)
        #expect(rows.showsParameters(of: closed))
        // It opens none: they are as they were once it is off.
        rows.setFilter(nil)
        #expect(!rows.showsParameters(of: closed))
        rows.setShown(false, of: open)
        #expect(!rows.isAnyShown)
    }

    @Test func soundRowsToggleApart() {
        var rows = RevealedRows()
        let layer = UUID()
        rows.toggleLinkedAudio(of: layer)
        #expect(rows.linkedAudio == [layer] && rows.channels.isEmpty && !rows.isAnyShown)
        rows.toggleChannels(of: layer)
        rows.toggleLinkedAudio(of: layer)
        #expect(rows.linkedAudio.isEmpty && rows.channels == [layer])
    }

    // MARK: - Drags

    @Test func theClipDraggedIsDrawnOverAGroupAndAGroupOverTheRest() {
        var drags = TimelineDrags()
        let own = UUID(), other = UUID(), still = UUID()
        drags.clipLayerID = own
        drags.group = GroupMovePreview(delta: .zero, targets: [
            own: .init(layerID: other, offsetY: 40), other: .init(layerID: still, offsetY: 40),
        ])
        #expect([own, other, still].map { drags.zIndex(ofLayer: $0) } == [2, 1, 0])
    }

    // MARK: - Beats

    @Test func beatsShownAreANewVersion() {
        var beats = ShownBeats()
        beats.show([BeatMarker(time: .zero, position: 1)])
        #expect(beats.version == 1)
        // Fewer of them, or none, is a change too.
        beats.show([])
        #expect(beats.version == 2)
    }

    // MARK: - Renaming a marker

    @Test(arguments: [("Chorus", nil), ("  Chorus ", nil), ("Verse", "Verse"), (" Verse\n", "Verse"), ("  ", "")] as [(String, String?)])
    func aMarkerIsRenamedOnlyToAnotherName(_ typed: String, _ expected: String?) {
        let id = PlacedMarker.ID(owner: .clip(UUID()), marker: UUID())
        var renaming = MarkerRenaming(PlacedMarker(id: id, name: "Chorus", time: .zero))
        #expect(renaming.name == "Chorus")
        renaming.name = typed
        #expect(renaming.change?.name == expected)
        #expect(MarkerRenaming().change == nil)
    }

    // MARK: - Focus

    @Test func aFocusIsShownOnceAndOnlyItsOwnLightGoesOut() {
        func focus() -> TimelineClipFocus { TimelineClipFocus(timelineID: UUID(), layerID: UUID(), clipID: UUID()) }
        let first = focus(), second = focus()
        var shown = ShownFocus()
        shown.show(first)
        #expect(shown.hasShown(first) && !shown.hasShown(second))
        shown.show(second)
        // The first's light, still fading, reports it is done.
        shown.faded(first.id)
        #expect(shown.lit == second)
        shown.faded(second.id)
        #expect(shown.lit == nil && shown.hasShown(second))
        // One lit for another reason leaves what was shown as it was.
        shown.light(first)
        #expect(shown.lit == first && shown.hasShown(second))
    }
}
