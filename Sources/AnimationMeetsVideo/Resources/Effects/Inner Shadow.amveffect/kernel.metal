// The shadow the picture's surroundings cast onto it, as if it were seen
// through a hole cut in a sheet above: its silhouette moved toward
// `angle` (clockwise on screen, 0 to the right) and blurred, and the
// picture shaded wherever that leaves it uncovered. Past the canvas
// counts as surroundings. The picture's alpha is kept.
extern "C" [[stitchable]] float4 amvInnerShadow(coreimage::sampler src, float space, coreimage::sampler original, float pass,
                                                float angle, float offset, float spread, float4 color, float opacity,
                                                float amount, coreimage::destination dest) {
    float2 d = dest.coord();
    if (pass < 0.5) {
        float2 from = d - offset * float2(cos(angle), -sin(angle));
        return float4(0.0, 0.0, 0.0, original.sample(original.transform(from)).a);
    }
    float4 o = original.sample(original.transform(d));
    float cover = clamp((1.0 - src.sample(src.transform(d)).a) / max(1.0 - spread, 0.02), 0.0, 1.0);
    float3 shade = fromLinear(toLinear(clamp(color.rgb, 0.0, 1.0), 0.0), space);
    return mixed(o, shade, cover * clamp(color.a, 0.0, 1.0) * opacity * amount);
}
