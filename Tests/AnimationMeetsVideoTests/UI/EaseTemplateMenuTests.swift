import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// The ease templates as moving tiles, from a menu's item.
@MainActor
@Suite struct EaseTemplateMenuTests {
    @Test func theTilesAreInOrderAndPickTheirOwn() {
        var picked: [String] = []
        let grid = EaseTemplateGrid(templates: EaseTemplate.all) { template, _ in picked.append(template.name) }
        #expect(grid.tiles.map(\.template) == EaseTemplate.all.filter { $0.shape != nil }.sorted(by: shapeFirst) + EaseTemplate.all.filter { $0.shape == nil })
        grid.tiles.first { $0.template.name == "Expo, Both" }?.onPick(false)
        #expect(picked == ["Expo, Both"])
    }

    private func shapeFirst(_ a: EaseTemplate, _ b: EaseTemplate) -> Bool {
        let shapes = EaseTemplate.Shape.allCases, families = EaseTemplate.Family.allCases
        let place = { (template: EaseTemplate) in (shapes.firstIndex(of: template.shape!)!, families.firstIndex(of: template.family)!) }
        return place(a) < place(b)
    }

    @Test func onlyTheTemplatesOfferedAreShown() {
        let grid = EaseTemplateGrid(templates: EaseTemplate.between) { _, _ in }
        #expect(Set(grid.tiles.map(\.template.name)) == Set(EaseTemplate.between.map(\.name)))
    }

    @Test func aTileMovesAsItsTemplateDoes() throws {
        let template = try #require(EaseTemplate.named("Back, Slow Down"))
        let samples = EaseTemplateTile.samples(of: template, count: 10)
        #expect(samples.count == 11)
        #expect(samples.contains { $0 > 1 })
        #expect(abs(samples[10] - 1) < 1e-9)
        let tile = EaseTemplateTile(template: template, column: 0, row: 0)
        tile.play()
        if Design.Motion.isReduced {
            #expect(tile.move == nil)
        } else {
            let places = try #require(tile.move?.values as? [NSValue]).map(\.pointValue.x)
            let farthest = try #require(places.max()), end = try #require(places.last)
            #expect(farthest > end)
        }
    }
}

extension EventSuites {
    /// The templates opened from SwiftUI's own menu of a keyframe on a
    /// lane, after which the menu is gone.
    @MainActor
    @Suite(.serialized, .eventsOneAtATime, .enabled(if: EventHarness.isEnabled))
    struct EaseTemplateLaneMenuTests {
        private final class Record { var choices: [EaseChoice] = [] }

        @Test func aTileInAKeyframesMenuEasesIt() async throws {
            let record = Record()
            let value = AnimatedValue(0.0, keyframes: [1, 3].map { Keyframe(time: CMTime(value: $0, timescale: 1), value: Double($0)) })
            let harness = EventHarness(
                KeyframeLane(
                    marks: value.marks, currentTime: .zero, pixelsPerSecond: 50, width: 200, height: 40,
                    snap: { $0 }, onSeek: { _ in }, onMove: { _, _, _ in }, onDelete: { _ in }, onEase: { record.choices.append($1) }
                ),
                size: CGSize(width: 200, height: 40)
            )
            try await harness.settle()
            let menu = try #require(menu(at: CGPoint(x: 50, y: 20), in: harness))
            menu.delegate?.menuNeedsUpdate?(menu)
            let index = menu.indexOfItem(withTitle: "Ease Templates…")
            try #require(index >= 0, "\(menu.items.map(\.title))")
            menu.performActionForItem(at: index)
            try await waitUntil("the templates") { EaseTemplatePresenter.popover?.isShown == true }
            defer { EaseTemplatePresenter.popover?.close() }
            let shown = try #require(EaseTemplatePresenter.popover?.contentViewController?.view)
            try await waitUntil("the tiles") { grid(in: shown) != nil }
            let grid = try #require(grid(in: shown))
            #expect(grid.tiles.count == EaseTemplate.all.count)
            grid.tiles.first { $0.template.name == "Swift" }?.onPick(false)
            try await waitUntil("the ease") { !record.choices.isEmpty }
            let swift = try #require(EaseTemplate.named("Swift"))
            #expect(record.choices == [.template(swift, .after)])
            // It stays open, to try another.
            grid.tiles.first { $0.template.name == "Expo, Both" }?.onPick(true)
            try await waitUntil("the next ease") { record.choices.count == 2 }
            let expo = try #require(EaseTemplate.named("Expo, Both"))
            #expect(record.choices.last == .template(expo, .before))
        }

        private func grid(in view: NSView) -> EaseTemplateGrid? {
            (view as? EaseTemplateGrid) ?? view.subviews.lazy.compactMap { grid(in: $0) }.first
        }

        private func menu(at point: CGPoint, in harness: EventHarness) -> NSMenu? {
            guard let content = harness.window.contentView else { return nil }
            let location = content.convert(CGPoint(x: point.x, y: content.isFlipped ? point.y : content.bounds.height - point.y), to: nil)
            guard let event = NSEvent.mouseEvent(
                with: .rightMouseDown, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: harness.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ) else { return nil }
            var view = content.superview.flatMap { content.hitTest($0.convert(location, from: nil)) }
            while let at = view {
                if let menu = at.menu(for: event) { return menu }
                view = at.superview
            }
            return nil
        }
    }
}
