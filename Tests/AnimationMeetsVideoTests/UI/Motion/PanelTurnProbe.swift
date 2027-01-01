import AppKit
import CoreMedia
import QuartzCore
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// What a turn of the browser costs the click that starts it, with thirty
/// videos in it: a picture of the panel and a copy of its layers, each tab
/// changed without a turn and with one. Run alone with `UI_EVENTS=1
/// PANEL_TURN=1`; it prints milliseconds (the least, the middle and the
/// most), and writes both looks of each tab beside the snapshots.
@MainActor
@Suite(
    .serialized, .enabled(if: EventHarness.isEnabled && ProcessInfo.processInfo.environment["PANEL_TURN"] != nil), .eventsOneAtATime,
    .timeLimit(.minutes(5))
)
struct PanelTurnProbe {
    @Test func whatATurnCosts() async throws {
        let defaults = UserDefaults.standard, keys = [Preferences.browserWidth, Preferences.browserTab, Preferences.thumbnailSize]
        let remembered = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, remembered) { defaults.set(value, forKey: key) } }
        defaults.set(460.0, forKey: Preferences.browserWidth)
        defaults.set(ThumbnailSize.small.rawValue, forKey: Preferences.thumbnailSize)
        defaults.removeObject(forKey: Preferences.browserTab)

        let file = FileManager.default.temporaryDirectory.appending(path: "amv-turn-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: file) }
        let frame = CMTime(value: 1, timescale: 24)
        try await ReviewFixtures.writeMovie(to: file, picture: .held(hold: 2), timing: .constant(frame), count: 240)
        var project = EditingProject.empty
        for index in 0..<30 {
            project.addMedia(MediaClip(
                name: "Shot \(index)", kind: .video, url: file, duration: CMTimeMultiply(frame, multiplier: 240),
                frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
            ))
        }
        let editor = try await MovingEditor(project)
        try await editor.events.settle(3_000)
        editor.events.keepPicture("panel-turn-probe")
        // Under the tab bar, clear of the panel's edge.
        let panel = CGRect(x: 0, y: 75, width: 455, height: 400)
        let stage = editor.stage
        print("PanelTurnProbe: \(editor.views(NSView.self).count) views")

        for tab in [BrowserTab.clips, .timelines, .generators] {
            stage.allowsMoves = { false }
            defaults.set(tab.rawValue, forKey: Preferences.browserTab)
            try await editor.events.settle(1_500)
            var pictures: [Double] = [], copies: [Double] = []
            for _ in 0..<7 {
                pictures.append(Self.time { _ = stage.picture(of: panel) })
                copies.append(Self.time { _ = stage.copy(of: panel) })
            }
            report("\(tab.rawValue) picture", pictures)
            report("\(tab.rawValue) copy", copies)
            let picture = try #require(stage.picture(of: panel)), copy = try #require(stage.copy(of: panel))
            print("PanelTurnProbe: \(tab.rawValue) copy is \(Self.count(copy.layer)) layers; \(Self.kinds(copy.layer))")
            print("PanelTurnProbe: \(tab.rawValue) drawn from \(Self.sources(try #require(editor.events.window.contentView?.layer)))")
            try LayerPictures.keep(picture.image, "turn-\(tab.rawValue)-picture")
            try LayerPictures.keep(try LayerPictures.picture(of: copy.layer, size: copy.frame.size), "turn-\(tab.rawValue)-copy")
        }

        for moves in [false, true] {
            stage.allowsMoves = { moves }
            defaults.removeObject(forKey: Preferences.browserTab)
            try await editor.events.settle(1_500)
            var clicks: [Double] = [], shown: [Double] = []
            // Timelines and back to Assets: where each is in the bar.
            for index in 0..<8 {
                let start = ContinuousClock.now
                try await editor.events.click(at: CGPoint(x: index.isMultiple(of: 2) ? 125 : 40, y: 58))
                clicks.append((ContinuousClock.now - start) / .milliseconds(1))
                var isShown = false
                MotionStage.afterUpdate { isShown = true }
                try await waitUntil("the update") { isShown }
                shown.append((ContinuousClock.now - start) / .milliseconds(1))
                try await editor.events.settle(900)
            }
            report("click, moves \(moves)", clicks)
            report("click to shown, moves \(moves)", shown)
        }
    }

    private static func time(_ work: () -> Void) -> Double {
        let start = ContinuousClock.now
        autoreleasepool(invoking: work)
        return (ContinuousClock.now - start) / .milliseconds(1)
    }

    private func report(_ name: String, _ times: [Double]) {
        let sorted = times.sorted()
        print(String(format: "PanelTurnProbe: %@ %.2f %.2f %.2f", name, sorted[0], sorted[sorted.count / 2], sorted[sorted.count - 1]))
    }

    private static func all(_ layer: CALayer) -> [CALayer] { [layer] + (layer.sublayers ?? []).flatMap(all) }
    private static func count(_ layer: CALayer) -> Int { all(layer).count }

    private static func tally(_ names: [String]) -> String {
        Dictionary(grouping: names) { $0 }.map { "\($0.key) \($0.value.count)" }.sorted().joined(separator: ", ")
    }

    private static func kinds(_ layer: CALayer) -> String {
        tally(all(layer).map { $0.contents.map { String(describing: type(of: $0)) } ?? "empty" })
    }

    /// The window's own layers, by class and what their contents are.
    private static func sources(_ layer: CALayer) -> String {
        tally(all(layer).map { "\(type(of: $0))/\($0.contents.map { String(describing: type(of: $0)) } ?? "-")" })
    }
}
}
