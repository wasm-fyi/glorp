module metrics;

import types;

extern (C) @nogc nothrow:

struct DenoiseReport {
    ulong mseNoisyQ8;
    ulong mseBasicQ8;
    ulong mseFinalQ8;
    ulong digest;
}

pragma(inline, true)
private ulong mix64(ulong h, ulong x) @nogc nothrow {
    h ^= x;
    h *= 0x100000001B3UL;
    h ^= (h >> 33);
    h *= 0xFF51AFD7ED558CCDUL;
    h ^= (h >> 33);
    return h;
}

DenoiseReport evaluateAndHash(
    const VideoWorkspace* ws,
    ulong s1Retained,
    ulong s2Matched
) @nogc nothrow {
    double errNoisy = 0.0;
    double errBasic = 0.0;
    double errFinal = 0.0;

    ulong h = 0xCBF29CE484222325UL;
    h = mix64(h, s1Retained);
    h = mix64(h, s2Matched);

    for (size_t i = 0; i < TOTAL_PIXELS; i++) {
        const double c = cast(double)ws.clean[i];
        const double dn = cast(double)ws.noisy[i] - c;
        const double db = cast(double)ws.basic[i] - c;
        const double df = cast(double)ws.finalImg[i] - c;

        errNoisy += dn * dn;
        errBasic += db * db;
        errFinal += df * df;

        // Quantize denoised pixels to Q4 fixed-point (0..4080) for rock-solid
        // cross-engine bit-exactness while capturing sub-pixel Wiener precision
        const uint qb = cast(uint)(ws.basic[i] * 16.0f + 0.5f);
        const uint qf = cast(uint)(ws.finalImg[i] * 16.0f + 0.5f);
        const ulong packed = (cast(ulong)qf << 16) | cast(ulong)qb;
        h = (h ^ packed) * 0x100000001B3UL;
    }

    const double invN = 256.0 / cast(double)TOTAL_PIXELS;
    DenoiseReport rep;
    rep.mseNoisyQ8 = cast(ulong)(errNoisy * invN + 0.5);
    rep.mseBasicQ8 = cast(ulong)(errBasic * invN + 0.5);
    rep.mseFinalQ8 = cast(ulong)(errFinal * invN + 0.5);

    // Fold quality progression flag (verifying genuine denoising gain: final < basic < noisy)
    const ulong qualityOk = (rep.mseFinalQ8 < rep.mseBasicQ8 && rep.mseBasicQ8 < rep.mseNoisyQ8) ? 1UL : 0UL;
    h = mix64(h, rep.mseNoisyQ8);
    h = mix64(h, rep.mseBasicQ8);
    h = mix64(h, rep.mseFinalQ8);
    h = mix64(h, qualityOk);
    rep.digest = h;
    return rep;
}
