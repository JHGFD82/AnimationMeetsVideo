import CoreGraphics
import simd

/// Where a Core Image processor's input is against its output, in pixels.
///
/// Core Image may ask a processor for more than its picture (a pixel more
/// around it to sample a moved one smoothly) or for one tile of it, and
/// gives each input as much as that input has, whatever `roi` said. So a
/// kernel reads each input by where the two regions are, never at its
/// output's own position (F234 in docs/code-review-notes.md).
struct KernelPlace {
    /// What takes a position in the output's texture to the input's.
    var offset: SIMD2<Int32>
    /// How much of the input's texture is the input.
    var size: SIMD2<Int32>

    /// Regions are in Core Image's space, up from the bottom; a texture's
    /// first row is its region's top.
    init(of input: CGRect, in output: CGRect) {
        offset = SIMD2(Int32((output.minX - input.minX).rounded()), Int32((input.maxY - output.maxY).rounded()))
        size = SIMD2(Int32(input.width.rounded()), Int32(input.height.rounded()))
    }

    /// The Metal for it: `readPlaced`, transparent outside the input.
    static let source = """
    struct Place {
        int2 offset;
        int2 size;
    };
    inline float4 readPlaced(texture2d<float, access::read> picture, uint2 gid, constant Place &place) {
        int2 at = int2(gid) + place.offset;
        int2 size = min(place.size, int2(picture.get_width(), picture.get_height()));
        if (any(at < int2(0)) || any(at >= size)) return float4(0.0);
        return picture.read(uint2(at));
    }
    """
}
