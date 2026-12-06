// The picture's silhouette behind it, moved `offset` output pixels
// toward `angle` (clockwise on screen, 0 to the right). Two passes: the
// first draws the moved silhouette, which the blur after it softens; the
// second puts it under the picture as it reached the effect. `spread`
// fills in the soft edge, up to a solid one at its outside.

// `o` with a shadow of `color`, `cover` opaque, under it; or with `only`
// the shadow by itself.
inline float4 shadowUnder(float4 o, float4 color, float cover, float only, float space) {
    float a = clamp(cover * color.a, 0.0, 1.0);
    float4 shadow = float4(fromLinear(toLinear(clamp(color.rgb, 0.0, 1.0), 0.0), space) * a, a);
    return only > 0.5 ? shadow : o + shadow * (1.0 - o.a);
}

extern "C" [[stitchable]] float4 amvDropShadow(coreimage::sampler src, float space, coreimage::sampler original, float pass,
                                               float angle, float offset, float spread, float4 color, float opacity,
                                               float only, float amount, coreimage::destination dest) {
    float2 d = dest.coord();
    if (pass < 0.5) {
        float2 from = d - offset * float2(cos(angle), -sin(angle));
        return float4(0.0, 0.0, 0.0, original.sample(original.transform(from)).a);
    }
    float4 o = original.sample(original.transform(d));
    float cover = clamp(src.sample(src.transform(d)).a / max(1.0 - spread, 0.02), 0.0, 1.0);
    return mix(o, shadowUnder(o, color, cover * opacity, only, space), amount);
}
