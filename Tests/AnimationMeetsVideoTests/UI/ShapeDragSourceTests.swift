import AppKit
import Testing
@testable import AnimationMeetsVideo

/// What the mouse does over a shape's tile in the browser.
@MainActor
struct ShapeDragSourceTests {
    @MainActor private final class Heard {
        var presses = 0
        var clicks: [Int] = []
        var dragged: [URL] = []
        var drags = 0
    }

    private func view(_ heard: Heard, _ url: URL) -> ShapeDragSource.SourceView {
        let view = ShapeDragSource.SourceView(frame: CGRect(x: 0, y: 0, width: 90, height: 60))
        view.configuration = ShapeDragSource(url: url, onPress: { heard.presses += 1 }, onClick: { heard.clicks.append($0) }, onDrag: { heard.drags += 1 }, image: { nil })
        view.begin = { items, _ in heard.dragged += items.compactMap { ($0.item as? NSURL).map { $0 as URL } } }
        return view
    }

    private func event(_ type: NSEvent.EventType, x: CGFloat, clicks: Int = 1) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(
            with: type, location: NSPoint(x: x, y: 20), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: clicks, pressure: 1
        ))
    }

    @Test func aPressThatMovesDragsTheShapeAndIsNoClick() throws {
        let heard = Heard(), url = ShapeDragPayload(timelineID: UUID(), clipID: UUID()).url
        let view = view(heard, url)
        view.mouseDown(with: try event(.leftMouseDown, x: 20))
        view.mouseDragged(with: try event(.leftMouseDragged, x: 21))
        #expect(heard.dragged.isEmpty)
        view.mouseDragged(with: try event(.leftMouseDragged, x: 30))
        view.mouseDragged(with: try event(.leftMouseDragged, x: 40))
        view.mouseUp(with: try event(.leftMouseUp, x: 40))
        #expect(heard.dragged == [url])
        // Which returns the viewer to the timeline.
        #expect(heard.drags == 1)
        #expect(heard.presses == 1)
        #expect(heard.clicks.isEmpty)
    }

    @Test func clicksAreCounted() throws {
        let heard = Heard()
        let view = view(heard, ShapeDragPayload(timelineID: UUID(), clipID: UUID()).url)
        for count in 1...2 {
            view.mouseDown(with: try event(.leftMouseDown, x: 20, clicks: count))
            view.mouseUp(with: try event(.leftMouseUp, x: 20, clicks: count))
        }
        #expect(heard.clicks == [1, 2])
        #expect(heard.dragged.isEmpty)
    }
}
