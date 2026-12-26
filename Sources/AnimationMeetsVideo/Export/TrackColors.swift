import AVFoundation
import CoreMedia

// Keeping AVFoundation from converting footage the compositor converts
// itself (`ColorConform`; F235 in docs/code-review-notes.md).

extension AVMutableCompositionTrack {
    /// Says the footage of `info` on this track is in `space`'s colors.
    ///
    /// The video composition names its timeline's colors, so an export is
    /// tagged as them. AVFoundation then converts the frames of a source in
    /// other colors before the compositor is handed them, though not the
    /// first of each read, and the compositor would convert them again.
    /// A source said to be in those colors is handed over as it was
    /// decoded, every frame. What it really is in stays in `info.colors`.
    /// The matrix isn't changed: frames are decoded to RGB by it.
    ///
    /// Called once some of `info`'s footage is on the track.
    func declareFootage(of info: MediaTrackInfo, in space: ProjectColorSpace) {
        guard info.colors != SourceColors(space) else { return }
        for format in info.pictureFormats {
            guard let declared = format.declared(in: space, matrix: info.decodedMatrix) else { continue }
            replaceFormatDescription(format, with: declared)
        }
    }
}

extension CMFormatDescription {
    /// The same format with `space`'s primaries and transfer function, and
    /// `matrix` where it names none of its own.
    func declared(in space: ProjectColorSpace, matrix: String?) -> CMFormatDescription? {
        var extensions = (CMFormatDescriptionGetExtensions(self) as? [CFString: Any]) ?? [:]
        extensions[kCMFormatDescriptionExtension_ColorPrimaries] = space.tags.primaries
        extensions[kCMFormatDescriptionExtension_TransferFunction] = space.tags.transfer
        if extensions[kCMFormatDescriptionExtension_YCbCrMatrix] == nil, let matrix {
            extensions[kCMFormatDescriptionExtension_YCbCrMatrix] = matrix
        }
        // These say more of the transfer function it no longer names.
        extensions[kCMFormatDescriptionExtension_GammaLevel] = nil
        extensions[kCMFormatDescriptionExtension_AlternativeTransferCharacteristics] = nil
        let size = CMVideoFormatDescriptionGetDimensions(self)
        var made: CMFormatDescription?
        CMVideoFormatDescriptionCreate(
            allocator: nil, codecType: CMFormatDescriptionGetMediaSubType(self), width: size.width, height: size.height,
            extensions: extensions as CFDictionary, formatDescriptionOut: &made
        )
        return made
    }
}
