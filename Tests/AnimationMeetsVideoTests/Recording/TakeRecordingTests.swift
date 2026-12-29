import AppKit
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// A take from Record to its Sound layer (`TakeRecording`), with a
/// stand-in for the microphone and a package in the temporary folder.
@MainActor
@Suite(.serialized) struct TakeRecordingTests {
    /// What a take is recorded against, and what it put there.
    @MainActor
    private final class Stage {
        let timelineID = UUID()
        let playback = PlaybackModel()
        let window = NSWindow()
        let package = FileManager.default.temporaryDirectory.appending(path: "amv-take-\(UUID().uuidString).amv", directoryHint: .isDirectory)
        var added: [(name: String, start: CMTime, timelineID: UUID)] = []

        init() throws { try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true) }

        var place: TakeRecording.Place {
            TakeRecording.Place(timelineID: timelineID, playback: playback, window: window, packageURL: { [package] in package }) { [unowned self] in
                added.append((name: $0.name, start: $1, timelineID: $2))
            }
        }

        func cleanUp() { try? FileManager.default.removeItem(at: package) }
    }

    private func recording(delivers: Bool = true, allowed: Bool = true) -> TakeRecording {
        let recorder = AudioRecorder()
        recorder.makeCapture = { _ in StandInCapture(delivers: delivers) }
        recorder.microphoneAllowed = { allowed }
        return TakeRecording(recorder: recorder)
    }

    private let start = CMTime(value: 5, timescale: 1)

    @Test func aTakeHoldsTheTimelineAndLandsWhereItBegan() async throws {
        let stage = try Stage(), take = recording()
        defer { stage.cleanUp() }
        take.isShown = true
        await take.start(.input(uid: nil), playing: true, from: start, in: stage.place)
        #expect(take.recorder.isRecording && take.error == nil)
        #expect(stage.playback.loop.isSuspended && stage.playback.holdsSkimming)
        // Closing its window finds it.
        #expect(TakesUnderWay.recording(in: stage.window).count == 1)

        await take.stopAndKeep()
        #expect(TakesUnderWay.recording(in: stage.window).isEmpty)
        #expect(!stage.playback.loop.isSuspended && !stage.playback.holdsSkimming)
        #expect(stage.added.count == 1)
        let added = try #require(stage.added.first)
        #expect(added.start == start && added.timelineID == stage.timelineID)
        #expect(added.name.hasPrefix("Recording "))
        #expect(!take.isInUse && take.error == nil)
    }

    /// Closing a window, or quitting, keeps the take though the timeline
    /// it was recorded from is gone.
    @Test func closingItsWindowKeepsTheTake() async throws {
        let stage = try Stage()
        defer { stage.cleanUp() }
        await recording().start(.input(uid: nil), playing: false, from: start, in: stage.place)
        await TakesUnderWay.stopAndKeep(TakesUnderWay.recording(in: stage.window))
        #expect(stage.added.count == 1)
        #expect(TakesUnderWay.recording(in: stage.window).isEmpty)
    }

    @Test func aTakeRefusedLetsTheTimelineGoAndSaysWhy() async throws {
        let stage = try Stage(), take = recording(allowed: false)
        defer { stage.cleanUp() }
        await take.start(.input(uid: nil), playing: true, from: start, in: stage.place)
        #expect(!take.recorder.isRecording && take.error != nil)
        #expect(!stage.playback.loop.isSuspended && !stage.playback.holdsSkimming)
        #expect(TakesUnderWay.recording(in: stage.window).isEmpty)
    }

    /// The popover may have been closed meanwhile.
    @Test func aTakeWithNothingInItOpensThePopoverToSaySo() async throws {
        let stage = try Stage(), take = recording(delivers: false)
        defer { stage.cleanUp() }
        await take.start(.input(uid: nil), playing: false, from: start, in: stage.place)
        await take.stopAndKeep()
        #expect(stage.added.isEmpty)
        #expect(take.isShown && take.error != nil && !take.isSaving)
        #expect(!stage.playback.holdsSkimming)
    }
}
