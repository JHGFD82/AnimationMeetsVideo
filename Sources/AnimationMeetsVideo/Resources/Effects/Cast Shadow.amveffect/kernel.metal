// The shadow of a picture standing on the ground, laid out from the line
// level with `ground`: what stands `h` pixels above the line falls
// `stretch` times `h` from it toward `angle` (clockwise on screen: 90
// toward the viewer, -90 away behind). What is below the line casts none.
//
// As from a real light, it is sharp where the picture meets the ground
// and softer the further it falls: each pixel is blurred over a disk
// `softness` of its distance from the line. Four passes: the silhouette
// laid down, the blur in two (the second, a third as wide, smooths the
// first one's samples), and the shadow put under the picture. It loses
// `fade` of its strength by each quarter of the frame's height along it.

// `o` with a shadow of `color`, `cover` opaque, under it; or with `only`
// the shadow by itself.
inline float4 shadowUnder(float4 o, float4 color, float cover, float only, float space) {
    float a = clamp(cover * color.a, 0.0, 1.0);
    float4 shadow = float4(fromLinear(toLinear(clamp(color.rgb, 0.0, 1.0), 0.0), space) * a, a);
    return only > 0.5 ? shadow : o + shadow * (1.0 - o.a);
}

extern "C" [[stitchable]] float4 amvCastShadow(coreimage::sampler src, float space, coreimage::sampler original, float pass,
                                               float2 ground, float angle, float stretch, float softness, float fade,
                                               float frameHeight, float4 color, float opacity, float only, float amount,
                                               coreimage::destination dest) {
    float2 d = dest.coord();
    // Where a pixel of height falls, down the screen. Never quite level,
    // where the shadow would be a line.
    float2 fall = stretch * float2(cos(angle), sin(angle));
    fall.y = (fall.y < 0.0 ? -1.0 : 1.0) * max(abs(fall.y), 0.02);
    float height = (ground.y - d.y) / fall.y;
    if (pass < 0.5) {
        if (height < 0.0) return float4(0.0);
        float2 from = float2(d.x - height * fall.x, ground.y + height);
        return float4(0.0, 0.0, 0.0, original.sample(original.transform(from)).a);
    }
    float away = max(height, 0.0) * length(fall);
    if (pass < 2.5) {
        float radius = softness * away * (pass < 1.5 ? 1.0 : 0.33);
        if (radius < 0.5) return src.sample(src.transform(d));
        const int count = 64;
        float sum = 0.0;
        for (int i = 0; i < count; i++) {
            float r = radius * sqrt((float(i) + 0.5) / float(count));
            float turn = float(i) * 2.39996323;
            sum += src.sample(src.transform(d + r * float2(cos(turn), sin(turn)))).a;
        }
        return float4(0.0, 0.0, 0.0, sum / float(count));
    }
    float4 o = original.sample(original.transform(d));
    float left = pow(max(1.0 - fade, 0.001), away / max(frameHeight * 0.25, 1.0));
    return mix(o, shadowUnder(o, color, src.sample(src.transform(d)).a * left * opacity, only, space), amount);
}
