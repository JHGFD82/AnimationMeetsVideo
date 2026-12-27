import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
    /// New Pattern and a pattern's settings, with real events: run with
    /// `UI_EVENTS=1`.
    @Suite(.serialized, .eventsOneAtATime, .enabled(if: EventHarness.isEnabled))
    @MainActor struct PatternInspectorEventTests {
        @Observable final class Model {
            var project = EditingProject.empty
            var made = 0
        }

        private struct Settings: View {
            @Bindable var model: Model
            let id: UUID

            var body: some View {
                InspectorPanel(
                    project: $model.project, timelineID: id, info: nil, timelineClip: nil, playheadTime: .zero, onSeek: { _ in }, onDeleteSelection: {}
                )
            }
        }

        /// Text, Shape and Waveform in the first row of tiles, Pattern and
        /// Solid in the second: a click makes one, in its designer.
        @Test func aTileMakesOneInItsDesigner() async throws {
            let model = Model()
            var designed: [EffectKind] = [], added: [EffectKind] = []
            let list = GeneratorsList(
                onAdd: { added.append($0) }, onDesign: { designed.append($0) }, onNewPattern: { model.made += 1 }, onAddToSelected: nil
            )
            let harness = EventHarness(list, size: CGSize(width: 300, height: 500))
            try await harness.settle()
            try await harness.click(at: CGPoint(x: 55, y: 40))
            #expect(designed == [.text])
            try await harness.click(at: CGPoint(x: 245, y: 40))
            #expect(designed == [.text, .waveform])
            // The second row, a tile's height further down.
            for y in stride(from: 100.0, through: 170, by: 10) where added.isEmpty { try await harness.click(at: CGPoint(x: 150, y: y)) }
            #expect(added == [.solid])
            // The one tile that isn't dragged, so its click is the scroll view's.
            let scrolled = EventHarness(list, size: CGSize(width: 300, height: 500), hearsScrolledTaps: true)
            try await scrolled.settle()
            for y in stride(from: 100.0, through: 170, by: 10) where model.made == 0 { try await scrolled.click(at: CGPoint(x: 55, y: y)) }
            #expect(model.made == 1)
        }

        /// An empty one is filled by a click on a starter, which are then
        /// gone.
        @Test func aStarterIsClicked() async throws {
            let model = Model()
            let made = model.project.addNewPattern(like: model.project.rootTimelineID)
            let id = try #require(made)
            let harness = EventHarness(Settings(model: model, id: id), size: CGSize(width: 340, height: 640), hearsScrolledTaps: true)
            try await harness.settle()
            try await harness.click(at: CGPoint(x: 60, y: 170))
            try await waitUntil("the art") { model.project.timeline(id: id)?.hasClips == true }
            #expect(model.project.timeline(id: id)?.pattern?.arrangement == .layout(.grid))
        }

        /// A click on a tile picks that layout.
        @Test func aLayoutIsClicked() async throws {
            let model = Model()
            var picked: [PatternArrangement] = []
            let made = model.project.addNewPattern(like: model.project.rootTimelineID)
            let id = try #require(made)
            let timeline = try #require(model.project.timeline(id: id))
            let harness = EventHarness(
                PatternLayoutGallery(project: model.project, timeline: timeline, selection: .layout(.grid), time: .zero) { picked.append($0) },
                size: CGSize(width: 520, height: 640)
            )
            try await harness.settle()
            // The second of the first row.
            try await harness.click(at: CGPoint(x: 200, y: 80))
            #expect(picked == [.brick])
        }

        /// And one on a palette picks that.
        @Test func aPaletteIsClicked() async throws {
            let model = Model()
            var picked: [PatternPalette] = []
            let made = model.project.addNewPattern(like: model.project.rootTimelineID)
            let timeline = try #require(made.flatMap { model.project.timeline(id: $0) })
            let harness = EventHarness(
                PatternPaletteGallery(project: model.project, timeline: timeline, selection: nil, time: .zero) { picked.append($0) },
                size: CGSize(width: 520, height: 360)
            )
            try await harness.settle()
            try await harness.click(at: CGPoint(x: 200, y: 80))
            #expect(picked == [.faded])
        }

        /// Its Width is typed as any field's is, and a stopwatch pressed in
        /// the inspector keyframes the pattern, which then has an end.
        @Test func theCellIsSetAndKeyframedThere() async throws {
            let model = Model()
            let made = model.project.addNewPattern(like: model.project.rootTimelineID)
            let id = try #require(made)
            model.project.setLength(ofPattern: id, to: CMTime(value: 1, timescale: 1))
            _ = model.project.addShapeLayer(.ellipse, to: id)
            let harness = EventHarness(Settings(model: model, id: id), size: CGSize(width: 340, height: 640), hearsScrolledTaps: true)
            // The rows above settle as their pictures are drawn.
            try await harness.settle(500)
            let width = { model.project.timeline(id: id)?.pattern?.resolved(at: .zero).cell.width }
            #expect(width() == 480)
            // Scroll bars that always show, as on CI, take some of the width,
            // and the two fields go on a line under their name. The number
            // takes the click, not the rest of its field.
            let isNarrowed = NSScroller.preferredScrollerStyle == .legacy
            try await harness.click(at: isNarrowed ? CGPoint(x: 68, y: 212) : CGPoint(x: 185, y: 183))
            do {
                try await waitUntil("the field to take the keys; \(harness.delivered)") { harness.window.firstResponder is NSText }
            } catch {
                harness.keepPicture("pattern-width")
                throw error
            }
            for (code, digit) in [(20, "3"), (29, "0"), (29, "0")] { harness.key(code: UInt16(code), characters: digit) }
            harness.key(code: 36, characters: "\r")
            try await waitUntil("the width to be set") { width() == 300 }
            try await harness.click(at: isNarrowed ? CGPoint(x: 31, y: 188) : CGPoint(x: 29, y: 183))
            #expect(model.project.timeline(id: id)?.pattern?.cell.control(.cellSize)?.isAnimated == true)
            #expect(model.project.timeline(id: id).map(model.project.isStill) == false)
        }
    }
}
