module main;

import core.simd;
import taubin;

@nogc nothrow:

align(16) __gshared float4[NUM_VERTS] g_pos = void;
align(16) __gshared float4[NUM_VERTS] g_delta = void;
__gshared float[NUM_VERTS] g_inv_val = void;
__gshared uint[NUM_TRIS * 3] g_tris = void;

pragma(inline, true)
ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

pragma(inline, true)
ulong hashFloat4(ulong h, float4 v, float scale) {
    float4 s = v * splat4(scale);
    foreach (lane; 0 .. 3) {
        float x = s[lane];
        if (x > 2147483520.0f) x = 2147483520.0f;
        if (x < -2147483520.0f) x = -2147483520.0f;
        int q = cast(int)x;
        h = fnv1a64(h, cast(uint)q);
    }
    return h;
}

extern(C) ulong benchmark() {
    generateNoisyTorus(g_pos.ptr, g_tris.ptr);
    computeValenceWeights(g_tris.ptr, NUM_TRIS, g_inv_val.ptr, NUM_VERTS);

    float vol_before = computeSignedVolume(g_pos.ptr, g_tris.ptr, NUM_TRIS);
    float energy_before = computeLaplacianEnergy(
        g_pos.ptr, g_delta.ptr, g_inv_val.ptr, g_tris.ptr, NUM_VERTS, NUM_TRIS);

    // Taubin (1995) shrinkage-free lambda/mu smoothing: k_pb = 1/lambda + 1/mu ≈ 0.10
    enum float LAMBDA = 0.38f;
    enum float MU = -0.395f;
    enum int ITERS = 36;

    for (int iter = 0; iter < ITERS; ++iter) {
        taubinSubstep(g_pos.ptr, g_delta.ptr, g_inv_val.ptr, g_tris.ptr, NUM_VERTS, NUM_TRIS, LAMBDA);
        taubinSubstep(g_pos.ptr, g_delta.ptr, g_inv_val.ptr, g_tris.ptr, NUM_VERTS, NUM_TRIS, MU);
    }

    float vol_after = computeSignedVolume(g_pos.ptr, g_tris.ptr, NUM_TRIS);
    float energy_after = computeLaplacianEnergy(
        g_pos.ptr, g_delta.ptr, g_inv_val.ptr, g_tris.ptr, NUM_VERTS, NUM_TRIS);

    // Verify both fairing and volume-preservation invariants
    if (energy_after >= 0.25f * energy_before) {
        return 0xBAD7A0B1UL;
    }
    float vol_abs = vol_before < 0.0f ? -vol_before : vol_before;
    float vol_diff = vol_after - vol_before;
    if (vol_diff < 0.0f) vol_diff = -vol_diff;
    if (vol_abs < 1.0f || vol_diff > 0.02f * vol_abs) {
        return 0xBAD7A0B2UL;
    }

    ulong hash = 14695981039346656037UL;
    for (size_t i = 0; i < NUM_VERTS; ++i) {
        hash = hashFloat4(hash, g_pos[i], 4096.0f);
    }
    hash = fnv1a64(hash, cast(uint)(cast(int)(vol_after * 1000.0f)));
    hash = fnv1a64(hash, cast(uint)(cast(int)(energy_after * 1000.0f)));
    return hash;
}
