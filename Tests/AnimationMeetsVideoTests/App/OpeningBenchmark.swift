import AppKit
import AVFoundation
import CoreMedia
import Foundation
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// Times opening a project as a window does: `ProjectSession.open` with the
/// whole editor on screen, from asking until the viewer is handed its first
/// picture, which is after the package is read, the editor redrawn, the
/// composition built and the frame decoded and drawn. Prints a table;
/// nothing is asserted but that a picture came.
///
/// Each case is opened `OPENING_ROUNDS` times (3), in a new window each
/// time. The first is the first of the process, with nothing compiled or
/// kept, as after launch. Copies and analysis made between rounds are kept
/// in the package, as they are in the app. The files are in the disk's
/// cache, so a slow or sleeping disk adds to these.
///
/// - `files-1`, `files-100`, `files-400`: an edit of that many 1080p H.264
///   files, each used once.
/// - `untagged-100`: as many that don't name their colors, as files
///   remuxed or captured often don't.
/// - `looks`: one file under Glow and Light Rays.
/// - `saved`: a copy of the package at `AMV_PROJECT`.
///
/// Runs only with `OPENING_BENCHMARK` set: `all`, or cases separated by
/// commas; one case a process times its first opening. Run it alone, in a
/// release build, with the display awake; it takes the focus.
///
///     OPENING_BENCHMARK=files-100 swift test -c release -Xswiftc -enable-testing --filter OpeningBenchmark
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["OPENING_BENCHMARK"] != nil), .eventsOneAtATime)
struct OpeningBenchmark {
    private static let environment = ProcessInfo.processInfo.environment

    /// The editor as `ProjectWindow` holds it, with a player to watch.
    private struct Host: View {
        let session: ProjectSession
        let playback: PlaybackModel
        var body: some View {
            EditorView(
                project: Bindable(session.projectState).value, history: session.history, analysis: session.analysis,
                replacement: session.replacement, packageURL: session.projectURL, playback: playback,
                viewMemory: session.viewMemory
            )
            .equatable()
            .environment(session.projectState)
            .environment(session.autosaveStatus)
        }
    }

    @Test func run() async throws {
        let wanted = Set((Self.environment["OPENING_BENCHMARK"] ?? "all").split(separator: ",").map(String.init))
        func runs(_ name: String) -> Bool { wanted.contains("all") || wanted.contains(name) }
        try #require(CGDisplayIsAsleep(CGMainDisplayID()) == 0, "The display is asleep: wake it first (caffeinate -u -t 5)")
        let awake = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "OpeningBenchmark")
        defer { ProcessInfo.processInfo.endActivity(awake) }
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-opening-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        // As at launch, without the person's own packages.
        let launch = CACurrentMediaTime()
        await EffectPackageStore.installAtLaunch(from: nil)
        Self.say(String(format: "effects installed in %.0f ms", (CACurrentMediaTime() - launch) * 1000))

        var measured = 0
        for (name, files, looks) in [
            ("files-1", 1, []), ("files-100", 100, []), ("files-400", 400, []), ("untagged-100", 100, []),
            ("looks", 1, ["glow", "lightRays"]),
        ] where runs(name) {
            let package = root.appending(path: "\(name).amv", directoryHint: .isDirectory)
            try await Self.makePackage(at: package, files: files, looks: looks, tagged: name != "untagged-100")
            try await measure(name, package: package)
            measured += 1
        }
        if let path = Self.environment["AMV_PROJECT"], runs("saved") {
            let package = root.appending(path: "Saved.amv", directoryHint: .isDirectory)
            try FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: package)
            try await measure("saved", package: package)
            measured += 1
        }
        try #require(measured > 0, "No case named \(wanted)")
    }

    /// Past the buffer of a pipe, so a run stopped early keeps its rows.
    private static func say(_ row: String) {
        print("OpeningBenchmark: \(row)")
        fflush(stdout)
    }

    private static func makePackage(at package: URL, files: Int, looks: [String], tagged: Bool) async throws {
        try ProjectStore.preparePackage(at: package)
        let media = package.appending(path: "Media", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let first = media.appending(path: "shot-0.mov")
        if tagged {
            try await PlaybackBenchmark.writeFootage(to: first, size: CGSize(width: 1920, height: 1080), codec: .h264, seed: 1)
        } else {
            try await ReviewFixtures.writeCompressedMovie(
                to: first, picture: .held(hold: 2), timing: .constant(CMTime(value: 1, timescale: 24)), count: 72
            )
        }
        var project = EditingProject.empty
        let t = project.rootTimelineID
        for index in 0..<files {
            let url = media.appending(path: "shot-\(index).mov")
            if index > 0 { try FileManager.default.copyItem(at: first, to: url) }
            let clip = try await MediaImporter.importClip(at: url, packageURL: package)
            if index == 0 || looks.isEmpty {
                let added = project.importClip(clip, intoTimeline: t)
                let placed = try #require(added)
                // One after another on a layer, rather than a layer each.
                if index > 0 { try Self.append(placed, at: index * 12, in: &project, timeline: t) }
                for look in looks { _ = project.addEffect(EffectKind(package: look), toClip: placed.clipID, in: t) }
            }
        }
        try await ProjectStore.save(project, to: package)
    }

    private static func append(_ placed: (layerID: UUID, clipID: UUID), at seconds: Int, in project: inout EditingProject, timeline: UUID) throws {
        let t = try #require(project.timelines.firstIndex { $0.id == timeline })
        let from = try #require(project.timelines[t].layers.firstIndex { $0.id == placed.layerID })
        let c = try #require(project.timelines[t].layers[from].clips.firstIndex { $0.id == placed.clipID })
        var clip = project.timelines[t].layers[from].clips.remove(at: c)
        clip.startOffset = CMTime(value: CMTimeValue(seconds), timescale: 1)
        if project.timelines[t].layers[from].clips.isEmpty { project.timelines[t].layers.remove(at: from) }
        let to = try #require(project.timelines[t].layers.lastIndex { $0.kind == .video && !$0.clips.isEmpty })
        project.timelines[t].layers[to].clips.append(clip)
    }

    private func measure(_ name: String, package: URL) async throws {
        for round in 1...(Int(Self.environment["OPENING_ROUNDS"] ?? "") ?? 3) {
            try await open(name, round: round, package: package)
        }
        // Its parts, alone.
        var start = CACurrentMediaTime()
        let project = try await ProjectStore.load(from: package).project
        let loaded = CACurrentMediaTime() - start
        start = CACurrentMediaTime()
        _ = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID, forPreview: true)
        Self.say(String(
            format: "%@, alone: read the package %.0f ms, build the composition %.0f ms", name, loaded * 1000,
            (CACurrentMediaTime() - start) * 1000
        ))
    }

    private func open(_ name: String, round: Int, package: URL) async throws {
        let session = ProjectSession(), playback = PlaybackModel()
        let bounds = CGRect(x: 0, y: 0, width: 1500, height: 900)
        let host = NSHostingView(rootView: Host(session: session, playback: playback).frame(width: bounds.width, height: bounds.height))
        host.frame = bounds
        let window = NSWindow(contentRect: bounds, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        NSApplication.shared.setActivationPolicy(.accessory)
        window.makeKeyAndOrderFront(nil)

        // The longest the main thread was away from the loop below, and when.
        var longest = (took: 0.0, at: 0.0), asked = CACurrentMediaTime()
        func watch(for seconds: Double, until done: () -> Bool = { false }) async {
            let end = CACurrentMediaTime() + seconds
            var last = CACurrentMediaTime()
            while CACurrentMediaTime() < end, !done() {
                try? await Task.sleep(for: .milliseconds(1)) // real time: a benchmark: watches the window as it goes
                autoreleasepool {
                    host.layoutSubtreeIfNeeded()
                    host.displayIfNeeded()
                }
                let now = CACurrentMediaTime()
                if now - last > longest.took { longest = (now - last, last - asked) }
                last = now
            }
        }
        // The empty window, as a launch or Open shows first.
        await watch(for: 1)
        longest = (0, 0)
        asked = CACurrentMediaTime()
        let before = playback.display.buffer
        var opened: Double?, swapped: Double?
        let opening = Task {
            let isOpen = await session.open(package)
            opened = CACurrentMediaTime() - asked
            return isOpen
        }
        await watch(for: 60) {
            if swapped == nil, playback.player.currentItem != nil { swapped = CACurrentMediaTime() - asked }
            return opened != nil && playback.display.buffer !== before
        }
        let pictured = CACurrentMediaTime() - asked, stall = longest
        #expect(await opening.value)
        #expect(playback.display.buffer !== before, "No picture came within a minute")
        longest = (0, 0)
        // What opening does late.
        await watch(for: 4)
        Self.say(String(
            format: "%@, round %d: first picture %.0f ms after asking; project in the editor %.0f, player given its item %.0f; "
                + "longest stall %.0f ms, at %.0f; in the 4 s after, %.0f ms, at %.0f",
            name, round, pictured * 1000, (opened ?? 0) * 1000, (swapped ?? 0) * 1000,
            stall.took * 1000, stall.at * 1000, longest.took * 1000, longest.at * 1000
        ))
        playback.pause()
        playback.clearItem()
        session.close()
        window.contentView = nil
        window.orderOut(nil)
    }
}
}
