module main;

import types;
import kan_layer;
import grid_adapt;

extern (C) {
    void* memset(void* dst, int c, size_t n);
    float rt_sinf(float x);
    float rt_cosf(float x);
}

private __gshared KanWorkspace g_ws;

private ulong fnvMix64(ulong h, ulong v) {
    h ^= v;
    return h * 1099511628211UL;
}

private void synthBatchInputs(float* dst, size_t batch_size, size_t dim) {
    ulong rng = 0xCAFED00D12345678UL;
    for (size_t b = 0; b < batch_size; b++) {
        for (size_t i = 0; i < dim; i++) {
            rng += 0x9E3779B97F4A7C15UL;
            ulong z = rng;
            z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
            z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
            z ^= (z >> 31);
            float u = (cast(float)(z & 0xFFFFUL) / 65535.0f) * 2.0f - 1.0f;
            float s = rt_sinf(0.42f * cast(float)(b + 1) + 0.31f * cast(float)(i + 1));
            float c = rt_cosf(0.19f * cast(float)(b * 3 + i));
            dst[b * dim + i] = 0.75f * s + 0.35f * c + 0.25f * u;
        }
    }
}

extern (C) export ulong benchmark() {
    memset(&g_ws, 0, KanWorkspace.sizeof);

    initKanLayer(g_ws.l1, L1_IN, L1_OUT, COARSE_G, 0x1010202030304040UL);
    initKanLayer(g_ws.l2, L2_IN, L2_OUT, COARSE_G, 0x5050606070708080UL);
    initKanLayer(g_ws.l3, L3_IN, L3_OUT, COARSE_G, 0x9090A0A0B0B0C0C0UL);

    synthBatchInputs(g_ws.batch_in.ptr, BATCH_SIZE, L1_IN);

    ulong digest = 14695981039346656037UL;

    // Phase 1: Coarse-grid 3-layer KAN forward pass
    float reg1 = kanForwardLayer(g_ws.l1, g_ws.batch_in.ptr, g_ws.act_a.ptr, BATCH_SIZE, g_ws.basis_cache.ptr);
    float reg2 = kanForwardLayer(g_ws.l2, g_ws.act_a.ptr, g_ws.act_b.ptr, BATCH_SIZE, g_ws.basis_cache.ptr);
    float reg3 = kanForwardLayer(g_ws.l3, g_ws.act_b.ptr, g_ws.act_c.ptr, BATCH_SIZE, g_ws.basis_cache.ptr);

    digest = fnvMix64(digest, cast(ulong)cast(long)(reg1 * 100000.0f));
    digest = fnvMix64(digest, cast(ulong)cast(long)(reg2 * 100000.0f));
    digest = fnvMix64(digest, cast(ulong)cast(long)(reg3 * 100000.0f));

    for (size_t i = 0; i < BATCH_SIZE * L3_OUT; i++) {
        long q = cast(long)(g_ws.act_c[i] * 100000.0f);
        digest = fnvMix64(digest, cast(ulong)q);
    }

    // Phase 2: Adaptive knot refinement (G=8 -> G=14) via quantile blending + least-squares spline projection
    adaptKanGrid(g_ws.l1, g_ws.batch_in.ptr, BATCH_SIZE, FINE_G, g_ws);
    float reg1_fine = kanForwardLayer(g_ws.l1, g_ws.batch_in.ptr, g_ws.act_a.ptr, BATCH_SIZE, g_ws.basis_cache.ptr);

    adaptKanGrid(g_ws.l2, g_ws.act_a.ptr, BATCH_SIZE, FINE_G, g_ws);
    float reg2_fine = kanForwardLayer(g_ws.l2, g_ws.act_a.ptr, g_ws.act_b.ptr, BATCH_SIZE, g_ws.basis_cache.ptr);
    float reg3_fine = kanForwardLayer(g_ws.l3, g_ws.act_b.ptr, g_ws.act_c.ptr, BATCH_SIZE, g_ws.basis_cache.ptr);

    digest = fnvMix64(digest, cast(ulong)cast(long)(reg1_fine * 100000.0f));
    digest = fnvMix64(digest, cast(ulong)cast(long)(reg2_fine * 100000.0f));
    digest = fnvMix64(digest, cast(ulong)cast(long)(reg3_fine * 100000.0f));

    for (size_t i = 0; i < BATCH_SIZE * L3_OUT; i++) {
        long q = cast(long)(g_ws.act_c[i] * 100000.0f);
        digest = fnvMix64(digest, cast(ulong)q);
    }

    return digest;
}
