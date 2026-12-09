import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// What `SubjectMaskMaker` makes mattes for, and how it makes them.
@MainActor
@Suite struct SubjectMaskMakerTests {
    private func store() -> SubjectMaskStore {
        SubjectMaskStore(root: FileManager.default.temporaryDirectory.appending(path: "amv-subject-store-\(UUID().uuidString)"))
    }

    @Test func wantsTheFootageOfClipsWithTheEffectOnly() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let plain = try await fixture.addClip(luma: 100)
        let masked = try await fixture.addClip(luma: 200)
        #expect(SubjectMaskMaker.stretches(in: fixture.project).isEmpty)

        fixture.project.editClip(masked.clipID, in: fixture.timelineID) { $0.effects = [Effect(kind: .subjectMask)] }
        let wanted = SubjectMaskMaker.stretches(in: fixture.project)
        #expect(wanted.count == 1)
        #expect(wanted.first?.url == url(of: masked.clipID, in: fixture))
        // The whole file, with no scenes found, at the file's own rate.
        #expect(abs((wanted.first?.range.duration.seconds ?? 0) - 2) < 0.01)
        #expect(abs((wanted.first?.frameSeconds ?? 0) - 1.0 / 24) < 1e-9)

        var off = Effect(kind: .subjectMask)
        off.enabled = false
        fixture.project.editClip(masked.clipID, in: fixture.timelineID) { $0.effects = [off] }
        #expect(SubjectMaskMaker.stretches(in: fixture.project).isEmpty)
        _ = plain
    }

    @Test func onAnAdjustmentClipWantsTheFootageItReaches() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let lower = try await fixture.addClip(luma: 100)
        let upper = try await fixture.addClip(luma: 200)
        let added = fixture.project.addAdjustmentLayer(to: fixture.timelineID)
        let adjustment = try #require(added)
        fixture.project.editClip(adjustment.clipID, in: fixture.timelineID) { $0.effects = [Effect(kind: .subjectMask)] }
        #expect(Set(SubjectMaskMaker.stretches(in: fixture.project).map(\.url))
            == [url(of: lower.clipID, in: fixture), url(of: upper.clipID, in: fixture)])

        // Reaching only the layer just below it.
        fixture.project.setReach(ofClip: adjustment.clipID, in: fixture.timelineID, toLayer: upper.layerID)
        #expect(SubjectMaskMaker.stretches(in: fixture.project).map(\.url) == [url(of: upper.clipID, in: fixture)])
    }

    /// Vision finds no subject in a flat gray movie, so each frame's matte
    /// is empty; but each frame has one, numbered as the compositor counts.
    @Test func makesAMatteForEveryFrameOfTheStretch() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let clip = try await fixture.addClip(luma: 128, frames: 12)
        fixture.project.editClip(clip.clipID, in: fixture.timelineID) { $0.effects = [Effect(kind: .subjectMask)] }
        let stretch = try #require(SubjectMaskMaker.stretches(in: fixture.project).first)
        let store = store()
        defer { try? FileManager.default.removeItem(at: store.root) }

        try await SubjectMaskMaker.make(stretch, into: store) { _ in }
        #expect(store.frames(of: stretch.url) == Set(0..<12))
        let matte = try #require(store.matte(of: stretch.url, frame: 5))
        #expect(matte.width == 128 && matte.height == 72)
        // How each came by its matte, for the hard frames: Vision found
        // nothing in any, so all are unsure.
        let outcomes = store.outcomes(of: stretch.url)
        #expect(Set(outcomes.keys) == Set(0..<12))
        #expect(outcomes.values.allSatisfy { $0 == SubjectMasker.Outcome.unsure.rawValue })
    }

    @Test func makesWhatIsMissingAndThenIsSettled() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let clip = try await fixture.addClip(luma: 128, frames: 6)
        fixture.project.editClip(clip.clipID, in: fixture.timelineID) { $0.effects = [Effect(kind: .subjectMask)] }
        let store = store()
        defer { try? FileManager.default.removeItem(at: store.root) }
        let maker = SubjectMaskMaker(store: store)
        let made = MadeCount()
        maker.make = { stretch, store, _ in
            made.add()
            try store.write(SubjectMatte(width: 4, height: 4, values: .init(repeating: 255, count: 16)), of: stretch.url, frame: 0)
        }

        maker.update(project: fixture.project)
        #expect(!maker.isSettled)
        try await waitUntil("the stretch is made") { maker.version == 1 }
        #expect(maker.isSettled)
        // Made once: the store says so, to this maker and the next.
        maker.update(project: fixture.project)
        let next = SubjectMaskMaker(store: store)
        next.update(project: fixture.project)
        #expect(next.isSettled)
        #expect(made.value == 1)
    }

    @Test func anExportWaitsForTheMattes() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let clip = try await fixture.addClip(luma: 128, frames: 6)
        fixture.project.editClip(clip.clipID, in: fixture.timelineID) { $0.effects = [Effect(kind: .subjectMask)] }
        let store = store()
        defer { try? FileManager.default.removeItem(at: store.root) }
        let maker = SubjectMaskMaker(store: store)
        maker.make = { stretch, store, _ in
            try store.write(SubjectMatte(width: 4, height: 4, values: .init(repeating: 255, count: 16)), of: stretch.url, frame: 0)
        }
        // Playing holds back the background, not an export.
        maker.setPlaying(true)
        try await maker.makeAll(for: fixture.project)
        #expect(maker.isSettled)
    }

    private func url(of clipID: UUID, in fixture: DrawingFixture) -> URL? {
        guard let clip = fixture.project.clipAndLayer(clipID, in: fixture.timelineID)?.clip,
              case .media(let assetID) = clip.source
        else { return nil }
        return fixture.project.mediaClip(id: assetID)?.url?.standardizedFileURL
    }
}

private final class MadeCount: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}
