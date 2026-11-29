import AVFoundation
import Foundation
import os
import Testing
@testable import AnimationMeetsVideo

/// F138's stall on its own: one of `FrameIdentityTests`' export
/// compositions read in order many times, several at once, as the stalls
/// beside the whole suite read it. Each read runs on a thread of its own
/// and counts as stalled when no frame comes for `F138_STALL` seconds
/// (20); it is then cancelled from another thread, to learn whether that
/// lets the blocked read go.
///
/// Runs only with `F138_REPRO` set:
///
///     F138_REPRO=1 swift test --filter ExportStallReproTests
///
/// `F138_READS` (60) reads in all, `F138_WIDTH` (4) at once, of the case
/// `F138_CASE` names by its description ("24 on 24.000 at -37.5%", whose
/// video runs 21 µs past its last frame; about one read in fourteen
/// stalls). `F138_FRESH_ASSET` and `F138_SDR_EXPORT` work as in
/// `FrameIdentityTests`; `F138_NO_PASSTHROUGH` draws every frame,
/// `F138_MIX` adds a drawn copy of the clip after it, and `F138_CANCEL=0`
/// leaves a stalled read blocked rather than cancelling it, which has
/// crashed the process. Results are in code-review-notes.md, F138.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["F138_REPRO"] != nil))
struct ExportStallReproTests {
    struct Outcome: Sendable {
        var number: Int
        var frames: Int
        var seconds: Double
        var stalled = false
        /// For a stalled read: its status before it was cancelled, and
        /// whether cancelling let the blocked read return.
        var statusAtStall: AVAssetReader.Status?
        var freedByCancel: Bool?
    }

    @Test func readsOfAnExportCompositionAllFinish() async throws {
        let environment = ProcessInfo.processInfo.environment
        let reads = Int(environment["F138_READS"] ?? "") ?? 60
        let width = Int(environment["F138_WIDTH"] ?? "") ?? 4
        let stall = Double(environment["F138_STALL"] ?? "") ?? 20
        let wanted = environment["F138_CASE"] ?? "24 on 24.000 at -37.5%"
        let testCase = try #require(FrameIdentityTests.cases.first { $0.testDescription == wanted })
        let source = try #require(FrameIdentityTests.sources[testCase.source])
        let movie = try await FrameIdentityTests.Fixtures.shared.movie(testCase.source, source)
        let file = try await FrameIdentityTests.FileFacts.read(movie)
        var made = try FrameIdentityTests.project(for: testCase, movie: movie, file: file)
        // `F138_MIX`: the clip again after itself at half opacity, so a
        // stretch passed through is followed by one drawn, each many
        // frames long.
        if environment["F138_MIX"] != nil {
            let first = made.timelines[0].layers[0].clips[0]
            var again = first
            again.id = UUID()
            again.startOffset = first.endOffset
            made.timelines[0].layers[0].clips.append(again)
            made.setOpacity(50, ofClip: again.id, in: made.rootTimelineID)
        }
        let project = made
        Self.log("\(reads) reads of [\(wanted)], \(width) at once, stalled after \(stall) s; fresh assets \(FrameIdentityTests.freshAssets), BGRA export \(FrameIdentityTests.sdrExport)")

        let outcomes = try await withThrowingTaskGroup(of: Outcome.self) { group in
            var next = 0
            var outcomes: [Outcome] = []
            while next < min(width, reads) {
                let number = next
                group.addTask { try await Self.read(project, movie: movie, number: number, stall: stall) }
                next += 1
            }
            while let outcome = try await group.next() {
                outcomes.append(outcome)
                if next < reads {
                    let number = next
                    group.addTask { try await Self.read(project, movie: movie, number: number, stall: stall) }
                    next += 1
                }
            }
            return outcomes
        }

        let stalled = outcomes.filter(\.stalled)
        let frames = Set(outcomes.filter { !$0.stalled }.map(\.frames))
        Self.log("""
            done: \(outcomes.count) reads, \(stalled.count) stalled, \(stalled.filter { $0.freedByCancel == true }.count) of them let go by cancelling; \
            frames per finished read \(frames.sorted()); \(CompositorCensus.report())
            """)
        #expect(stalled.isEmpty, "\(stalled.count) of \(outcomes.count) reads stalled: \(stalled.map(\.number))")
    }

    /// One read of the case's export composition, built afresh as an
    /// export builds it.
    static func read(_ project: EditingProject, movie: URL, number: Int, stall: Double) async throws -> Outcome {
        if FrameIdentityTests.freshAssets { await MediaTrackCache.shared.forget(MediaFile.readableURL(for: movie)) }
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        if FrameIdentityTests.sdrExport { composed.videoComposition?.customVideoCompositorClass = SDRLayeredCompositor.self }
        if let videoComposition = composed.videoComposition {
            if drawsEveryFrame {
                videoComposition.instructions = videoComposition.instructions.map { instruction in
                    guard let layered = instruction as? LayeredInstruction else { return instruction }
                    return LayeredInstruction(
                        timeRange: layered.timeRange, clips: layered.clips, passthrough: kCMPersistentTrackID_Invalid,
                        renderSize: layered.renderSize, colorSpace: layered.colorSpace, canvasMargin: layered.canvasMargin,
                        meter: layered.meter, options: layered.options, capture: layered.capture, keeping: layered.keeping,
                        background: layered.background, decodedOnly: layered.decodedOnly, mattes: layered.mattes
                    )
                }
            }
            if number == 0 {
                let instructions = videoComposition.instructions
                let drawn = instructions.filter { $0.passthroughTrackID == kCMPersistentTrackID_Invalid }
                func exact(_ time: CMTime) -> String { "\(time.value)/\(time.timescale)" }
                let ranges = instructions.prefix(8).map {
                    "\($0.passthroughTrackID == kCMPersistentTrackID_Invalid ? "drawn" : "passed") \(exact($0.timeRange.start))+\(exact($0.timeRange.duration))"
                }
                log("""
                    export composition: \(instructions.count) instructions, \(instructions.count - drawn.count) passed through: \
                    \(ranges.joined(separator: ", ")); composition \(exact(composed.composition.duration)), frame \(exact(videoComposition.frameDuration))
                    """)
            }
        }
        let tracks = try await composed.composition.loadTracks(withMediaType: .video)
        let reader = try AVAssetReader(asset: composed.composition)
        let output = AVAssetReaderVideoCompositionOutput(
            videoTracks: tracks, videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        )
        output.videoComposition = composed.videoComposition
        reader.add(output)
        try #require(reader.startReading())

        let progress = ReadProgress()
        // The thread keeps the reader too: a stalled read left blocked
        // outlives this function.
        let handed = Unchecked(value: (reader, output))
        // Not on the cooperative pool: the read blocks its thread.
        Thread {
            let (reader, output) = handed.value
            while output.copyNextSampleBuffer() != nil { progress.gotFrame() }
            progress.finish()
            withExtendedLifetime(reader) {}
        }.start()

        let began = ContinuousClock.now
        func seconds() -> Double { Double((ContinuousClock.now - began).components.seconds) }
        while true {
            try await Task.sleep(for: .milliseconds(200))
            let state = progress.state
            if state.done {
                return Outcome(number: number, frames: state.frames, seconds: seconds())
            }
            guard state.quietSeconds > stall else { continue }
            let status = reader.status
            log("read \(number) stalled after \(state.frames) frames, status \(status.rawValue); \(CompositorCensus.report())")
            // Cancelling a reader blocked in `copyNextSampleBuffer` crashed
            // once, just after the blocked call woke; `F138_CANCEL=0`
            // leaves a stalled read blocked instead.
            guard cancelsStalls else {
                return Outcome(number: number, frames: state.frames, seconds: seconds(), stalled: true, statusAtStall: status)
            }
            reader.cancelReading()
            for _ in 0..<25 where !progress.state.done {
                try await Task.sleep(for: .milliseconds(200))
            }
            let freed = progress.state.done
            log("read \(number) \(freed ? "let go" : "still blocked") 5 s after cancelling; status \(reader.status.rawValue)")
            return Outcome(number: number, frames: state.frames, seconds: seconds(), stalled: true, statusAtStall: status, freedByCancel: freed)
        }
    }

    static let cancelsStalls = ProcessInfo.processInfo.environment["F138_CANCEL"] != "0"
    /// `F138_NO_PASSTHROUGH`: every instruction drawn by the compositor,
    /// none passed through.
    static let drawsEveryFrame = ProcessInfo.processInfo.environment["F138_NO_PASSTHROUGH"] != nil

    static func log(_ line: String) {
        FileHandle.standardError.write(Data("F138 repro \(line)\n".utf8))
    }
}

/// Frames a read has had, when it last had one, and whether it ended.
private final class ReadProgress: Sendable {
    private let state_ = OSAllocatedUnfairLock(initialState: (frames: 0, last: ContinuousClock.now, done: false))

    func gotFrame() {
        state_.withLock {
            $0.frames += 1
            $0.last = .now
        }
    }

    func finish() {
        state_.withLock { $0.done = true }
    }

    var state: (frames: Int, quietSeconds: Double, done: Bool) {
        state_.withLock { state in
            let quiet = ContinuousClock.now - state.last
            return (state.frames, Double(quiet.components.seconds) + Double(quiet.components.attoseconds) / 1e18, state.done)
        }
    }
}

private struct Unchecked<Value>: @unchecked Sendable {
    let value: Value
}
