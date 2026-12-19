import AppKit
import AVFoundation
import CoreMedia
import Foundation
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// Whether background work gets done around playback, and stays out of
/// its way: a project of one long 1080p take, which is copied to ProRes
/// whole (`ViewerCopies`), in the editor in a panel that doesn't take
/// the focus.
///
/// - `alone`: how long the copy takes with nothing else going on.
/// - `rhythm`: playing `BACKGROUND_PLAY` seconds (4) out of every
///   `BACKGROUND_EVERY` (10), as editing goes: how long until the copy
///   is made, if within `BACKGROUND_LIMIT` seconds (240).
/// - `matte`: the take under a Subject Mask. Once copied, its matte is
///   made; 6 s are played 5 s into making it, and 6 s once it's made
///   (or after `BACKGROUND_LIMIT` seconds):
///   the share of frames shown and the longest wait between two, each
///   time. Set `BACKGROUND_TAKE_SECONDS` (170) lower to see it made.
///
/// - `edit`: an effect's value changed over and over, as typing it does,
///   then the playhead stepped, while the copy is made and again once it
///   is: what each takes on the main thread, and how soon its picture
///   shows. Once copied, steps read the copy, so compare the edits.
///
/// Runs only with `BACKGROUND_YIELD` set: `all`, or cases separated by
/// commas. Run it alone, in a release build, with the display awake:
///
///     BACKGROUND_YIELD=all swift test -c release -Xswiftc -enable-testing --filter BackgroundYieldProbe
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["BACKGROUND_YIELD"] != nil))
struct BackgroundYieldProbe {
    private static let environment = ProcessInfo.processInfo.environment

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

    private static func say(_ row: String) {
        print("BackgroundYieldProbe: \(row)")
        fflush(stdout)
    }

    /// The copies listed as made in the package.
    private static func copiesMade(in package: URL) -> Int {
        let index = ViewerCopies.folder(in: package).appending(path: "index.json")
        guard let data = try? Data(contentsOf: index),
              let list = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return 0 }
        return list.count
    }

    @Test func run() async throws {
        let wanted = Set((Self.environment["BACKGROUND_YIELD"] ?? "all").split(separator: ",").map(String.init))
        func runs(_ name: String) -> Bool { wanted.contains("all") || wanted.contains(name) }
        try #require(CGDisplayIsAsleep(CGMainDisplayID()) == 0, "The display is asleep: wake it first (caffeinate -u -t 5)")
        let awake = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "BackgroundYieldProbe")
        defer { ProcessInfo.processInfo.endActivity(awake) }
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-yield-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        await EffectPackageStore.installAtLaunch(from: nil)

        let seconds = Int(Self.environment["BACKGROUND_TAKE_SECONDS"] ?? "") ?? 170
        let take = root.appending(path: "take.mov")
        try await PlaybackBenchmark.writeFootage(
            to: take, size: CGSize(width: 1920, height: 1080), codec: .h264, seed: 3, seconds: seconds
        )
        Self.say("a take of \(seconds) s written")
        for name in ["alone", "rhythm", "matte", "edit"] where runs(name) {
            let package = root.appending(path: "\(name).amv", directoryHint: .isDirectory)
            try ProjectStore.preparePackage(at: package)
            let media = package.appending(path: "Media", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
            let url = media.appending(path: "take.mov")
            try FileManager.default.copyItem(at: take, to: url)
            var project = EditingProject.empty
            let clip = try await MediaImporter.importClip(at: url, packageURL: package)
            let imported = project.importClip(clip, intoTimeline: project.rootTimelineID)
            let placed = try #require(imported)
            if name == "matte" {
                project.editClip(placed.clipID, in: project.rootTimelineID) { $0.effects = [Effect(kind: .subjectMask)] }
            }
            if name == "edit" { _ = project.addEffect(.color, toClip: placed.clipID, in: project.rootTimelineID) }
            // Mattes are kept in the person's Caches folder.
            defer { SubjectMaskStore.shared.remove(url) }
            try await ProjectStore.save(project, to: package)
            try await measure(name, package: package)
        }
    }

    /// Turns of 20 edits and 20 steps of the playhead, for `seconds` or
    /// until `done`, and how long they took.
    private func edit(
        _ what: String, _ session: ProjectSession, _ playback: PlaybackModel, _ host: NSView, for seconds: Double, until done: () -> Bool
    ) async throws {
        let state = session.projectState
        let t = state.value.rootTimelineID
        let clip = try #require(state.value.timeline(id: t)?.layers.flatMap(\.clips).first)
        let effect = try #require(clip.effects.first { $0.kind == .color })
        // By kind of step: the main thread's time, and the picture's.
        var main: [[Double]] = [[], []], shown: [[Double]] = [[], []]
        var late = [0, 0]
        var step = 0
        let end = CACurrentMediaTime() + seconds
        while CACurrentMediaTime() < end, !done() {
            let kind = (step / 20) % 2
            let last = playback.display.buffer
            let begun = CACurrentMediaTime()
            if kind == 0 {
                state.value.editEffect(effect.id, ofClip: clip.id, in: t) { effect in
                    guard let index = effect.controls.firstIndex(where: { $0.kind == .exposure }) else { return }
                    effect.controls[index].number.set(ComponentValue(values: [Double(step % 50) / 100 + 0.01]), at: clip.trimStart)
                }
            } else {
                playback.jump(to: CMTime(value: CMTimeValue(24 + step % 600), timescale: 24))
            }
            await Task.yield()
            autoreleasepool {
                RunLoop.main.run(until: Date())
                host.layoutSubtreeIfNeeded()
                host.displayIfNeeded()
            }
            main[kind].append((CACurrentMediaTime() - begun) * 1000)
            while playback.display.buffer === last, CACurrentMediaTime() - begun < 1 {
                try? await Task.sleep(for: .milliseconds(1)) // real time: a probe: watches the viewer as it goes
            }
            if playback.display.buffer === last { late[kind] += 1 } else { shown[kind].append((CACurrentMediaTime() - begun) * 1000) }
            step += 1
        }
        for (kind, name) in ["edit", "step"].enumerated() {
            func row(_ times: [Double]) -> String {
                let sorted = times.sorted()
                guard let longest = sorted.last else { return "none" }
                return String(format: "%.1f / %.1f / %.1f", sorted[sorted.count / 2], sorted[min(sorted.count - 1, sorted.count * 9 / 10)], longest)
            }
            Self.say("\(name), \(what): \(main[kind].count) of them, main thread \(row(main[kind])) ms, picture after \(row(shown[kind])) ms"
                + " (median / p90 / longest), \(late[kind]) not within 1 s")
        }
    }

    private func measure(_ name: String, package: URL) async throws {
        let session = ProjectSession(), playback = PlaybackModel()
        let bounds = CGRect(x: 0, y: 0, width: 1500, height: 900)
        let host = NSHostingView(rootView: Host(session: session, playback: playback).frame(width: bounds.width, height: bounds.height))
        host.frame = bounds
        let window = NSPanel(contentRect: bounds, styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        window.orderFrontRegardless()
        defer {
            playback.clearItem()
            session.close()
            window.contentView = nil
            window.orderOut(nil)
        }
        func look(for seconds: Double, until done: () -> Bool = { false }) async {
            let end = CACurrentMediaTime() + seconds
            while CACurrentMediaTime() < end, !done() {
                try? await Task.sleep(for: .milliseconds(5)) // real time: a probe: keeps the window drawn as it goes
                autoreleasepool {
                    host.layoutSubtreeIfNeeded()
                    host.displayIfNeeded()
                }
            }
        }
        let opened = await session.open(package)
        try #require(opened)
        let start = CACurrentMediaTime()
        let limit = Double(Self.environment["BACKGROUND_LIMIT"] ?? "") ?? 240
        let made = { Self.copiesMade(in: package) > 0 }
        switch name {
        case "alone":
            await look(for: limit, until: made)
        case "edit":
            await look(for: 1.5)
            try await edit("while the copy is made", session, playback, host, for: limit, until: made)
            Self.say(made()
                ? String(format: "edit: the copy was made within %.1f s of opening", CACurrentMediaTime() - start) : "edit: no copy made")
            // Until what follows the copy is done too.
            await look(for: 15)
            try await edit("with nothing behind", session, playback, host, for: 10, until: { false })
            return
        case "matte":
            await look(for: limit, until: made)
            try #require(made(), "no copy within \(limit) s")
            let url = package.appending(path: "Media/take.mov")
            let store = SubjectMaskStore.shared
            func matteFrames() -> Int {
                guard let folder = store.folder(for: url),
                      let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return 0 }
                return names.filter { $0.hasSuffix(".png") && !$0.hasPrefix(".") }.count
            }
            func matteMade() -> Bool {
                guard let folder = store.folder(for: url),
                      let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return false }
                return names.contains { $0.hasPrefix("made-") }
            }
            // Made right after the copy, in two passes: its files come in
            // the second.
            await look(for: 5)
            func play(_ what: String) async {
                playback.jump(to: .zero)
                await look(for: 1)
                var shown: [Double] = []
                var last = playback.display.buffer
                let before = matteFrames()
                playback.togglePlayback()
                let begun = CACurrentMediaTime()
                while CACurrentMediaTime() - begun < 6 {
                    try? await Task.sleep(for: .milliseconds(1)) // real time: a probe: watches the viewer as it goes
                    if playback.display.buffer !== last {
                        last = playback.display.buffer
                        shown.append(CACurrentMediaTime())
                    }
                }
                _ = playback.pause()
                let waits = zip(shown, shown.dropFirst()).map { $1 - $0 }
                let span = (shown.last ?? 0) - (shown.first ?? 0)
                Self.say(String(
                    format: "matte, %@: %.0f%% of frames shown, longest wait %.0f ms; %d matte frames made meanwhile",
                    what, span > 0 ? Double(shown.count - 1) / (span * 24) * 100 : 0, (waits.max() ?? 0) * 1000,
                    matteFrames() - before
                ))
            }
            await play("playing while the matte is made")
            let matteStart = CACurrentMediaTime()
            await look(for: limit, until: matteMade)
            Self.say(String(format: "matte: %@ %.0f s later, %d frames", matteMade() ? "made" : "not made", CACurrentMediaTime() - matteStart, matteFrames()))
            await play(matteMade() ? "playing with nothing behind" : "playing again, the matte still being made")
            return
        default:
            let play = Double(Self.environment["BACKGROUND_PLAY"] ?? "") ?? 4
            let every = Double(Self.environment["BACKGROUND_EVERY"] ?? "") ?? 10
            var plays = 0
            while CACurrentMediaTime() - start < limit, !made() {
                await look(for: every - play, until: made)
                guard !made() else { break }
                playback.togglePlayback()
                plays += 1
                await look(for: play)
                _ = playback.pause()
                // Back to where it began, as a person trying a moment again.
                playback.jump(to: .zero)
            }
            Self.say("\(name): played \(plays) times, \(play) s in every \(every)")
        }
        let took = CACurrentMediaTime() - start
        Self.say(made()
            ? String(format: "%@: the copy was made %.1f s after opening", name, took)
            : String(format: "%@: no copy within %.0f s", name, took))
    }
}
