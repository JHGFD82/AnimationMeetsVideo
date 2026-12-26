import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

@MainActor
struct MediaDragSessionTests {
    private let pieces = [MediaPiece(assetID: UUID(), start: .zero, end: CMTime(seconds: 2, preferredTimescale: 600))]

    @Test func aDragOfMediaFromTheBrowserIsOn() {
        let session = MediaDragSession()
        session.dragText = { [pieces] in MediaDragPayload(pieces: pieces).text }
        #expect(!session.isDragging)
        session.begin(pieces)
        #expect(session.isDragging)
        session.end()
        #expect(!session.isDragging)
    }

    @Test func otherTextDraggedAfterACancelledDragIsNotTaken() {
        // A timeline's name dragged and let go with Escape tells the
        // session nothing; text from another app is a drag of its own.
        let session = MediaDragSession()
        session.begin(pieces)
        session.dragText = { "Hello from another app" }
        #expect(!session.isDragging)
    }

    @Test func textNotYetReadableIsTakenAsTheDrags() {
        let session = MediaDragSession()
        session.begin(pieces)
        session.dragText = { nil }
        #expect(session.isDragging)
    }

    /// The clip bin opens for a drag on its way somewhere, not for one that
    /// barely moved, nor once the button is up.
    @Test func aDragLeavesItsStartOnceWellClearOfIt() async throws {
        let session = MediaDragSession()
        var pointer = CGPoint(x: 100, y: 100), isDown = true
        session.pointer = { pointer }
        session.isButtonDown = { isDown }
        session.begin(pieces)
        #expect(!session.hasLeftStart)
        pointer.x += MediaDragSession.clearance
        try await waitUntil("the drag to have left its start") { session.hasLeftStart }
        // Back over it, it is still on its way.
        pointer.x = 100
        #expect(session.hasLeftStart)
        isDown = false
        try await waitUntil("the button to be seen up") { !session.hasLeftStart }
    }

    @Test func aDragFromTheClipBinIsToldFromTheBrowsers() {
        let session = MediaDragSession()
        session.begin(pieces, isFromBin: true)
        #expect(session.isFromBin)
        session.end()
        #expect(!session.isFromBin)
        session.begin(pieces)
        #expect(!session.isFromBin)
        session.end()
    }
}
