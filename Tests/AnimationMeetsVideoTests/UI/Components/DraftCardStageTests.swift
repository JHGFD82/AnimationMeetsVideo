import CoreGraphics
import Testing
@testable import AnimationMeetsVideo

/// What of the editor stays lit under a designer's card.
@MainActor
struct DraftCardStageTests {
    private let picture = CGRect(x: 300, y: 50, width: 700, height: 400)

    @Test func thePictureStaysLitUnlessTheExternalDisplayHasIt() {
        let canvas = ViewerCanvasState()
        #expect(canvas.previewFrame.isNull)
        canvas.pictureFrame = picture
        #expect(DraftCardStage.lit(live: .null, picture: canvas.previewFrame) == picture)
        canvas.isOnExternalDisplay = true
        #expect(DraftCardStage.lit(live: .null, picture: canvas.previewFrame).isNull)
        canvas.isOnExternalDisplay = false
        #expect(DraftCardStage.lit(live: .null, picture: canvas.previewFrame) == picture)
    }

    /// A designer that works on the picture has the whole viewer, its
    /// controls included, wherever else the picture shows.
    @Test func theViewerWorkedOnIsAlwaysLit() {
        let viewer = CGRect(x: 300, y: 50, width: 700, height: 440)
        #expect(DraftCardStage.lit(live: viewer, picture: picture) == viewer)
        #expect(DraftCardStage.lit(live: viewer, picture: .null) == viewer)
    }
}
