// The picture's silhouette swept `sweep` output pixels toward `angle`
// (clockwise on screen, 0 to the right) as one solid shadow, fading out
// along it by `fade`.
//
// Sweeping it pixel by pixel would take a sample for each. Instead each
// pass after the first joins the sweep so far to itself moved half as
// far as the pass before did (half the length, then a quarter, and so
// on), which reaches every distance to within a pixel in about
// log2(sweep) passes. The last pass puts the result under the picture.
//
// Alpha holds the sweep, and red the same losing a factor e^-falloff along
// its length. The ratio of the two says how far along it a pixel is,
// whatever the picture's own alpha.
constant float falloff = 4.0;

// `o` with a shadow of `color`, `cover` opaque, under it; or with `only`
// the shadow by itself.
inline float4 shadowUnder(float4 o, float4 color, float cover, float only, float space) {
    float a = clamp(cover * color.a, 0.0, 1.0);
    float4 shadow = float4(fromLinear(toLinear(clamp(color.rgb, 0.0, 1.0), 0.0), space) * a, a);
    return only > 0.5 ? shadow : o + shadow * (1.0 - o.a);
}

extern "C" [[stitchable]] float4 amvLongShadow(coreimage::sampler src, float space, coreimage::sampler original, float pass,
                                               float passes, float angle, float sweep, float fade, float4 color,
                                               float opacity, float only, float amount, coreimage::destination dest) {
    float2 d = dest.coord();
    if (pass < 0.5) {
        float a = original.sample(original.transform(d)).a;
        return float4(a, 0.0, 0.0, a);
    }
    float4 here = src.sample(src.transform(d));
    if (pass < passes - 1.5) {
        float part = exp2(-pass);
        float4 moved = src.sample(src.transform(d - sweep * part * float2(cos(angle), -sin(angle))));
        return float4(max(here.r, moved.r * exp(-falloff * part)), 0.0, 0.0, max(here.a, moved.a));
    }
    float4 o = original.sample(original.transform(d));
    float along = here.a > 0.001 ? clamp(log(here.a / max(here.r, 0.00001)) / falloff, 0.0, 1.0) : 1.0;
    float cover = here.a * (1.0 - fade * along);
    return mix(o, shadowUnder(o, color, cover * opacity, only, space), amount);
}
