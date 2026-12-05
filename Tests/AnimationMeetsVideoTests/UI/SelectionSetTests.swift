import AppKit
import Testing
@testable import AnimationMeetsVideo

/// The one way of picking several things, shared by the editors.
@Suite struct SelectionSetTests {
    private let order = ["a", "b", "c", "d", "e"]

    @Test func modifiersChooseWhatAClickDoes() {
        #expect(SelectClick([]) == .only)
        #expect(SelectClick(.command) == .toggle)
        #expect(SelectClick(.shift) == .extend)
        #expect(SelectClick([.command, .shift]) == .toggle)
        #expect(SelectClick.lassoAdds(.shift))
        #expect(SelectClick.lassoAdds(.command))
        #expect(!SelectClick.lassoAdds(.option))
    }

    /// A click is read by the keys its press carried (`ClickKeys`), while
    /// its button is down and for a while after, whatever is held then.
    @Test func aClickIsReadByTheKeysAtItsPress() {
        var record = PressRecord()
        #expect(record.keys(at: 0).isEmpty)
        record.note(.leftMouseDown, flags: .shift, at: 10)
        #expect(record.keys(at: 10.5) == .shift)
        // Shift let go before the release: still the press's.
        record.note(.leftMouseUp, flags: [], at: 11)
        #expect(record.keys(at: 11 + PressRecord.heardWithin - 0.1) == .shift)
        // Long after, a selection is asked for some other way: plain.
        #expect(record.keys(at: 11 + PressRecord.heardWithin).isEmpty)
        // A plain press is plain, whatever the last one held.
        record.note(.leftMouseDown, flags: [], at: 20)
        record.note(.leftMouseUp, flags: .command, at: 20.1)
        #expect(record.keys(at: 20.2).isEmpty)
        // Held down longer than that, a press for a drag keeps its keys.
        record.note(.leftMouseDown, flags: .command, at: 30)
        #expect(record.keys(at: 30 + 10 * PressRecord.heardWithin) == .command)
    }

    /// Each press gets the next number, and only a press counts, so a click
    /// a list hears is told by its press from the one a row took
    /// (`PressClaim`), however late the list hears it.
    @Test func eachPressIsCountedOnce() {
        var record = PressRecord()
        #expect(record.presses == 0)
        record.note(.leftMouseDown, flags: [], at: 1)
        record.note(.leftMouseUp, flags: [], at: 1.1)
        #expect(record.presses == 1)
        record.note(.leftMouseDown, flags: .command, at: 2)
        #expect(record.presses == 2)
        record.note(.leftMouseUp, flags: [], at: 2.1)
        #expect(record.presses == 2)
    }

    @Test func aPlainClickPicksOneAlone() {
        var picked = SelectionSet<String>(["a", "c"])
        picked.click("d", .only, in: order)
        #expect(picked.items == ["d"])
        #expect(picked.single == "d")
    }

    @Test func commandClickAddsAndTakesOut() {
        var picked = SelectionSet<String>()
        picked.click("b", .only, in: order)
        picked.click("d", .toggle, in: order)
        #expect(picked.items == ["b", "d"])
        picked.click("b", .toggle, in: order)
        #expect(picked.items == ["d"])
    }

    @Test func shiftClickPicksTheRunFromTheLastClicked() {
        var picked = SelectionSet<String>()
        picked.click("b", .only, in: order)
        picked.click("d", .extend, in: order)
        #expect(picked.items == ["b", "c", "d"])
        // Again from the same anchor, the other way, in place of the last run.
        picked.click("a", .extend, in: order)
        #expect(picked.items == ["a", "b"])
        // With nothing clicked before, it is a plain click.
        var fresh = SelectionSet<String>()
        fresh.click("c", .extend, in: order)
        #expect(fresh.items == ["c"])
    }

    @Test func pressingAPickedThingKeepsTheRestForADrag() {
        var picked = SelectionSet<String>(["a", "b"])
        picked.press("b", .only)
        #expect(picked.items == ["a", "b"])
        picked.press("c", .only)
        #expect(picked.items == ["c"])
        picked.press("d", .extend)
        #expect(picked.items == ["c", "d"])
    }

    @Test func aLassoReplacesOrAdds() {
        var picked = SelectionSet<String>(["a"])
        picked.lasso(["c", "d"], keeping: [])
        #expect(picked.items == ["c", "d"])
        picked.lasso(["e"], keeping: picked.items)
        #expect(picked.items == ["c", "d", "e"])
    }

    @Test func whatIsGoneIsLetGo() {
        var picked = SelectionSet<String>(["a", "b"], anchor: "a")
        picked.keep(only: ["b", "c"])
        #expect(picked.items == ["b"])
        #expect(picked.anchor == nil)
    }
}
