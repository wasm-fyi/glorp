#include <stdint.h>
#include <stddef.h>
#include <math.h>
#include <wasm_simd128.h>

/*
 * Vectorized forward-backward Burg AR inner product over samples [start..end-1]:
 *   num = sum ef[i] * eb[i-1]
 *   den = sum (ef[i]^2 + eb[i-1]^2)
 * Uses Wasm 3.0 relaxed-SIMD FMA (wasm_f32x4_relaxed_madd).
 */
void ar_burg_accum_rsimd(const float *ef, const float *eb_prev, int32_t count,
                         float *out_num, float *out_den) {
    v128_t vnum = wasm_f32x4_const_splat(0.0f);
    v128_t vden = wasm_f32x4_const_splat(0.0f);
    int32_t i = 0;

    for (; i + 4 <= count; i += 4) {
        v128_t vf = wasm_v128_load(ef + i);
        v128_t vb = wasm_v128_load(eb_prev + i);
        vnum = wasm_f32x4_relaxed_madd(vf, vb, vnum);
        vden = wasm_f32x4_relaxed_madd(vf, vf, vden);
        vden = wasm_f32x4_relaxed_madd(vb, vb, vden);
    }

    float nbuf[4];
    float dbuf[4];
    wasm_v128_store(nbuf, vnum);
    wasm_v128_store(dbuf, vden);
    float num = nbuf[0] + nbuf[1] + nbuf[2] + nbuf[3];
    float den = dbuf[0] + dbuf[1] + dbuf[2] + dbuf[3];

    for (; i < count; i++) {
        float f = ef[i];
        float b = eb_prev[i];
        num += f * b;
        den += f * f + b * b;
    }

    *out_num = num;
    *out_den = den;
}

/*
 * In-place Burg lattice update for forward/backward prediction errors:
 *   ef_new[i] = ef[i] + km * eb_prev[i]
 *   eb_new[i] = eb_prev[i] + km * ef[i]
 * Operated over scratch buffers so eb_prev isn't clobbered before reading.
 */
void ar_burg_update_rsimd(const float *ef_in, const float *eb_prev, int32_t count,
                          float km, float *ef_out, float *eb_out) {
    v128_t vkm = wasm_f32x4_splat(km);
    int32_t i = 0;

    for (; i + 4 <= count; i += 4) {
        v128_t vf = wasm_v128_load(ef_in + i);
        v128_t vb = wasm_v128_load(eb_prev + i);
        v128_t new_f = wasm_f32x4_relaxed_madd(vb, vkm, vf);
        v128_t new_b = wasm_f32x4_relaxed_madd(vf, vkm, vb);
        wasm_v128_store(ef_out + i, new_f);
        wasm_v128_store(eb_out + i, new_b);
    }

    for (; i < count; i++) {
        float f = ef_in[i];
        float b = eb_prev[i];
        ef_out[i] = f + km * b;
        eb_out[i] = b + km * f;
    }
}

/*
 * Compute symmetric forward+backward AR prediction residual across frame[p..n-1]:
 *   e_fwd[i] = x[i] + sum_{k=1..p} a[k] * x[i-k]
 *   e_bwd[i] = x[i-p] + sum_{k=1..p} a[k] * x[i-p+k]
 * Combined residual magnitude = 0.5 * (|e_fwd| + |e_bwd|)
 * Uses relaxed FMA + relaxed min/max clamping.
 */
void ar_predict_resid_rsimd(const float *x, int32_t n, const float *a, int32_t p,
                            float *resid_out) {
    for (int32_t i = 0; i < p; i++) {
        resid_out[i] = 0.0f;
    }
    int32_t i = p;
    for (; i + 4 <= n - p; i += 4) {
        v128_t ef = wasm_v128_load(x + i);
        v128_t eb = wasm_v128_load(x + i);
        for (int32_t k = 1; k <= p; k++) {
            v128_t vak = wasm_f32x4_splat(a[k]);
            v128_t xprev = wasm_v128_load(x + i - k);
            v128_t xnext = wasm_v128_load(x + i + k);
            ef = wasm_f32x4_relaxed_madd(vak, xprev, ef);
            eb = wasm_f32x4_relaxed_madd(vak, xnext, eb);
        }
        v128_t abs_f = wasm_f32x4_abs(ef);
        v128_t abs_b = wasm_f32x4_abs(eb);
        v128_t comb = wasm_f32x4_relaxed_max(abs_f, abs_b);
        wasm_v128_store(resid_out + i, comb);
    }
    for (; i < n; i++) {
        float ef = x[i];
        for (int32_t k = 1; k <= p; k++) {
            ef += a[k] * x[i - k];
        }
        float af = fabsf(ef);
        float ab = af;
        if (i + p < n) {
            float eb = x[i];
            for (int32_t k = 1; k <= p; k++) {
                eb += a[k] * x[i + k];
            }
            ab = fabsf(eb);
        }
        resid_out[i] = (af > ab) ? af : ab;
    }
}

/*
 * Soft-clamp restored frame to [-1.25f, 1.25f] using relaxed min/max and
 * branchless laneselect for non-finite guard.
 */
void ar_clamp_frame_rsimd(float *x, int32_t n) {
    v128_t vlo = wasm_f32x4_splat(-1.25f);
    v128_t vhi = wasm_f32x4_splat(1.25f);
    v128_t vzero = wasm_f32x4_const_splat(0.0f);
    int32_t i = 0;

    for (; i + 4 <= n; i += 4) {
        v128_t v = wasm_v128_load(x + i);
        v128_t fin = wasm_f32x4_eq(v, v);
        v128_t safe = wasm_i32x4_relaxed_laneselect(v, vzero, fin);
        safe = wasm_f32x4_relaxed_max(safe, vlo);
        safe = wasm_f32x4_relaxed_min(safe, vhi);
        wasm_v128_store(x + i, safe);
    }
    for (; i < n; i++) {
        float v = x[i];
        if (!isfinite(v)) v = 0.0f;
        if (v < -1.25f) v = -1.25f;
        if (v > 1.25f) v = 1.25f;
        x[i] = v;
    }
}
