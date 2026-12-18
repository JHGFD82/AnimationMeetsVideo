import AppKit
import AVFoundation
import CoreMedia
import Foundation
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// A long session in the editor, made quick: `LONG_SESSION` rounds (60)
/// of an edit to a clip under a look, a pause long enough for background
/// renders, scrubbing, a few seconds of play, and now and then undo and
/// redo or another song tried under a Waveform layer, in place of the
/// last. Every few rounds it says
/// how much memory the process holds and how much `Cache/Renders`,
/// `Cache/ViewerCopies` and the sound copies take, then what a memory
/// warning and closing the project give back. Nothing is asserted but
/// that the session ran; the rows are what to read.
///
/// The window is a panel in a corner, which doesn't take the focus. Run it
/// alone, in a release build, with the display awake:
///
///     LONG_SESSION=60 swift test -c release -Xswiftc -enable-testing --filter LongSessionProbe
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["LONG_SESSION"] != nil))
struct LongSessionProbe {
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
        print("LongSessionProbe: \(row)")
        fflush(stdout)
    }

    /// The memory the process holds now, in MB, as Activity Monitor counts it.
    private static var footprint: Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint >> 20) : -1
    }

    /// What the memory is, by kind, from `footprint`: the largest kinds.
    private static func breakdown() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/footprint")
        process.arguments = ["\(ProcessInfo.processInfo.processIdentifier)"]
        let pipe = Pipe()
        process.standardOutput = pipe
        guard (try? process.run()) != nil else { return }
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        for line in text.split(separator: "\n").prefix(22) { say("  \(line)") }
        // And which objects the heap's memory is, largest first.
        let heap = Process()
        heap.executableURL = URL(fileURLWithPath: "/usr/bin/heap")
        heap.arguments = ["-s", "\(ProcessInfo.processInfo.processIdentifier)"]
        let heapPipe = Pipe()
        heap.standardOutput = heapPipe
        guard (try? heap.run()) != nil else { return }
        let heapText = String(decoding: heapPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        heap.waitUntilExit()
        let rows = heapText.split(separator: "\n")
        let start = rows.firstIndex { $0.contains("COUNT") && $0.contains("BYTES") } ?? 0
        for line in rows[start...].prefix(25) { say("  \(line)") }
    }

    /// The files in `folder` and their size in MB.
    private static func size(of folder: URL) -> (files: Int, megabytes: Int) {
        let urls = (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])?.allObjects as? [URL]) ?? []
        let bytes = urls.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return (urls.count, bytes >> 20)
    }

    /// A song of `minutes`, stereo AAC at 48 kHz: a chord that changes.
    private static func writeSong(to url: URL, minutes: Double, seed: Int) throws {
        let rate = 48_000.0, frames = Int(minutes * 60 * rate)
        let file = try AVAudioFile(
            forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2]
        )
        let format = file.processingFormat
        let chunk = 48_000
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(chunk)))
        var done = 0
        while done < frames {
            let count = min(chunk, frames - done)
            buffer.frameLength = AVAudioFrameCount(count)
            let root = 110 * pow(2, Double((done / chunk + seed) % 12) / 12)
            for channel in 0..<2 {
                let samples = try #require(buffer.floatChannelData)[channel]
                for index in 0..<count {
                    let t = Double(done + index) / rate
                    samples[index] = Float(0.2 * sin(2 * .pi * root * t) + 0.1 * sin(2 * .pi * root * 1.5 * t))
                }
            }
            try file.write(from: buffer)
            done += count
        }
    }

    @Test func run() async throws {
        let rounds = Int(ProcessInfo.processInfo.environment["LONG_SESSION"] ?? "") ?? 60
        try #require(CGDisplayIsAsleep(CGMainDisplayID()) == 0, "The display is asleep: wake it first (caffeinate -u -t 5)")
        let awake = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "LongSessionProbe")
        defer { ProcessInfo.processInfo.endActivity(awake) }
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-session-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // The songs' decoded copies are in the person's Caches folder, about
        // 170 MB each: gone with the songs, as the app would in a day.
        var songURLs: [URL] = []
        defer {
            for url in songURLs {
                if let name = DecodedSoundCopies.cacheName(for: url) {
                    try? FileManager.default.removeItem(at: StereoProxies.folder.appending(path: name))
                }
            }
            try? FileManager.default.removeItem(at: root)
        }
        await EffectPackageStore.installAtLaunch(from: nil)

        // Twelve shots, every third under Glow, and a song a Waveform hears.
        let package = root.appending(path: "Session.amv", directoryHint: .isDirectory)
        try ProjectStore.preparePackage(at: package)
        let media = package.appending(path: "Media", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        var project = EditingProject.empty
        let t = project.rootTimelineID
        var looked: [UUID] = []
        for index in 0..<12 {
            let url = media.appending(path: "shot-\(index).mov")
            try await PlaybackBenchmark.writeFootage(to: url, size: CGSize(width: 1920, height: 1080), codec: .h264, seed: index + 1)
            let clip = try await MediaImporter.importClip(at: url, packageURL: package)
            let added = project.importClip(clip, intoTimeline: t)
            let placed = try #require(added)
            if index % 3 == 0 {
                _ = project.addEffect(EffectKind(package: "glow"), toClip: placed.clipID, in: t)
                looked.append(placed.clipID)
            }
        }
        let songMinutes = Double(ProcessInfo.processInfo.environment["LONG_SESSION_SONG_MINUTES"] ?? "") ?? 10
        func addSong(_ number: Int, to project: inout EditingProject) async throws {
            let url = media.appending(path: "song-\(number).m4a")
            try Self.writeSong(to: url, minutes: songMinutes, seed: number)
            songURLs.append(url)
            let song = try await MediaImporter.importClip(at: url, packageURL: package)
            project.clips.append(song)
            // In place of the last song tried, as when trying another.
            if let t = project.timelines.firstIndex(where: { $0.id == project.rootTimelineID }) {
                project.timelines[t].layers.removeAll { $0.kind == .music }
            }
            project.putOnMusicLayer([song.id])
        }
        try await addSong(0, to: &project)
        let wave = project.addShapeLayer(.waveform, to: t, duration: CMTime(seconds: 60, preferredTimescale: 600))
        try #require(wave != nil)
        try await ProjectStore.save(project, to: package)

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
            window.contentView = nil
            window.orderOut(nil)
        }
        func look(for seconds: Double) async {
            let end = CACurrentMediaTime() + seconds
            while CACurrentMediaTime() < end {
                try? await Task.sleep(for: .milliseconds(5)) // real time: a probe: keeps the window drawn as it goes
                autoreleasepool {
                    host.layoutSubtreeIfNeeded()
                    host.displayIfNeeded()
                }
            }
        }
        let started = CACurrentMediaTime()
        let opened = await session.open(package)
        try #require(opened)
        await look(for: 5)
        let opened_ = Self.footprint
        func report(_ what: String) {
            let renders = Self.size(of: package.appending(path: "Cache/Renders", directoryHint: .isDirectory))
            let copies = Self.size(of: ViewerCopies.folder(in: package))
            let sound = Self.size(of: StereoProxies.folder)
            Self.say(String(
                format: "%@ (%.0f s): memory %d MB, peak %d; renders %d files %d MB; viewer copies %d MB; sound copies %d MB; "
                    + "sound a Waveform heard %d files %d MB",
                what, CACurrentMediaTime() - started, Self.footprint, ProcessMemory.peakMegabytes, renders.files, renders.megabytes,
                copies.megabytes, sound.megabytes, WaveformAudio.shared.kept.files, WaveformAudio.shared.kept.bytes >> 20
            ))
        }
        report("opened")

        var random = SystemRandomNumberGenerator()
        var songs = 1
        let timelineSeconds = 144.0
        for round in 1...rounds {
            // An edit that changes the renders of a looked-at clip.
            var edited = session.project
            let clip = looked[round % looked.count]
            edited.setOpacity(Double(40 + (round * 7) % 60), ofClip: clip, in: t)
            if round % 8 == 0 {
                try await addSong(songs, to: &edited)
                songs += 1
            }
            session.project = edited
            await look(for: 0.5)
            if round % 4 == 0 {
                session.history.undoManager?.undo()
                await look(for: 0.5)
                session.history.undoManager?.redo()
            }
            // Quiet long enough for a render or two.
            await look(for: 4)
            for _ in 0..<5 {
                playback.jump(to: CMTime(seconds: Double.random(in: 0..<timelineSeconds, using: &random), preferredTimescale: 600))
                await look(for: 0.3)
            }
            playback.togglePlayback()
            await look(for: 2)
            _ = playback.pause()
            if round % 5 == 0 { report("round \(round)") }
        }
        await look(for: 10)
        report("settled")
        Self.breakdown()
        MemoryWatch.shared.memoryIsLow()
        await look(for: 3)
        report("after a memory warning")
        Self.breakdown()
        playback.clearItem()
        session.close()
        window.contentView = nil
        await look(for: 3)
        report("closed")
        Self.say("memory once opened: \(opened_) MB")
    }
}
