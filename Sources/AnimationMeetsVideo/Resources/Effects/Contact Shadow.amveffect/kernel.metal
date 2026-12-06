// The dark patch under something resting on the ground, a flat band
// along the line level with `ground`, `depth` pixels to each side of it.
// How dark it is at each place across depends on how near the ground the
// lowest part of the picture above it is: full where it touches, nothing
// from `rise` pixels up. So the shadow follows the picture's width, and
// fades as the picture is lifted off the ground.

// `o` with a shadow of `color`, `cover` opaque, under it; or with `only`
// the shadow by itself.
inline float4 shadowUnder(float4 o, float4 color, float cover, float only, float space) {
    float a = clamp(cover * color.a, 0.0, 1.0);
    float4 shadow = float4(fromLinear(toLinear(clamp(color.rgb, 0.0, 1.0), 0.0), space) * a, a);
    return only > 0.5 ? shadow : o + shadow * (1.0 - o.a);
}

extern "C" [[stitchable]] float4 amvContactShadow(coreimage::sampler src, float space, coreimage::sampler original, float pass,
                                                  float2 ground, float rise, float depth, float4 color, float opacity,
                                                  float only, float amount, coreimage::destination dest) {
    float2 d = dest.coord();
    if (pass < 0.5) {
        // A band at least a pixel thick, its edges antialiased.
        float band = clamp(max(depth, 0.5) + 0.5 - abs(d.y - ground.y), 0.0, 1.0);
        if (band <= 0.0) return float4(0.0);
        const int count = 96;
        float nearest = 0.0;
        for (int i = 0; i < count; i++) {
            float up = (float(i) + 0.5) / float(count);
            nearest = max(nearest, original.sample(original.transform(float2(d.x, ground.y + up * rise))).a * (1.0 - up));
        }
        return float4(0.0, 0.0, 0.0, band * nearest);
    }
    float4 o = original.sample(original.transform(d));
    return mix(o, shadowUnder(o, color, src.sample(src.transform(d)).a * opacity, only, space), amount);
}
