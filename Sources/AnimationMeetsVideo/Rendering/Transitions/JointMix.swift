import CoreImage

/// How a transition that acts on a clip's own picture (a dissolve, wipe,
/// slide, zoom or spin) goes between two clips of one layer that meet at a
/// cut. Drawn over the clip it joins, a see-through clip would let that show
/// until the transition ends, where it goes at once; so as much of it is
/// let go as the transition has covered, whatever the clip's own opacity.
enum JointMix {
    /// `picture`, the clip with its transition, where the other clip is
    /// drawn in `whole` and only what is under both in `beneath`. `cover`'s
    /// alpha is how far each pixel has gone over to the clip: that of an
    /// opaque clip filling the frame, put through the same transition. An
    /// opaque clip comes out as it does over `whole`, also where it reaches
    /// past the frame.
    static func mix(_ picture: CIImage, cover: CIImage, beneath: CIImage, whole: CIImage) -> CIImage {
        let extent = picture.extent.union(beneath.extent).union(whole.extent)
        guard let kernel, !extent.isEmpty else { return picture.composited(over: whole) }
        return kernel.apply(extent: extent, arguments: [picture, cover, beneath, whole]) ?? picture.composited(over: whole)
    }

    private static let kernel: CIColorKernel? = {
        let source = """
        #include <CoreImage/CoreImage.h>
        using namespace metal;

        extern "C" [[stitchable]] float4 amvJointMix(
            coreimage::sample_t picture, coreimage::sample_t cover, coreimage::sample_t beneath, coreimage::sample_t whole
        ) {
            float gone = max(cover.a, picture.a);
            return picture + beneath * (gone - picture.a) + whole * (1 - gone);
        }
        """
        return (try? CIKernel.kernels(withMetalString: source))?.first as? CIColorKernel
    }()
}
