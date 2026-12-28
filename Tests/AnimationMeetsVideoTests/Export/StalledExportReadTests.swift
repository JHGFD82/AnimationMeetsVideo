import AVFoundation
import CoreMedia
import Foundation
import os
import Testing
@testable import AnimationMeetsVideo

/// An export's sound read that AVFoundation never ends (F249 in
/// docs/code-review-notes.md) is started over, and otherwise fails or is
/// stopped, rather than hold the export for good. The stall is stood in
/// for: the real one comes too rarely to test with.
struct StalledExportReadTests {
    /// Holds the buffers it is told to until let go.
    private final class Stall: Sendable {
        private let asked = OSAllocatedUnfairLock(initialState: 0)
        private let gate = DispatchSemaphore(value: 0)
        private let holds: @Sendable (Int) -> Bool

        /// `holds` is given how many buffers were asked for so far, over
        /// every reader.
        init(_ holds: @escaping @Sendable (Int) -> Bool) { self.holds = holds }

        var count: Int { asked.withLock { $0 } }

        func copying(_ copy: @escaping ReaderPull.Copy) -> ReaderPull.Copy {
            { output in
                let number = self.asked.withLock { count in
                    count += 1
                    return count
                }
                guard self.holds(number) else { return copy(output) }
                self.gate.wait()
                self.gate.signal()
                return nil
            }
        }

        /// Lets the threads left behind end.
        func letGo() { gate.signal() }
    }

    private struct Read: Sendable {
        var samples: [Float] = []
        var starts: [Int] = []
        var retries = 0
    }

    private static func read(_ mix: TapFreeMix) async throws -> Read {
        try await SampleReading.run { isCancelled in
            var read = Read()
            let report = try mix.read(isCancelled: isCancelled) { left, _, count, start in
                read.samples += UnsafeBufferPointer(start: left, count: count)
                read.starts.append(start)
            }
            read.retries = report.retries
            return read
        }
    }

    /// Six seconds of a tone, ready to be read.
    private static func withMix(_ body: (TapFreeMix) async throws -> Void) async throws {
        let url = try AudioMixSupport.tone(frequency: 440, seconds: 6)
        defer { try? FileManager.default.removeItem(at: url) }
        let (project, _, _) = try AudioMixSupport.project(playing: url, seconds: 6)
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        try await body(try await TapFreeMix.prepare(composed, curves: MixCurves(MixCurves.of(project)), sampleRate: 48_000))
    }

    /// Partway through, it goes on from what was handed over already, the
    /// same to the sample as an unhindered read, with nothing twice.
    @Test func aReadThatStallsPartwayIsStartedOver() async throws {
        try await Self.withMix { mix in
            let whole = try await Self.read(mix)
            #expect(whole.samples.count == 288_000)
            let stall = Stall { $0 == 4 }
            defer { stall.letGo() }
            var stalling = mix
            stalling.patience = .seconds(3)
            stalling.copy = stall.copying(mix.copy)
            let read = try await Self.read(stalling)
            #expect(read.retries >= 1)
            #expect(read.starts == whole.starts)
            #expect(read.samples == whole.samples)
        }
    }

    @Test func aReadThatAlwaysStallsFails() async throws {
        try await Self.withMix { mix in
            let stall = Stall { _ in true }
            defer { stall.letGo() }
            var stalling = mix
            stalling.patience = .milliseconds(300)
            stalling.copy = stall.copying(mix.copy)
            await #expect(throws: CompositionError.self) { _ = try await Self.read(stalling) }
            #expect(stall.count == TapFreeMix.tries)
        }
    }

    /// Stop ends an export whose read is stalled, long before it would be
    /// given up.
    @Test func stoppingEndsAStalledRead() async throws {
        try await Self.withMix { mix in
            let stall = Stall { $0 >= 2 }
            defer { stall.letGo() }
            var stalling = mix
            stalling.patience = .seconds(600)
            stalling.copy = stall.copying(mix.copy)
            let reading = Task { [stalling] in try await Self.read(stalling) }
            try await waitUntil("the read to stall") { stall.count >= 2 }
            reading.cancel()
            await #expect(throws: CancellationError.self) { _ = try await reading.value }
        }
    }
}
