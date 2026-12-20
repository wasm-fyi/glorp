module main;

import core.simd;
import math_simd;
import vae;

@nogc nothrow:

__gshared VaeModel g_model = void;
__gshared VaeBuffers g_buf = void;

pragma(inline, true)
ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    return h * 1099511628211UL;
}

void synthesizeTargetPatch(float* dst, uint patch_idx) {
    const size_t hw = PATCH_H * PATCH_W;
    float cx = 0.35f + 0.15f * cast(float)patch_idx;
    float cy = 0.45f + 0.10f * cast(float)patch_idx;

    for (size_t y = 0; y < PATCH_H; y++) {
        float fy = cast(float)y / cast(float)PATCH_H;
        for (size_t x = 0; x < PATCH_W; x++) {
            float fx = cast(float)x / cast(float)PATCH_W;
            float dx = fx - cx;
            float dy = fy - cy;
            float ring = cosfPure(sqrtfPure(dx * dx + dy * dy) * 18.0f);
            float stripes = sinfPure((fx * 12.0f + fy * 6.0f) + cast(float)patch_idx * 0.9f);
            float checker = ((x >> 2) ^ (y >> 2) ^ patch_idx) & 1 ? 0.35f : -0.35f;

            size_t idx = y * PATCH_W + x;
            dst[0 * hw + idx] = 0.7f * ring;
            dst[1 * hw + idx] = 0.65f * stripes;
            dst[2 * hw + idx] = 0.5f * checker + 0.3f * (fx - fy);
        }
    }
}

extern(C) ulong benchmark() {
    initModel(&g_model, 0x5641455F_44454330UL);
    ulong reparam_rng = 0xBEEF_CAFE_2026_0042UL;

    ulong h = 14695981039346656037UL;

    for (uint patch_idx = 0; patch_idx < 3; patch_idx++) {
        synthesizeTargetPatch(g_buf.target_patch.ptr, patch_idx);
        encodePatch(&g_model, &g_buf);
        VaeMetrics met = decodeAndMeasure(&g_model, &g_buf, &reparam_rng);

        int kl_q = cast(int)(met.kl_loss * 1000.0f);
        int mse_q = cast(int)(met.mse_loss * 10000.0f);
        int elbo_q = cast(int)(met.elbo * 10000.0f);
        h = fnv1a64(h, cast(uint)kl_q);
        h = fnv1a64(h, cast(uint)mse_q);
        h = fnv1a64(h, cast(uint)elbo_q);

        // Hash quantized reconstructed RGB patch using SIMD128 clamping + trunc_sat
        const size_t total = PATCH_C * PATCH_H * PATCH_W;
        float4 vscale = splat4(4096.0f);
        for (size_t i = 0; i < total; i += 4) {
            float4 vr = (*cast(const(float4)*)(g_buf.recon_patch.ptr + i)) * vscale;
            foreach (lane; 0 .. 4) {
                float val = vr[lane];
                if (val > 100000.0f) val = 100000.0f;
                if (val < -100000.0f) val = -100000.0f;
                h = fnv1a64(h, cast(uint)cast(int)val);
            }
        }
    }

    return h;
}
