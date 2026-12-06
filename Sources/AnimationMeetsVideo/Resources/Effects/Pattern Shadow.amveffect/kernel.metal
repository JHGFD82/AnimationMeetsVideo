// The shadow of something out of shot falling across the picture: the
// slats of a blind (0), a window's frame and the wall around it (1), or
// leaves (2). `size` is the frame's height in output pixels times Size;
// the pattern is drawn in units of it about `center`, turned by `angle`
// (clockwise on screen), its edges soft by `softness`. `sway` is the
// phase of its movement. The shadow multiplies the picture's light by
// `color`, as less light on the scene would, and keeps its alpha.

// How much of a point is in shadow, from how far it is inside an edge.
inline float shaded(float inside, float soft) { return smoothstep(-soft, soft, inside); }

// One layer of leaves scattered a leaf to a cell, each turning a little.
inline float leaves(float2 p, float cells, int layer, float soft, float sway) {
    float2 q = p * cells;
    int2 cell = int2(floor(q));
    float shade = 0.0;
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            int2 corner = cell + int2(x, y);
            int3 id = int3(corner, layer);
            if (rand(id, 1) < 0.25) continue;
            float2 at = float2(corner) + 0.2 + 0.6 * float2(rand(id, 2), rand(id, 3));
            float turn = 6.2831853 * rand(id, 4) + 0.2 * sin(sway + 6.2831853 * rand(id, 5));
            float2 v = turned(q - at, turn);
            // Where two circles overlap: pointed at both ends.
            float inside = 0.75 - length(float2(v.x, abs(v.y) + 0.5));
            shade = max(shade, shaded(inside, soft));
        }
    }
    return shade;
}

extern "C" [[stitchable]] float4 amvPatternShadow(coreimage::sample_t s, float space, float pattern, float2 center, float size,
                                                  float angle, float softness, float sway, float4 color, float opacity,
                                                  float amount, coreimage::destination dest) {
    if (amount <= 0.0) return s;
    float unit = max(size, 1.0);
    float2 p = turned(dest.coord() - center, angle) / unit;
    // At the sharpest, an edge a pixel or so wide.
    float pixel = 0.75 / unit;
    float shade;
    if (pattern < 0.5) {
        // Twelve slats to the height, each shading a little over half.
        p.y += 0.008 * sin(sway);
        float at = abs(fract(p.y * 12.0) - 0.5);
        shade = shaded(0.28 - at, max(softness * 0.22, pixel * 12.0));
    } else if (pattern < 1.5) {
        // Two panes by three, in a window 0.6 by 0.9.
        p += 0.008 * float2(sin(sway), sin(sway * 0.7));
        float soft = max(softness * 0.06, pixel);
        float2 edge = float2(0.3, 0.45) - abs(p);
        float inWindow = shaded(edge.x, soft) * shaded(edge.y, soft);
        float bars = max(shaded(0.015 - abs(p.x), soft), shaded(0.015 - abs(abs(p.y) - 0.15), soft));
        shade = 1.0 - inWindow * (1.0 - bars);
    } else {
        // Near leaves large and sharp, further ones smaller and softer.
        p += 0.01 * float2(sin(sway), sin(sway * 0.7 + 1.0));
        float behind = leaves(p + 3.7, 9.0, 1, max(softness * 0.5, pixel * 9.0), sway * 1.3);
        float front = leaves(p, 5.0, 2, max(softness * 0.25, pixel * 5.0), sway);
        shade = 1.0 - (1.0 - front) * (1.0 - 0.6 * behind);
    }
    float3 light = max(toLinear(clamp(color.rgb, 0.0, 1.0), 0.0), 0.0);
    float cover = clamp(shade * clamp(color.a, 0.0, 1.0) * opacity * amount, 0.0, 1.0);
    float3 l = toLinear(straight(s), space);
    return float4(fromLinear(l * mix(float3(1.0), light, cover), space) * s.a, s.a);
}
