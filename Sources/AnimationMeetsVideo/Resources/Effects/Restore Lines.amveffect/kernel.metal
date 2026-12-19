// Finds the dark outlines of the picture before an earlier step (Against;
// without one, of the picture as it reaches this step) and draws them
// again, smoothed and thickened, over what the steps since have made of
// it. Three passes: how much of each pixel is ink; that smoothed, with
// specks and the lines far from what is kept left out; then the lines
// grown and drawn. Between passes the picture holds numbers, not color:
// red the ink, green how much of the pixel the steps since have kept,
// blue how opaque the picture was before them.

// How light a pixel looks, 0...1; 2, lighter than any paper, where the
// picture, `whole` opaque at the pixel being drawn, has ended.
inline float lightness(float4 s, float space, float whole) {
    if (s.a < 0.75 * whole) return 2.0;
    float3 c = pow(clamp(toLinear(straight(s), space), 0.0, 1.0), float3(1.0 / 2.2));
    return luma(c);
}

// A pixel's color whatever its brightness, so a pixel partly ink, which is
// darker, still reads as the color beside the line.
inline float3 hueOf(float4 s, float space) {
    float3 c = pow(clamp(toLinear(straight(s), space), 0.0, 1.0), float3(1.0 / 2.2));
    return c / (luma(c) + 0.04);
}

// Point `i` of `count` spread evenly over a disk (a Vogel spiral).
inline float2 spread(int i, int count, float radius) {
    float a = float(i) * 2.39996323;
    return radius * sqrt((float(i) + 0.5) / float(count)) * float2(cos(a), sin(a));
}

// The share of a pixel that is ink. A line is darker than both sides of
// it some way across, so the paper beside it is the lighter, over eight
// ways across, of the darker of two sides: in a flat dark area, or at the
// edge of one, every way has a side as dark as the pixel. A way with
// nothing on both sides is across the picture's own corner, not a line.
inline float inkAt(coreimage::sampler pic, float2 d, float space, float width) {
    float4 s = pic.sample(pic.transform(d));
    if (s.a < 0.001) return 0.0;
    float here = lightness(s, space, s.a);
    float paper = here;
    for (int i = 0; i < 8; i++) {
        float a = float(i) * 0.392699082;
        float2 way = float2(cos(a), sin(a));
        float2 side = float2(0.0);
        for (int n = 1; n <= 4; n++) {
            float2 off = way * max(width * float(n) / 4.0, float(n) * 0.75);
            side = max(side, float2(lightness(pic.sample(pic.transform(d + off)), space, s.a),
                                    lightness(pic.sample(pic.transform(d - off)), space, s.a)));
        }
        float beside = min(side.x, side.y);
        if (beside <= 1.0) paper = max(paper, beside);
    }
    return clamp((paper - here) / max(paper - 0.12, 0.12), 0.0, 1.0);
}

extern "C" [[stitchable]] float4 amvRestoreLines(coreimage::sampler src, float space, coreimage::sampler reached, coreimage::sampler earlier,
                                                 float hasEarlier, float pass, float scale, float grow, float smoothing, float sensitivity,
                                                 float widest, float4 lineColor, float affectedOnly, float cleanEdges, float view,
                                                 float amount, coreimage::destination dest) {
    float2 d = dest.coord();
    float unit = max(scale, 0.35);
    if (pass < 0.5) {
        float4 now = reached.sample(reached.transform(d));
        float4 before = hasEarlier > 0.5 ? earlier.sample(earlier.transform(d)) : now;
        float ink = hasEarlier > 0.5 ? inkAt(earlier, d, space, widest * unit)
                                     : inkAt(reached, d, space, widest * unit);
        float kept = before.a > 0.001 ? clamp(now.a / before.a, 0.0, 1.0) : 0.0;
        return float4(ink, kept, before.a, 1.0);
    }
    if (pass < 1.5) {
        float4 here = src.sample(src.transform(d));
        // How much ink is around it, and the strongest. A speck has too
        // little to be a line, and a shadow or texture is nowhere near
        // black; a line thinner than a pixel is somewhere along it, so
        // each stretch goes by its strongest ink.
        float around = 0.0, strongest = 0.0;
        for (int y = -4; y <= 4; y++) {
            for (int x = -4; x <= 4; x++) {
                float r = src.sample(src.transform(d + float2(x, y) * 1.5 * unit)).r;
                around += r;
                strongest = max(strongest, r);
            }
        }
        for (int y = -1; y <= 1; y++) {
            for (int x = -1; x <= 1; x++) strongest = max(strongest, src.sample(src.transform(d + float2(x, y))).r);
        }
        // The ink blurred a little, so steps along a line even out, as a
        // share of the strongest, so a thin line is as solid as a thick
        // one. Much fainter ink beside a line is a narrow shadow.
        float sigma = max(mix(0.35, 1.9, smoothing) * unit, 0.35);
        float solid = clamp(strongest, 0.3, 1.0);
        float ink = 0.0, weight = 0.0;
        for (int y = -2; y <= 2; y++) {
            for (int x = -2; x <= 2; x++) {
                float w = exp(-0.5 * float(x * x + y * y));
                float r = src.sample(src.transform(d + float2(x, y) * sigma)).r / solid;
                ink += w * clamp((r - 0.35) / 0.4, 0.0, 1.0);
                weight += w;
            }
        }
        ink /= weight;
        float needed = mix(0.8, 0.1, sensitivity) * mix(0.65, 1.0, clamp(scale, 0.0, 1.0));
        ink *= smoothstep(0.025, 0.05, around / 81.0) * smoothstep(needed - 0.1, needed + 0.02, strongest);
        // How much of what is kept is around it.
        float kept = 0.0, opaque = here.b;
        for (int i = 0; i < 48; i++) {
            float4 wide = src.sample(src.transform(d + spread(i, 48, 8.0 * unit)));
            kept += wide.g * step(0.001, wide.b);
            opaque = max(opaque, wide.b);
        }
        if (affectedOnly > 0.5) ink *= smoothstep(0.04, 0.12, kept / 48.0);
        return float4(ink, here.g, opaque, 1.0);
    }

    float4 now = reached.sample(reached.transform(d));
    float4 map = src.sample(src.transform(d));
    // The line grown: the most ink within `grow` pixels, in rings close
    // enough that none falls between them.
    float ink = map.r, radius = grow * scale;
    if (radius > 0.01) {
        int rings = int(ceil(radius / 1.5));
        for (int r = 1; r <= rings; r++) {
            float at = radius * float(r) / float(rings);
            int points = clamp(int(ceil(at * 5.0)), 8, 64);
            for (int i = 0; i < points; i++) {
                float a = 6.283185307 * float(i) / float(points);
                ink = max(ink, src.sample(src.transform(d + at * float2(cos(a), sin(a)))).r);
            }
        }
    }
    // Its edge where the ink passes about a third, a pixel soft.
    float line = smoothstep(0.14, 0.46, ink) * map.b;

    float4 under = now;
    if (cleanEdges > 0.5 && hasEarlier > 0.5 && map.g < 0.999 && map.b > 0.001) {
        // Beside a line its ink and the color past it bleed into a pixel,
        // so a key leaves it out of what it keeps. One whose color is
        // nearer the kept pixels' around it than the cleared ones' joins
        // them, taking what they became.
        float3 keptHue = float3(0.0), clearedHue = float3(0.0);
        float keptCount = 0.0, clearedCount = 0.0, inked = 0.0, nearest = 1e6;
        float4 became = float4(0.0);
        for (int i = 0; i < 64; i++) {
            float2 off = spread(i, 64, 8.0 * unit);
            float4 m = src.sample(src.transform(d + off));
            inked = max(inked, m.r);
            float w = (1.0 - smoothstep(0.03, 0.2, m.r)) * step(0.001, m.b);
            float3 hue = hueOf(earlier.sample(earlier.transform(d + off)), space);
            keptHue += hue * w * m.g;
            keptCount += w * m.g;
            if (m.g > 0.9 && dot(off, off) < nearest) {
                nearest = dot(off, off);
                became = reached.sample(reached.transform(d + off));
            }
        }
        if (keptCount > 2.0 && inked > 0.25 && became.a > 0.0) {
            keptHue /= keptCount;
            // The color past the line, not that of other pixels the key
            // missed, which are near the kept one: the more apart from it
            // a cleared pixel's is, the more it counts.
            for (int i = 0; i < 64; i++) {
                float2 off = spread(i, 64, 8.0 * unit);
                float4 m = src.sample(src.transform(d + off));
                float3 hue = hueOf(earlier.sample(earlier.transform(d + off)), space);
                float apart = distance(hue, keptHue);
                float w = (1.0 - smoothstep(0.03, 0.2, m.r)) * step(0.001, m.b) * (1.0 - m.g) * apart * apart;
                clearedHue += hue * w;
                clearedCount += w;
            }
            float3 hue = hueOf(earlier.sample(earlier.transform(d)), space);
            float toKept = distance(hue, keptHue);
            float toCleared = clearedCount > 0.05 ? distance(hue, clearedHue / clearedCount) : 1e3;
            float joins = smoothstep(-0.06, 0.06, toCleared - toKept);
            under = mix(now, became, joins);
            under = under.a >= now.a ? under : now;
        }
    }
    float4 drawn = float4(fromLinear(toLinear(lineColor.rgb, 0.0), space), 1.0) * line;
    if (view > 0.5) return mix(now, drawn, amount);
    return mix(now, drawn + under * (1.0 - line), amount);
}
