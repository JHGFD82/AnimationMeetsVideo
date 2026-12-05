import AVFoundation

/// Changed copies of a video composition, now that compositions are built
/// from an `AVVideoComposition.Configuration` and no longer changed in
/// place (`AVMutableVideoComposition` is deprecated in macOS 26).
extension AVVideoComposition {
    /// The settings this composition was built from, to build another
    /// from.
    var configuration: Configuration {
        Configuration(
            animationTool: animationTool,
            colorPrimaries: colorPrimaries,
            colorTransferFunction: colorTransferFunction,
            colorYCbCrMatrix: colorYCbCrMatrix,
            customVideoCompositorClass: customVideoCompositorClass,
            frameDuration: frameDuration,
            instructions: instructions,
            perFrameHDRDisplayMetadataPolicy: perFrameHDRDisplayMetadataPolicy,
            renderScale: renderScale,
            renderSize: renderSize,
            sourceSampleDataTrackIDs: sourceSampleDataTrackIDs,
            sourceTrackIDForFrameTiming: sourceTrackIDForFrameTiming
        )
    }

    /// A copy of this composition with `change` made to its settings.
    func changing(_ change: (inout Configuration) -> Void) -> AVVideoComposition {
        var configuration = configuration
        change(&configuration)
        return AVVideoComposition(configuration: configuration)
    }
}
