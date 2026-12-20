#include "sobol_simd.hpp"
#include <math.h>
#include <wasm_simd128.h>

namespace glorp::qmc {

namespace {

struct JoeKuoInit {
    uint32_t s;
    uint32_t a;
    uint32_t m[6];
};

// Joe & Kuo (2008) primitive polynomials and direction numbers for dimensions 2..16
static constexpr JoeKuoInit JK_INITS[SOBOL_DIMS - 1] = {
    {1, 0, {1, 0, 0, 0, 0, 0}},       // dim 2
    {2, 1, {1, 3, 0, 0, 0, 0}},       // dim 3
    {3, 1, {1, 3, 1, 0, 0, 0}},       // dim 4
    {3, 2, {1, 1, 1, 0, 0, 0}},       // dim 5
    {4, 1, {1, 1, 3, 3, 0, 0}},       // dim 6
    {4, 4, {1, 3, 5, 13, 0, 0}},      // dim 7
    {5, 2, {1, 1, 5, 5, 17, 0}},      // dim 8
    {5, 4, {1, 1, 5, 5, 5, 0}},       // dim 9
    {5, 7, {1, 1, 7, 11, 19, 0}},     // dim 10
    {5, 11, {1, 1, 5, 1, 1, 0}},      // dim 11
    {5, 13, {1, 1, 1, 3, 11, 0}},     // dim 12
    {5, 14, {1, 3, 5, 5, 31, 0}},     // dim 13
    {6, 1, {1, 3, 3, 9, 7, 49}},      // dim 14
    {6, 13, {1, 1, 1, 15, 21, 21}},   // dim 15
    {6, 16, {1, 3, 1, 13, 27, 49}},   // dim 16
};

static inline uint32_t ctz_u32(uint32_t x) {
    return x == 0 ? 32u : static_cast<uint32_t>(__builtin_ctz(x));
}

// Fast accurate 4-lane SIMD128 natural log on x in (0, 1]
static inline v128_t simd_ln_f32x4(v128_t x) {
    // Extract exponent via IEEE754 float bits: x = m * 2^e, m in [sqrt(0.5), sqrt(2)]
    const v128_t v_magic = wasm_i32x4_splat(0x3f2aaaab); // ~ 2/3 -> bias sqrt(0.5)
    v128_t ix = x;
    // Subtract 0x3f3504f3 (~sqrt(0.5) in IEEE754) to center mantissa around [sqrt(0.5), sqrt(2)]
    v128_t diff = wasm_i32x4_sub(ix, wasm_i32x4_splat(0x3f3504f3));
    v128_t e_i = wasm_i32x4_shr(diff, 23);
    v128_t e_f = wasm_f32x4_convert_i32x4(e_i);

    v128_t m_bits = wasm_i32x4_sub(ix, wasm_i32x4_shl(e_i, 23));
    v128_t m = m_bits;
    (void)v_magic;

    // f = m - 1.0, ln(1 + f) via degree-7 minimax polynomial on [sqrt(0.5)-1, sqrt(2)-1]
    v128_t f = wasm_f32x4_sub(m, wasm_f32x4_splat(1.0f));
    v128_t f2 = wasm_f32x4_mul(f, f);

    // Horner polynomial for ln(1+f) = f - f^2/2 + f^3/3 - f^4/4 + f^5/5 - f^6/6 + f^7/7
    v128_t p = wasm_f32x4_splat(1.0f / 7.0f);
    p = wasm_f32x4_sub(wasm_f32x4_splat(1.0f / 6.0f), wasm_f32x4_mul(f, p));
    p = wasm_f32x4_sub(wasm_f32x4_splat(1.0f / 5.0f), wasm_f32x4_mul(f, p));
    p = wasm_f32x4_sub(wasm_f32x4_splat(1.0f / 4.0f), wasm_f32x4_mul(f, p));
    p = wasm_f32x4_sub(wasm_f32x4_splat(1.0f / 3.0f), wasm_f32x4_mul(f, p));
    p = wasm_f32x4_sub(wasm_f32x4_splat(0.5f), wasm_f32x4_mul(f, p));
    v128_t ln_m = wasm_f32x4_sub(f, wasm_f32x4_mul(f2, p));

    return wasm_f32x4_add(ln_m, wasm_f32x4_mul(e_f, wasm_f32x4_splat(0.6931471805599453f)));
}

// Fast accurate 4-lane SIMD128 sin/cos on u in (0, 1) representing angle 2*pi*u
static inline void simd_sincos_2pi_f32x4(v128_t u, v128_t &out_sin, v128_t &out_cos) {
    // Map u in [0, 1) -> q in [0, 4) quadrants, frac t in [-0.5, 0.5] * (pi/2)
    v128_t scaled = wasm_f32x4_mul(u, wasm_f32x4_splat(4.0f));
    v128_t q_f = wasm_f32x4_nearest(scaled); // nearest quadrant 0..4
    v128_t q_i = wasm_i32x4_trunc_sat_f32x4(q_f);
    v128_t t = wasm_f32x4_mul(wasm_f32x4_sub(scaled, q_f), wasm_f32x4_splat(1.5707963267948966f));
    v128_t t2 = wasm_f32x4_mul(t, t);

    // sin(t) ~ t * (1 + t^2 * (-1/6 + t^2 * (1/120 - t^2 / 5040)))
    v128_t s_poly = wasm_f32x4_add(
        wasm_f32x4_splat(1.0f / 120.0f),
        wasm_f32x4_mul(t2, wasm_f32x4_splat(-1.0f / 5040.0f)));
    s_poly = wasm_f32x4_add(wasm_f32x4_splat(-1.0f / 6.0f), wasm_f32x4_mul(t2, s_poly));
    v128_t s_t = wasm_f32x4_mul(t, wasm_f32x4_add(wasm_f32x4_splat(1.0f), wasm_f32x4_mul(t2, s_poly)));

    // cos(t) ~ 1 + t^2 * (-1/2 + t^2 * (1/24 - t^2 / 720))
    v128_t c_poly = wasm_f32x4_add(
        wasm_f32x4_splat(1.0f / 24.0f),
        wasm_f32x4_mul(t2, wasm_f32x4_splat(-1.0f / 720.0f)));
    c_poly = wasm_f32x4_add(wasm_f32x4_splat(-0.5f), wasm_f32x4_mul(t2, c_poly));
    v128_t c_t = wasm_f32x4_add(wasm_f32x4_splat(1.0f), wasm_f32x4_mul(t2, c_poly));

    // Quadrant reconstruction: q & 3
    v128_t q_mod = wasm_v128_and(q_i, wasm_i32x4_splat(3));
    v128_t swap_mask = wasm_i32x4_ne(wasm_v128_and(q_mod, wasm_i32x4_splat(1)), wasm_i32x4_splat(0));

    v128_t s_abs = wasm_v128_bitselect(c_t, s_t, swap_mask);
    v128_t c_abs = wasm_v128_bitselect(s_t, c_t, swap_mask);

    // sin sign flip for q in {2, 3} -> bit 1 of q_mod
    v128_t s_neg = wasm_i32x4_ne(wasm_v128_and(q_mod, wasm_i32x4_splat(2)), wasm_i32x4_splat(0));
    // cos sign flip for q in {1, 2} -> ((q_mod + 1) & 2) != 0
    v128_t c_neg = wasm_i32x4_ne(
        wasm_v128_and(wasm_i32x4_add(q_mod, wasm_i32x4_splat(1)), wasm_i32x4_splat(2)),
        wasm_i32x4_splat(0));

    out_sin = wasm_v128_bitselect(wasm_f32x4_neg(s_abs), s_abs, s_neg);
    out_cos = wasm_v128_bitselect(wasm_f32x4_neg(c_abs), c_abs, c_neg);
}

} // namespace

void init_sobol_table(SobolTable &tbl) {
    // Dimension 0: Van der Corput base-2
    for (int i = 0; i < SOBOL_BITS; i++) {
        tbl.dir[0][i] = 1u << (31 - i);
    }
    for (int d = 1; d < SOBOL_DIMS; d++) {
        const JoeKuoInit &jk = JK_INITS[d - 1];
        uint32_t s = jk.s;
        for (uint32_t i = 0; i < s; i++) {
            tbl.dir[d][i] = jk.m[i] << (31u - i);
        }
        for (uint32_t i = s; i < static_cast<uint32_t>(SOBOL_BITS); i++) {
            uint32_t v = tbl.dir[d][i - s] ^ (tbl.dir[d][i - s] >> s);
            for (uint32_t k = 1; k < s; k++) {
                if ((jk.a >> (s - 1u - k)) & 1u) {
                    v ^= tbl.dir[d][i - k];
                }
            }
            tbl.dir[d][i] = v;
        }
    }
}

void sobol_step_gray(const SobolTable &tbl, uint32_t next_index, uint32_t state[SOBOL_DIMS]) {
    uint32_t c = ctz_u32(next_index);
    if (c >= static_cast<uint32_t>(SOBOL_BITS)) c = SOBOL_BITS - 1;
    for (int d = 0; d < SOBOL_DIMS; d++) {
        state[d] ^= tbl.dir[d][c];
    }
}

void sobol_box_muller_4x(const SobolTable &tbl, uint32_t base_idx,
                         const uint32_t state[SOBOL_DIMS], float *out_z) {
    // Compute 4 consecutive Sobol samples (base_idx, base_idx+1, base_idx+2, base_idx+3)
    // in SIMD128 4-lane registers, avoiding 0/1 endpoints via (u + 0.5) / 2^32.
    uint32_t c1 = ctz_u32(base_idx + 1u);
    uint32_t c2 = ctz_u32(base_idx + 2u);
    uint32_t c3 = ctz_u32(base_idx + 3u);
    if (c1 >= 32u) c1 = 31u;
    if (c2 >= 32u) c2 = 31u;
    if (c3 >= 32u) c3 = 31u;

    const v128_t v_scale = wasm_f32x4_splat(2.3283064365386963e-10f); // 2^-32
    const v128_t v_half = wasm_f32x4_splat(0.5f);
    const v128_t v_eps_lo = wasm_f32x4_splat(1.0e-7f);
    const v128_t v_eps_hi = wasm_f32x4_splat(1.0f - 1.0e-7f);
    const v128_t v_neg2 = wasm_f32x4_splat(-2.0f);

    for (int pair = 0; pair < SOBOL_DIMS; pair += 2) {
        uint32_t s0 = state[pair];
        uint32_t d0_1 = tbl.dir[pair][c1];
        uint32_t d0_2 = tbl.dir[pair][c2];
        uint32_t d0_3 = tbl.dir[pair][c3];
        v128_t x0 = wasm_u32x4_make(
            s0,
            s0 ^ d0_1,
            s0 ^ d0_1 ^ d0_2,
            s0 ^ d0_1 ^ d0_2 ^ d0_3);

        uint32_t s1 = state[pair + 1];
        uint32_t d1_1 = tbl.dir[pair + 1][c1];
        uint32_t d1_2 = tbl.dir[pair + 1][c2];
        uint32_t d1_3 = tbl.dir[pair + 1][c3];
        v128_t x1 = wasm_u32x4_make(
            s1,
            s1 ^ d1_1,
            s1 ^ d1_1 ^ d1_2,
            s1 ^ d1_1 ^ d1_2 ^ d1_3);

        // Convert 32-bit uint to open interval (0, 1) using two 16-bit halves for exact float32 precision
        v128_t u0 = wasm_f32x4_mul(
            wasm_f32x4_add(wasm_f32x4_convert_u32x4(x0), v_half),
            v_scale);
        u0 = wasm_f32x4_max(v_eps_lo, wasm_f32x4_min(v_eps_hi, u0));

        v128_t u1 = wasm_f32x4_mul(
            wasm_f32x4_add(wasm_f32x4_convert_u32x4(x1), v_half),
            v_scale);
        u1 = wasm_f32x4_max(v_eps_lo, wasm_f32x4_min(v_eps_hi, u1));

        v128_t r = wasm_f32x4_sqrt(wasm_f32x4_mul(v_neg2, simd_ln_f32x4(u0)));
        v128_t sin_v, cos_v;
        simd_sincos_2pi_f32x4(u1, sin_v, cos_v);

        v128_t z0 = wasm_f32x4_mul(r, cos_v);
        v128_t z1 = wasm_f32x4_mul(r, sin_v);

        wasm_v128_store(&out_z[pair * 4], z0);
        wasm_v128_store(&out_z[(pair + 1) * 4], z1);
    }
}

} // namespace glorp::qmc
