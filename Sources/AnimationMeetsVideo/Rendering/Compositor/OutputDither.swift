import CoreImage

/// The last step of a frame of a timeline that dithers (`Timeline.dithers`,
/// docs/timeline.md, "Dithering"): each value is set to one of the two
/// levels beside it, the nearer one more often, so a slow gradient reads as
/// the tones between them rather than as bands.
///
/// The levels are those of what is watched: 8 bits in SDR, 10 in HDR. The
/// frame holds them exactly, so whatever writes or shows it at that depth
/// later, an 8-bit upload of a ProRes export for one, rounds nothing off.
/// A value on a level already is left there: black, white, flat colors and
/// a frame dithered before stay clean.
///
/// The pattern is the same on every frame, so a held drawing stays still,
/// and a frame drawn alone is the frame drawn in order.
enum OutputDither {
    /// The levels between black and white in `space`.
    static func levels(in space: ProjectColorSpace) -> Double {
        space == .rec709 ? 255 : 1023
    }

    static func apply(to image: CIImage, in space: ProjectColorSpace) -> CIImage {
        guard let kernel, !image.extent.isEmpty else { return image }
        return kernel.apply(extent: image.extent, arguments: [image, levels(in: space)]) ?? image
    }

    /// `near` is how far off its level a half float may hold a value on it:
    /// that far to either side counts as on it. The hash is PCG 3D (Jarzynski
    /// and Olano, 2020), another number for each pixel and color.
    static let source = """
    #include <CoreImage/CoreImage.h>
    using namespace metal;

    extern "C" [[stitchable]] float4 amvOutputDither(coreimage::sample_t s, float levels, coreimage::destination dest) {
        uint3 h = uint3(uint2(int2(floor(dest.coord()))), 7u);
        h = h * 1664525u + 1013904223u;
        h.x += h.y * h.z; h.y += h.z * h.x; h.z += h.x * h.y;
        h ^= h >> 16u;
        h.x += h.y * h.z; h.y += h.z * h.x; h.z += h.x * h.y;
        float3 threshold = (float3(h >> 8u) + 0.5) / 16777216.0;

        float3 value = s.rgb * levels;
        float3 below = floor(value);
        float3 near = min(levels * exp2(floor(log2(max(abs(s.rgb), float3(1e-4)))) - 11.0) + 1e-3, float3(0.3));
        float3 share = clamp((value - below - near) / (1.0 - 2.0 * near), 0.0, 1.0);
        return float4((below + step(threshold, share)) / levels, s.a);
    }
    """

    private static let kernel: CIColorKernel? = {
        let compiled = try? CIKernel.kernels(withMetalString: source)
        return compiled?.first(where: { $0.name == "amvOutputDither" }) as? CIColorKernel
    }()
}

extension LayeredInstruction {
    /// `image`, as `LayeredCompositor.compose` leaves it, as the frame is
    /// written: Core Image's color is premultiplied, and the encoder stores
    /// what it is given; ProRes 4444's alpha is straight, as other apps read
    /// it, so a frame keeping transparency is written so.
    func finished(_ image: CIImage) -> CIImage {
        let written = keepsTransparency ? image.unpremultiplyingAlpha() : image
        return dithers ? OutputDither.apply(to: written, in: colorSpace) : written
    }
}
