#include <stddef.h>
#include <stdint.h>
#include <wasm_simd128.h>

#define XXH_INLINE_ALL
#define XXH_NO_STDLIB
#define XXH_NO_XXH3
#include "xxhash.h"

/* Freestanding memory primitives for D -betterC on wasm64 */
void *memcpy(void *dst, const void *src, size_t n) {
    __builtin_memcpy(dst, src, n);
    return dst;
}

void *memmove(void *dst, const void *src, size_t n) {
    uint8_t *d = (uint8_t *)dst;
    const uint8_t *s = (const uint8_t *)src;
    if (d < s) {
        for (size_t i = 0; i < n; i++) d[i] = s[i];
    } else if (d > s) {
        for (size_t i = n; i > 0; i--) d[i - 1] = s[i - 1];
    }
    return dst;
}

void *memset(void *dst, int c, size_t n) {
    __builtin_memset(dst, c, n);
    return dst;
}

/*
 * Vectorized CFL acoustic wave speed max using Wasm 3.0 relaxed-SIMD
 * (wasm_f32x4_relaxed_max on strictly positive, finite wave speeds).
 */
float simd_max_wavespeed(const float *rho, const float *u, const float *v,
                         const float *p, uint32_t count) {
    const v128_t v_gamma = wasm_f32x4_splat(1.2f);
    const v128_t v_eps   = wasm_f32x4_splat(1.0e-4f);
    v128_t vmax = wasm_f32x4_splat(1.0f);

    uint32_t i = 0;
    for (; i + 4 <= count; i += 4) {
        v128_t vr = wasm_f32x4_relaxed_max(wasm_v128_load(rho + i), v_eps);
        v128_t vp = wasm_f32x4_relaxed_max(wasm_v128_load(p + i), v_eps);
        v128_t vu = wasm_f32x4_abs(wasm_v128_load(u + i));
        v128_t vv = wasm_f32x4_abs(wasm_v128_load(v + i));
        v128_t vc = wasm_f32x4_sqrt(wasm_f32x4_div(wasm_f32x4_mul(v_gamma, vp), vr));
        v128_t ws = wasm_f32x4_add(wasm_f32x4_relaxed_max(vu, vv), vc);
        vmax = wasm_f32x4_relaxed_max(vmax, ws);
    }

    float lanes[4];
    wasm_v128_store(lanes, vmax);
    float res = lanes[0];
    if (lanes[1] > res) res = lanes[1];
    if (lanes[2] > res) res = lanes[2];
    if (lanes[3] > res) res = lanes[3];

    for (; i < count; i++) {
        float r = rho[i] > 1.0e-4f ? rho[i] : 1.0e-4f;
        float pr = p[i] > 1.0e-4f ? p[i] : 1.0e-4f;
        float au = u[i] < 0.0f ? -u[i] : u[i];
        float av = v[i] < 0.0f ? -v[i] : v[i];
        float c = __builtin_sqrtf(1.2f * pr / r);
        float ws = (au > av ? au : av) + c;
        if (ws > res) res = ws;
    }
    return res;
}

/*
 * Vectorized SSP-RK3 stage combination with positivity floor enforcement
 * using Wasm 3.0 relaxed-SIMD laneselect (canonical comparison mask -> bit-exact).
 */
void simd_ssp_rk3_blend(float *dst, const float *u0, const float *u1,
                        const float *rhs, float c0, float c1, float cdt,
                        float floor_val, uint32_t count) {
    const v128_t vc0 = wasm_f32x4_splat(c0);
    const v128_t vc1 = wasm_f32x4_splat(c1);
    const v128_t vdt = wasm_f32x4_splat(cdt);
    const v128_t vfl = wasm_f32x4_splat(floor_val);

    uint32_t i = 0;
    for (; i + 4 <= count; i += 4) {
        v128_t a = wasm_f32x4_mul(vc0, wasm_v128_load(u0 + i));
        v128_t b = wasm_f32x4_mul(vc1, wasm_v128_load(u1 + i));
        v128_t d = wasm_f32x4_mul(vdt, wasm_v128_load(rhs + i));
        v128_t res = wasm_f32x4_add(wasm_f32x4_add(a, b), d);
        v128_t mask = wasm_f32x4_gt(res, vfl);
        res = wasm_i32x4_relaxed_laneselect(res, vfl, mask);
        wasm_v128_store(dst + i, res);
    }
    for (; i < count; i++) {
        float val = c0 * u0[i] + c1 * u1[i] + cdt * rhs[i];
        dst[i] = val > floor_val ? val : floor_val;
    }
}

/*
 * Quantize final conservative hydrodynamics fields via relaxed_trunc_f32x4_s
 * (strictly clamped to finite in-range floats) and digest with vendored xxHash64.
 */
static int32_t qbuf[20480];

uint64_t simd_hash_fields(const float *r, const float *ru, const float *rv,
                          const float *rE, const float *rZ,
                          uint32_t count, uint64_t seed) {
    const v128_t vscale = wasm_f32x4_splat(1000.0f);
    const v128_t vlo    = wasm_f32x4_splat(-1.0e8f);
    const v128_t vhi    = wasm_f32x4_splat( 1.0e8f);
    const float *fields[5] = { r, ru, rv, rE, rZ };

    uint32_t out_pos = 0;
    for (int f = 0; f < 5; f++) {
        const float *src = fields[f];
        uint32_t i = 0;
        for (; i + 4 <= count; i += 4) {
            v128_t v = wasm_f32x4_mul(wasm_v128_load(src + i), vscale);
            v = wasm_f32x4_min(wasm_f32x4_max(v, vlo), vhi);
            v128_t q = wasm_i32x4_relaxed_trunc_f32x4(v);
            wasm_v128_store(qbuf + out_pos, q);
            out_pos += 4;
        }
        for (; i < count; i++) {
            float v = src[i] * 1000.0f;
            if (v < -1.0e8f) v = -1.0e8f;
            if (v >  1.0e8f) v =  1.0e8f;
            qbuf[out_pos++] = (int32_t)v;
        }
    }
    return (uint64_t)XXH64(qbuf, (size_t)out_pos * sizeof(int32_t), (XXH64_hash_t)seed);
}
