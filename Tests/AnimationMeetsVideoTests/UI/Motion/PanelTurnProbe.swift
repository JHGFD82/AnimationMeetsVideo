import AppKit
import CoreMedia
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// What a turn of the browser costs the click that starts it: a picture of
/// each tab, and how long after a click the tab picked is drawn, without a
/// turn and with one. The browser has thirty videos, or what is in the
/// project at `AMV_PROJECT`, which is read and never written. Run alone
/// with `UI_EVENTS=1 PANEL_TURN=1`, in a release build for times that
/// matter; it prints milliseconds: the least, the middle and the most.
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

        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-turn-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let project = try await Self.project(in: folder)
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
            report("\(tab.rawValue) picture", (0..<7).map { _ in Self.time { _ = stage.picture(of: panel) } })
            // As a Retina screen's are, whatever this one is.
            let content = try #require(editor.events.window.contentView)
            let rect = CGRect(x: 0, y: content.isFlipped ? panel.minY : content.bounds.height - panel.maxY, width: panel.width, height: panel.height)
            let sharp = try #require(NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(panel.width) * 2, pixelsHigh: Int(panel.height) * 2, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            ))
            sharp.size = panel.size
            report("\(tab.rawValue) picture as on Retina", (0..<7).map { _ in Self.time { content.cacheDisplay(in: rect, to: sharp) } })
        }

        for moves in [false, true] {
            stage.allowsMoves = { moves }
            defaults.removeObject(forKey: Preferences.browserTab)
            try await editor.events.settle(1_500)
            var shown: [BrowserTab: [Double]] = [:]
            // Timelines and back to Assets: where each is in the bar.
            for index in 0..<12 {
                let start = ContinuousClock.now
                let place = CGPoint(x: index.isMultiple(of: 2) ? 125 : 40, y: 58)
                editor.events.mouse(.leftMouseDown, at: place)
                editor.events.mouse(.leftMouseUp, at: place)
                // Timed as it happens, not when a wait looks: the same
                // turn of the run loop the turn takes its second picture in.
                var at: Double?
                MotionStage.afterUpdate { at = (ContinuousClock.now - start) / .milliseconds(1) }
                try await waitUntil("the update") { at != nil }
                shown[index.isMultiple(of: 2) ? .timelines : .clips, default: []].append(try #require(at))
                try await editor.events.settle(900)
            }
            for tab in [BrowserTab.timelines, .clips] {
                report("click to \(tab.rawValue) drawn, \(moves ? "turning" : "without a turn")", try #require(shown[tab]))
            }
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

    private static func project(in folder: URL) async throws -> EditingProject {
        if let path = ProcessInfo.processInfo.environment["AMV_PROJECT"] {
            return try await ProjectStore.load(from: URL(filePath: path)).project
        }
        let file = folder.appending(path: "shot.mov")
        let frame = CMTime(value: 1, timescale: 24)
        try await ReviewFixtures.writeMovie(to: file, picture: .held(hold: 2), timing: .constant(frame), count: 240)
        var project = EditingProject.empty
        for index in 0..<30 {
            project.addMedia(MediaClip(
                name: "Shot \(index)", kind: .video, url: file, duration: CMTimeMultiply(frame, multiplier: 240),
                frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
            ))
        }
        return project
    }
}
}
