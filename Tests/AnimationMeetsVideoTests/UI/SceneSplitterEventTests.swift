import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// The scene splitter's popover with real clicks, drags and keys (see
/// `EventHarness`; run with `UI_EVENTS=1`): skimming goes on after a click,
/// the browser can be used beside it, and it is moved and resized.
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct SceneSplitterEventTests {
    private static let stage = CGSize(width: 1400, height: 900)
    private static let browser = CGRect(x: 0, y: 40, width: 260, height: 560)

    /// What the timeline under the splitter hears of the pointer, and which
    /// panel is the active one.
    @MainActor
    private final class Under {
        var hovers: [CGFloat?] = []
        let panels = ActivePanel()
    }

    private struct Editor: View {
        let splitter: SceneSplitter
        let under: Under

        var body: some View {
            Color.black
                .editorPanel(.timeline, under.panels)
                .background(ActivePanelMonitor(active: under.panels))
                .background(TimelineInputMonitor(
                    onMagnify: { _, _, _, _ in }, onScroll: { _, _, _, _, _ in true },
                    onHover: { under.hovers.append($0) }
                ))
                .overlay(alignment: .topLeading) {
                    Color.gray
                        .frame(width: browser.width, height: browser.height)
                        .windowPopoverSource(.sceneSplitter)
                        .offset(y: browser.minY)
                }
                .overlayPreferenceValue(WindowPopoverAnchors.self) { EditorPopovers(anchors: $0, splitter: splitter) }
        }
    }

    private struct Opened {
        let splitter: SceneSplitter
        let harness: EventHarness
        let defaults: UserDefaults
        let under: Under

        /// Where it was put, once it was.
        @MainActor var place: CGRect? { WindowPopoverPlace(rawValue: defaults.string(forKey: Preferences.sceneSplitterPlace) ?? "")?.frame }
    }

    /// The splitter open on ten seconds of video cut at 4 and 7, beside the
    /// browser: 680 by 600, from 269 across and 20 down.
    private func opened() async throws -> Opened {
        var footage = MediaClip(
            name: "Skate", kind: .video, url: URL(fileURLWithPath: "/nonexistent/skate.mov"), duration: CMTime(value: 10, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        footage.sceneEdits.manualCuts = [CMTime(value: 4, timescale: 1), CMTime(value: 7, timescale: 1)]
        var project = EditingProject.empty
        project.addMedia(footage)
        let splitter = SceneSplitter()
        splitter.update(project: project)
        let suite = "SceneSplitterEventTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let under = Under()
        let harness = EventHarness(Editor(splitter: splitter, under: under).defaultAppStorage(defaults), size: Self.stage)
        splitter.show(SceneSplitter.Focus(assetID: footage.id, start: .zero, end: footage.duration))
        try await harness.settle(400)
        return Opened(splitter: splitter, harness: harness, defaults: defaults, under: under)
    }

    private static let beside = CGRect(x: 269, y: 20, width: 680, height: 600)

    /// A point along the strip at the bottom of the splitter.
    private func strip(_ along: CGFloat, in frame: CGRect = beside) -> CGPoint {
        CGPoint(x: frame.minX + along * frame.width, y: frame.maxY - 39)
    }

    @Test func skimmingGoesOnAfterASceneIsPicked() async throws {
        let opened = try await opened(), splitter = opened.splitter, harness = opened.harness
        defer { splitter.close() }
        harness.mouse(.mouseMoved, at: strip(0.2))
        #expect(abs((splitter.skimming ?? -1) - 2) < 0.1)

        harness.hearScrolledTaps()
        try await harness.click(at: strip(0.5))
        harness.hearScrolledTaps(false)
        #expect(splitter.selection.items.count == 1)
        let marker = try #require(splitter.markerSeconds)
        #expect(abs(marker - 5) < 0.1)

        for along in [0.55, 0.8, 0.1] as [CGFloat] {
            harness.mouse(.mouseMoved, at: strip(along))
            #expect(abs((splitter.skimming ?? -1) - along * 10) < 0.1)
        }
        // The scene stays picked, and the marker where the click put it.
        #expect(splitter.selection.items.count == 1 && splitter.markerSeconds == marker)

        // Off the strip, the picture goes back to the marker.
        harness.mouse(.mouseMoved, at: CGPoint(x: Self.beside.midX, y: Self.beside.minY + 200))
        #expect(splitter.skimming == nil)
    }

    /// ⌥F keeps the frame the picture shows: the marker's, or the one
    /// skimmed to.
    @Test func optionFKeepsTheFrameShown() async throws {
        let opened = try await opened(), splitter = opened.splitter, harness = opened.harness
        defer { splitter.close() }
        var kept: [(String, Double)] = []
        splitter.onFreezeFrame = { kept.append(($0.name, $1.seconds)) }
        harness.key(code: 3, characters: "f", flags: .option)
        harness.mouse(.mouseMoved, at: strip(0.5))
        harness.key(code: 3, characters: "f", flags: .option)
        #expect(kept.map(\.0) == ["Skate", "Skate"])
        #expect(kept.first?.1 == 0)
        #expect(abs((kept.last?.1 ?? -1) - 5) < 0.1)
    }

    /// The timeline behind the splitter hears nothing of a pointer over it:
    /// it skimmed under it, in the viewer and on the external display.
    @Test func theTimelineUnderItIsLeftAlone() async throws {
        let opened = try await opened(), harness = opened.harness, under = opened.under
        defer { opened.splitter.close() }
        let beside = CGPoint(x: 1200, y: 500), over = CGPoint(x: Self.beside.midX, y: 300)
        harness.mouse(.mouseMoved, at: beside)
        #expect(under.hovers.last == .some(.some(1200)))
        under.hovers = []
        harness.mouse(.mouseMoved, at: over)
        harness.mouse(.mouseMoved, at: strip(0.4))
        // Only that the pointer left it.
        #expect(!under.hovers.isEmpty && under.hovers.allSatisfy { $0 == nil }, "\(under.hovers)")
        under.panels.current = .browser
        try await harness.click(at: strip(0.4))
        #expect(under.panels.current == .browser)
    }

    @Test func aPressInTheBrowserLeavesItOpenAndOneElsewhereClosesIt() async throws {
        let opened = try await opened(), splitter = opened.splitter, harness = opened.harness
        defer { splitter.close() }
        try await harness.click(at: CGPoint(x: 100, y: 300))
        #expect(splitter.isOpen)
        try await harness.click(at: CGPoint(x: Self.beside.midX, y: Self.beside.minY + 200))
        #expect(splitter.isOpen)
        try await harness.click(at: CGPoint(x: 1200, y: 800))
        #expect(!splitter.isOpen)
    }

    @Test func itIsMovedByItsTitleAndPutBackByADoubleClick() async throws {
        let opened = try await opened(), splitter = opened.splitter, harness = opened.harness
        defer { splitter.close() }
        let title = CGPoint(x: Self.beside.midX, y: Self.beside.minY + 15), to = CGPoint(x: title.x + 200, y: title.y + 100)
        try await harness.press(at: title, dragTo: to)
        #expect(opened.place == nil)
        harness.mouse(.leftMouseUp, at: to)
        try await harness.settle()
        let moved = Self.beside.offsetBy(dx: 200, dy: 100)
        #expect(opened.place == moved)
        #expect(splitter.isOpen)

        // It works there: where it stood before is outside it now.
        harness.mouse(.mouseMoved, at: strip(0.3, in: moved))
        #expect(abs((splitter.skimming ?? -1) - 3) < 0.1)

        // Open again, it is where it was put.
        splitter.close()
        try await harness.settle(400)
        splitter.show(nil)
        try await harness.settle(400)
        harness.mouse(.mouseMoved, at: strip(0.6, in: moved))
        #expect(abs((splitter.skimming ?? -1) - 6) < 0.1)

        try await harness.doubleClick(at: to)
        #expect(opened.place == nil)
        #expect(splitter.isOpen)
    }

    @Test func itIsResizedByItsCornersAndSides() async throws {
        let opened = try await opened(), harness = opened.harness
        defer { opened.splitter.close() }
        let corner = CGPoint(x: Self.beside.maxX + 2, y: Self.beside.maxY + 2)
        var to = CGPoint(x: corner.x + 150, y: corner.y + 80)
        try await harness.press(at: corner, dragTo: to)
        harness.mouse(.leftMouseUp, at: to)
        try await harness.settle()
        let larger = CGRect(x: 269, y: 20, width: 830, height: 680)
        #expect(opened.place == larger)
        #expect(opened.splitter.isOpen)

        // The left side alone, no narrower than its controls need.
        let side = CGPoint(x: larger.minX - 2, y: larger.midY)
        to = CGPoint(x: side.x + 700, y: side.y + 30)
        try await harness.press(at: side, dragTo: to)
        harness.mouse(.leftMouseUp, at: to)
        try await harness.settle()
        #expect(opened.place == CGRect(x: larger.maxX - 520, y: 20, width: 520, height: 680))
    }

    @Test func optionAndTheArrowsMoveItAndWithShiftResizeIt() async throws {
        let opened = try await opened(), harness = opened.harness
        defer { opened.splitter.close() }
        let marker = opened.splitter.markerSeconds
        harness.key(code: 124, characters: "\u{F703}", flags: .option)
        try await harness.settle()
        #expect(opened.place == Self.beside.offsetBy(dx: 30, dy: 0))
        harness.key(code: 125, characters: "\u{F701}", flags: [.option, .shift])
        try await harness.settle()
        #expect(opened.place == CGRect(x: 299, y: 20, width: 680, height: 630))
        // The arrows alone still step the marker.
        #expect(opened.splitter.markerSeconds == marker)
        harness.key(code: 124, characters: "\u{F703}")
        #expect(opened.splitter.markerSeconds != marker)
    }

    /// The frame its own window was saved at.
    private func ownPlace(_ opened: Opened) -> CGRect? {
        WindowPopoverPlace(rawValue: opened.defaults.string(forKey: Preferences.sceneSplitterWindow) ?? "")?.frame
    }

    /// Dragged by its title past the window's edge, it comes out into a
    /// window of its own under the pointer, which the rest of the drag
    /// moves; there its keys work and presses in the editor leave it open.
    @Test func draggedOutOfTheWindowItHasOneOfItsOwn() async throws {
        let opened = try await opened(), splitter = opened.splitter, harness = opened.harness
        defer { splitter.close() }
        let title = CGPoint(x: Self.beside.midX, y: Self.beside.minY + 15), out = CGPoint(x: title.x, y: -40)
        try await harness.press(at: title, dragTo: out)
        try await waitUntil("a window of its own") { splitter.isInOwnWindow }
        let panel = try #require(splitter.ownWindow)
        let first = panel.frame.origin
        harness.mouse(.leftMouseDragged, at: CGPoint(x: out.x - 50, y: out.y + 20))
        #expect(abs(panel.frame.minX - first.x + 50) < 1 && abs(panel.frame.minY - first.y + 20) < 1)
        harness.mouse(.leftMouseUp, at: CGPoint(x: out.x - 50, y: out.y + 20))
        harness.mouse(.leftMouseDragged, at: out)
        #expect(abs(panel.frame.minX - first.x + 50) < 1)
        try await harness.settle()
        #expect(ownPlace(opened) == panel.frame)

        // Elsewhere in the editor is not outside it any more.
        try await harness.click(at: CGPoint(x: 1200, y: 800))
        #expect(splitter.isOpen && splitter.isInOwnWindow)
        splitter.putAway()
        #expect(splitter.isOpen)
        // The editor's keys are its own again, and the window's its.
        let marker = splitter.markerSeconds
        harness.key(code: 124, characters: "\u{F703}")
        #expect(splitter.markerSeconds == marker)
        let key = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
            characters: "\u{F703}", charactersIgnoringModifiers: "\u{F703}", isARepeat: false, keyCode: 124
        ))
        NSApp.sendEvent(key)
        #expect(splitter.markerSeconds != marker)

        // Closed and opened again, it is where it was put.
        splitter.close()
        try await waitUntil("the window to go") { !splitter.isInOwnWindow }
        splitter.show(nil)
        try await waitUntil("the window to come back") { splitter.isInOwnWindow }
        #expect(splitter.ownWindow?.frame == ownPlace(opened))
        // Put back, as Reset Panel Layout does too, it is in the editor.
        opened.defaults.removeObject(forKey: Preferences.sceneSplitterWindow)
        try await waitUntil("it to be in the editor") { !splitter.isInOwnWindow }
        #expect(splitter.isOpen)
        harness.key(code: 123, characters: "\u{F702}")
    }

    @Test func itsButtonGivesItAWindowOfItsOwn() async throws {
        let opened = try await opened(), splitter = opened.splitter, harness = opened.harness
        defer { splitter.close() }
        // Beside the close button at the title's right.
        try await harness.click(at: CGPoint(x: Self.beside.maxX - 56, y: Self.beside.minY + 15))
        try await waitUntil("a window of its own") { splitter.isInOwnWindow }
        #expect(splitter.ownWindow?.frame.size == Self.beside.size)
        splitter.ownWindow?.performClose(nil)
        try await waitUntil("it to close") { !splitter.isOpen }
    }

    @Test func aWindowWhoseDisplayIsGoneComesBackOverTheEditor() {
        let main = CGRect(x: 0, y: 0, width: 1440, height: 860), second = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let there = CGRect(x: 2000, y: 200, width: 680, height: 600), editor = CGRect(x: 100, y: 50, width: 1200, height: 800)
        #expect(SceneSplitterWindow.placed(there, screens: [main, second], over: editor) == there)
        #expect(SceneSplitterWindow.placed(there, screens: [main], over: editor) == CGRect(x: 360, y: 150, width: 680, height: 600))
        // Partly off, its title can still be taken hold of.
        let low = CGRect(x: 1300, y: -400, width: 680, height: 600)
        #expect(SceneSplitterWindow.placed(low, screens: [main], over: editor) == low)
    }
}
}
