import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// The animated browser standing in for a menu's list of templates. Menus
/// are asked for and swapped, never opened: closing one posts to the app's
/// event queue (F2 in docs/code-review-notes.md).
@MainActor
@Suite struct EaseTemplateSubmenuTests {
    private final class Target: NSObject {
        var picked: [String] = []
        @objc func pick(_ item: NSMenuItem) { picked.append(item.title) }
    }

    private func menu(_ target: Target, title: String = "Ease Templates", templates: [EaseTemplate] = EaseTemplate.all) -> NSMenu {
        let list = NSMenu()
        for template in templates {
            let item = NSMenuItem(title: template.name, action: #selector(Target.pick(_:)), keyEquivalent: "")
            item.target = target
            list.addItem(item)
        }
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Linear", action: nil, keyEquivalent: ""))
        let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        holder.submenu = list
        menu.addItem(holder)
        return menu
    }

    private func grid(in menu: NSMenu) throws -> EaseTemplateGrid {
        let browser = try #require(menu.items[1].submenu)
        browser.delegate?.menuNeedsUpdate?(browser)
        return try #require(browser.items.compactMap { $0.view as? EaseTemplateGrid }.first)
    }

    @Test func pickingATilePerformsTheListsItem() throws {
        let target = Target(), menu = menu(target)
        var closed = 0
        let submenu = try #require(EaseTemplateSubmenu(in: menu) { closed += 1 })
        let grid = try grid(in: menu)
        #expect(grid.tiles.map(\.template) == EaseTemplate.all.filter { $0.shape != nil }.sorted(by: shapeFirst) + EaseTemplate.all.filter { $0.shape == nil })
        grid.tiles.first { $0.template.name == "Expo, Both" }?.onPick(false)
        #expect(target.picked == ["Expo, Both"])
        #expect(closed == 1)
        withExtendedLifetime(submenu) {}
    }

    private func shapeFirst(_ a: EaseTemplate, _ b: EaseTemplate) -> Bool {
        let shapes = EaseTemplate.Shape.allCases, families = EaseTemplate.Family.allCases
        let place = { (template: EaseTemplate) in (shapes.firstIndex(of: template.shape!)!, families.firstIndex(of: template.family)!) }
        return place(a) < place(b)
    }

    @Test func onlyTheTemplatesTheMenuOffersAreShown() throws {
        let menu = menu(Target(), templates: EaseTemplate.between)
        let submenu = try #require(EaseTemplateSubmenu(in: menu) {})
        let shown = try grid(in: menu).tiles.map(\.template.name)
        #expect(Set(shown) == Set(EaseTemplate.between.map(\.name)))
        withExtendedLifetime(submenu) {}
    }

    @Test func theListIsUnderTheBrowserAndIsPutBack() throws {
        let menu = menu(Target())
        let list = try #require(menu.items[1].submenu)
        let submenu = try #require(EaseTemplateSubmenu(in: menu) {})
        let browser = try #require(menu.items[1].submenu)
        #expect(browser !== list)
        browser.delegate?.menuNeedsUpdate?(browser)
        #expect(browser.item(withTitle: "By Name")?.submenu === list)
        submenu.restore()
        #expect(menu.items[1].submenu === list)
    }

    @Test func aMenuWithoutTemplatesIsLeftAlone() {
        #expect(EaseTemplateSubmenu(in: menu(Target(), title: "Other")) {} == nil)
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
    /// The browser over SwiftUI's own menu of a keyframe on a lane, which
    /// the swap depends on.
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
            let submenu = try #require(EaseTemplateSubmenu(in: menu) {})
            let browser = try #require(menu.item(withTitle: "Ease Templates")?.submenu)
            browser.delegate?.menuNeedsUpdate?(browser)
            let grid = try #require(browser.items.compactMap { $0.view as? EaseTemplateGrid }.first)
            #expect(grid.tiles.count == EaseTemplate.all.count)
            grid.tiles.first { $0.template.name == "Swift" }?.onPick(false)
            try await waitUntil("the ease") { !record.choices.isEmpty }
            let swift = try #require(EaseTemplate.named("Swift"))
            #expect(record.choices == [.template(swift, .after)])
            submenu.restore()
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
