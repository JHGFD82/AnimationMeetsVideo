// Levels: the tones from Input Black to Input White stretched to the
// whole range, bent by Gamma (above 1 brightens the midtones), then
// fitted between Output Black and Output White: all channels alike, then
// each by its own. Tones run from black (0) to reference white (1) in any
// color space, so HDR highlights above white carry on along the same line
// instead of being clipped.
static float3 amvLeveled(float3 t, float3 inBlack, float3 gamma, float3 inWhite, float3 outBlack, float3 outWhite) {
    float3 x = (t - inBlack) / max(inWhite - inBlack, 0.001);
    float3 bent = select(x, pow(max(x, 0.0), 1.0 / max(gamma, 0.01)), x > 0.0);
    return outBlack + bent * (outWhite - outBlack);
}

extern "C" [[stitchable]] float4 amvLevels(coreimage::sample_t s, float space,
                                           float allInBlack, float allGamma, float allInWhite, float allOutBlack, float allOutWhite,
                                           float redInBlack, float redGamma, float redInWhite, float redOutBlack, float redOutWhite,
                                           float greenInBlack, float greenGamma, float greenInWhite, float greenOutBlack, float greenOutWhite,
                                           float blueInBlack, float blueGamma, float blueInWhite, float blueOutBlack, float blueOutWhite,
                                           float amount) {
    float3 t = toTones(straight(s), space);
    t = amvLeveled(t, float3(allInBlack), float3(allGamma), float3(allInWhite), float3(allOutBlack), float3(allOutWhite));
    t = amvLeveled(t, float3(redInBlack, greenInBlack, blueInBlack), float3(redGamma, greenGamma, blueGamma),
                   float3(redInWhite, greenInWhite, blueInWhite), float3(redOutBlack, greenOutBlack, blueOutBlack),
                   float3(redOutWhite, greenOutWhite, blueOutWhite));
    return mixed(s, fromTones(t, space), amount);
}
