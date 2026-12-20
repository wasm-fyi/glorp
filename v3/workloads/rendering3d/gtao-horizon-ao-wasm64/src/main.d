module main;

import math3d;
import gbuffer;
import gtao;

extern(C) @nogc nothrow:

private ulong fnv1aU64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

private ulong fnv1aBytes(ulong h, const(ubyte)* p, size_t n) {
    for (size_t i = 0; i < n; i++) {
        h ^= cast(ulong)p[i];
        h *= 1099511628211UL;
    }
    return h;
}

private struct ProbeResult {
    bool ok;
    ulong digest;
}

private alias ProbeFn = ProbeResult function(const ref GBuffer, const ref GtaoResult);

private ProbeResult probeHorizonContrast(const ref GBuffer gb, const ref GtaoResult res) {
    ulong h = 14695981039346656037UL;
    size_t nPix = VIEW_W * VIEW_H;
    uint validCnt = 0;
    for (size_t i = 0; i < nPix; i++) {
        if (gb.valid[i] != 0) validCnt++;
        if ((i % 29) == 0) {
            h = fnv1aU64(h, cast(ulong)cast(int)(res.filteredAo[i] * 10000.0f));
        }
    }
    h = fnv1aU64(h, res.occludedPixels);
    h = fnv1aU64(h, res.openPixels);

    // Crevices/contact areas must have strong occlusion and open ground must stay near 1.0
    bool ok = validCnt > 6000 &&
              res.occludedPixels > 400 &&
              res.openPixels > 2000;
    return ProbeResult(ok, h);
}

private ProbeResult probeMultiBounceEnergy(const ref GBuffer gb, const ref GtaoResult res) {
    ulong h = 0xCBF29CE484222325UL;
    h = fnv1aU64(h, cast(ulong)cast(long)(res.rawAoSum * 100.0));
    h = fnv1aU64(h, cast(ulong)cast(long)(res.mbAoSum * 100.0));

    // Exercise sign-extension (byte -> int) + saturating float-to-int
    byte deltaTag = cast(byte)(cast(int)(res.occludedPixels % 200u) - 100);
    h = fnv1aU64(h, cast(ulong)cast(long)cast(int)deltaTag);

    // Multi-bounce AO must always recover energy relative to single-bounce AO
    bool ok = res.mbAoSum > res.rawAoSum && res.rawAoSum > 2000.0;
    return ProbeResult(ok, h);
}

ulong benchmark() {
    glorp_heap_reset();

    GBuffer gb = renderSceneGBuffer();
    GtaoResult res = computeGtao(gb);

    ProbeFn[2] probes = [&probeHorizonContrast, &probeMultiBounceEnergy];
    ulong acc = 14695981039346656037UL;
    for (int i = 0; i < 2; i++) {
        ProbeResult pr = probes[i](gb, res);
        if (!pr.ok) return 0xDEAD0001UL + cast(ulong)i;
        acc = fnv1aU64(acc, pr.digest);
    }

    acc = fnv1aBytes(acc, res.rgb, VIEW_W * VIEW_H * 3);
    return acc;
}
