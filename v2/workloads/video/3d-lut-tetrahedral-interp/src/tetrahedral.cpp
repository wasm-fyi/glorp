#include "lut3d.hpp"
#include <wasm_simd128.h>

static inline float clampf(float x, float lo, float hi) {
    return x < lo ? lo : (x > hi ? hi : x);
}

static inline int clamp_idx(int v) {
    return v < 0 ? 0 : (v >= LUT_DIM ? LUT_DIM - 1 : v);
}

static inline v128_t load_lut(const Lut3D &lut, int r, int g, int b) {
    int idx = r + g * LUT_STRIDE_G + b * LUT_STRIDE_B;
    return wasm_v128_load(&lut.table[idx]);
}

static inline v128_t tet_blend(v128_t c0, v128_t cA, v128_t cB, v128_t c1, float w1, float w2, float w3) {
    // c0 + w1*(cA - c0) + w2*(cB - cA) + w3*(c1 - cB)
    v128_t d1 = wasm_f32x4_sub(cA, c0);
    v128_t d2 = wasm_f32x4_sub(cB, cA);
    v128_t d3 = wasm_f32x4_sub(c1, cB);

    v128_t res = wasm_f32x4_add(c0, wasm_f32x4_mul(wasm_f32x4_splat(w1), d1));
    res = wasm_f32x4_add(res, wasm_f32x4_mul(wasm_f32x4_splat(w2), d2));
    res = wasm_f32x4_add(res, wasm_f32x4_mul(wasm_f32x4_splat(w3), d3));
    return res;
}

void eval_tetrahedral_pixel(const Lut3D &lut, Color4 px, Color4 &out) {
    const float max_c = static_cast<float>(LUT_DIM - 1);
    float rx = clampf(px.r, 0.0f, 1.0f) * max_c;
    float gx = clampf(px.g, 0.0f, 1.0f) * max_c;
    float bx = clampf(px.b, 0.0f, 1.0f) * max_c;

    int r0 = static_cast<int>(rx);
    int g0 = static_cast<int>(gx);
    int b0 = static_cast<int>(bx);
    int r1 = clamp_idx(r0 + 1);
    int g1 = clamp_idx(g0 + 1);
    int b1 = clamp_idx(b0 + 1);

    float fx = rx - static_cast<float>(r0);
    float fy = gx - static_cast<float>(g0);
    float fz = bx - static_cast<float>(b0);

    v128_t c000 = load_lut(lut, r0, g0, b0);
    v128_t c111 = load_lut(lut, r1, g1, b1);
    v128_t res;

    // 6-simplex tetrahedral decomposition of the unit cell
    if (fx >= fy) {
        if (fy >= fz) {
            // T1: fx >= fy >= fz
            v128_t c100 = load_lut(lut, r1, g0, b0);
            v128_t c110 = load_lut(lut, r1, g1, b0);
            res = tet_blend(c000, c100, c110, c111, fx, fy, fz);
        } else if (fx >= fz) {
            // T2: fx >= fz > fy
            v128_t c100 = load_lut(lut, r1, g0, b0);
            v128_t c101 = load_lut(lut, r1, g0, b1);
            res = tet_blend(c000, c100, c101, c111, fx, fz, fy);
        } else {
            // T3: fz > fx >= fy
            v128_t c001 = load_lut(lut, r0, g0, b1);
            v128_t c101 = load_lut(lut, r1, g0, b1);
            res = tet_blend(c000, c001, c101, c111, fz, fx, fy);
        }
    } else {
        if (fz > fy) {
            // T6: fz > fy > fx
            v128_t c001 = load_lut(lut, r0, g0, b1);
            v128_t c011 = load_lut(lut, r0, g1, b1);
            res = tet_blend(c000, c001, c011, c111, fz, fy, fx);
        } else if (fz > fx) {
            // T5: fy >= fz > fx
            v128_t c010 = load_lut(lut, r0, g1, b0);
            v128_t c011 = load_lut(lut, r0, g1, b1);
            res = tet_blend(c000, c010, c011, c111, fy, fz, fx);
        } else {
            // T4: fy > fx >= fz
            v128_t c010 = load_lut(lut, r0, g1, b0);
            v128_t c110 = load_lut(lut, r1, g1, b0);
            res = tet_blend(c000, c010, c110, c111, fy, fx, fz);
        }
    }

    wasm_v128_store(&out, res);
}

void eval_trilinear_pixel(const Lut3D &lut, Color4 px, Color4 &out) {
    const float max_c = static_cast<float>(LUT_DIM - 1);
    float rx = clampf(px.r, 0.0f, 1.0f) * max_c;
    float gx = clampf(px.g, 0.0f, 1.0f) * max_c;
    float bx = clampf(px.b, 0.0f, 1.0f) * max_c;

    int r0 = static_cast<int>(rx);
    int g0 = static_cast<int>(gx);
    int b0 = static_cast<int>(bx);
    int r1 = clamp_idx(r0 + 1);
    int g1 = clamp_idx(g0 + 1);
    int b1 = clamp_idx(b0 + 1);

    v128_t fx = wasm_f32x4_splat(rx - static_cast<float>(r0));
    v128_t fy = wasm_f32x4_splat(gx - static_cast<float>(g0));
    v128_t fz = wasm_f32x4_splat(bx - static_cast<float>(b0));

    auto lerp = [](v128_t a, v128_t b, v128_t t) {
        return wasm_f32x4_add(a, wasm_f32x4_mul(t, wasm_f32x4_sub(b, a)));
    };

    v128_t c00 = lerp(load_lut(lut, r0, g0, b0), load_lut(lut, r1, g0, b0), fx);
    v128_t c10 = lerp(load_lut(lut, r0, g1, b0), load_lut(lut, r1, g1, b0), fx);
    v128_t c01 = lerp(load_lut(lut, r0, g0, b1), load_lut(lut, r1, g0, b1), fx);
    v128_t c11 = lerp(load_lut(lut, r0, g1, b1), load_lut(lut, r1, g1, b1), fx);

    v128_t c0 = lerp(c00, c10, fy);
    v128_t c1 = lerp(c01, c11, fy);
    wasm_v128_store(&out, lerp(c0, c1, fz));
}

void grade_frame_tetrahedral(const Lut3D &lut, const Color4 *src, Color4 *dst, int count) {
    for (int i = 0; i < count; ++i) {
        eval_tetrahedral_pixel(lut, src[i], dst[i]);
    }
}
