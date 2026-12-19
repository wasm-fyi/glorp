#include "goldilocks.hpp"
#include <string.h>

namespace gl64 {

uint64_t add_mod(uint64_t a, uint64_t b) {
    uint64_t s = a + b;
    uint64_t carry = (s < a) ? 1ULL : 0ULL;
    if (carry) {
        // s + (2^64 - MOD) = s + EPS; may carry once more? No, a,b < MOD => a+b-MOD < MOD < 2^64
        uint64_t s2 = s + static_cast<uint64_t>(EPS);
        if (s2 < s) {
            // Only possible if a or b >= MOD; handle safely
            s2 += static_cast<uint64_t>(EPS);
        }
        s = s2;
    }
    if (s >= MOD) s -= MOD;
    return s;
}

uint64_t sub_mod(uint64_t a, uint64_t b) {
    return (a >= b) ? (a - b) : (MOD - (b - a));
}

uint64_t mul_mod(uint64_t a, uint64_t b) {
    uint64_t a0 = a & 0xFFFFFFFFULL;
    uint64_t a1 = a >> 32;
    uint64_t b0 = b & 0xFFFFFFFFULL;
    uint64_t b1 = b >> 32;

    uint64_t p00 = a0 * b0;
    uint64_t p01 = a0 * b1;
    uint64_t p10 = a1 * b0;
    uint64_t p11 = a1 * b1;

    uint64_t mid = (p00 >> 32) + (p01 & 0xFFFFFFFFULL) + (p10 & 0xFFFFFFFFULL);
    uint64_t lo = (p00 & 0xFFFFFFFFULL) | (mid << 32);
    uint64_t hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32);

    uint64_t h0 = hi & 0xFFFFFFFFULL;
    uint64_t h1 = hi >> 32;
    // z = lo - h1 + h0 * (2^32 - 1) (mod p)
    uint64_t r = sub_mod(lo >= MOD ? lo - MOD : lo, h1);
    uint64_t term = (h0 << 32) - h0; // <= (2^32-1)*(2^32-1) < p
    return add_mod(r, term);
}

uint64_t pow_mod(uint64_t base, uint64_t exp) {
    uint64_t acc = 1ULL;
    uint64_t cur = (base >= MOD) ? (base % MOD) : base;
    while (exp > 0) {
        if (exp & 1ULL) acc = mul_mod(acc, cur);
        cur = mul_mod(cur, cur);
        exp >>= 1;
    }
    return acc;
}

uint64_t inv_mod(uint64_t a) {
    return pow_mod(a, MOD - 2ULL);
}

Vec4Split load_split4(const uint64_t *src) {
    // Load 4 x u64 as two v128s and deinterleave low/high 32-bit limbs
    v128_t v01 = wasm_v128_load(src);
    v128_t v23 = wasm_v128_load(src + 2);
    Vec4Split out;
    out.lo = wasm_i32x4_shuffle(v01, v23, 0, 2, 4, 6);
    out.hi = wasm_i32x4_shuffle(v01, v23, 1, 3, 5, 7);
    return out;
}

void store_split4(uint64_t *dst, Vec4Split v) {
    v128_t v01 = wasm_i32x4_shuffle(v.lo, v.hi, 0, 4, 1, 5);
    v128_t v23 = wasm_i32x4_shuffle(v.lo, v.hi, 2, 6, 3, 7);
    wasm_v128_store(dst, v01);
    wasm_v128_store(dst + 2, v23);
}

Vec4Split canon_split4(Vec4Split v) {
    const v128_t all_ones = wasm_i32x4_splat(-1);
    const v128_t zero = wasm_i32x4_splat(0);
    const v128_t one = wasm_i32x4_splat(1);

    v128_t hi_max = wasm_i32x4_eq(v.hi, all_ones);
    v128_t lo_nz = wasm_i32x4_ne(v.lo, zero);
    v128_t ge_p = wasm_v128_and(hi_max, lo_nz);

    v128_t red_lo = wasm_i32x4_sub(v.lo, one);
    Vec4Split out;
    out.lo = wasm_i32x4_relaxed_laneselect(red_lo, v.lo, ge_p);
    out.hi = wasm_i32x4_relaxed_laneselect(zero, v.hi, ge_p);
    return out;
}

Vec4Split add_split4(Vec4Split a, Vec4Split b) {
    v128_t sum_lo = wasm_i32x4_add(a.lo, b.lo);
    v128_t c0_mask = wasm_u32x4_lt(sum_lo, a.lo); // -1 if carry out of lo

    v128_t sum_hi_0 = wasm_i32x4_add(a.hi, b.hi);
    v128_t c1_a = wasm_u32x4_lt(sum_hi_0, a.hi);
    v128_t sum_hi = wasm_i32x4_sub(sum_hi_0, c0_mask);
    v128_t c1_b = wasm_u32x4_lt(sum_hi, sum_hi_0);
    v128_t carry_mask = wasm_v128_or(c1_a, c1_b); // -1 if >= 2^64

    // If carry_mask == -1, add EPS = 0xFFFFFFFF (which equals carry_mask!) to sum_lo
    v128_t adj_lo = wasm_i32x4_add(sum_lo, carry_mask);
    v128_t c2_mask = wasm_u32x4_lt(adj_lo, sum_lo);
    v128_t adj_hi = wasm_i32x4_sub(sum_hi, c2_mask);

    Vec4Split out;
    out.lo = wasm_i32x4_relaxed_laneselect(adj_lo, sum_lo, carry_mask);
    out.hi = wasm_i32x4_relaxed_laneselect(adj_hi, sum_hi, carry_mask);
    return canon_split4(out);
}

Vec4Split sub_split4(Vec4Split a, Vec4Split b) {
    v128_t diff_lo = wasm_i32x4_sub(a.lo, b.lo);
    v128_t b0_mask = wasm_u32x4_gt(diff_lo, a.lo); // -1 if borrow from lo

    v128_t diff_hi_0 = wasm_i32x4_sub(a.hi, b.hi);
    v128_t b1_a = wasm_u32x4_gt(diff_hi_0, a.hi);
    v128_t diff_hi = wasm_i32x4_add(diff_hi_0, b0_mask);
    v128_t b1_b = wasm_u32x4_gt(diff_hi, diff_hi_0);
    v128_t borrow_mask = wasm_v128_or(b1_a, b1_b); // -1 if a < b

    // If borrow_mask == -1, subtract EPS = 0xFFFFFFFF (which equals borrow_mask!)
    v128_t adj_lo = wasm_i32x4_sub(diff_lo, borrow_mask);
    v128_t b2_mask = wasm_u32x4_gt(adj_lo, diff_lo);
    v128_t adj_hi = wasm_i32x4_add(diff_hi, b2_mask);

    Vec4Split out;
    out.lo = wasm_i32x4_relaxed_laneselect(adj_lo, diff_lo, borrow_mask);
    out.hi = wasm_i32x4_relaxed_laneselect(adj_hi, diff_hi, borrow_mask);
    return out;
}

// Convert exact integer f64x2 (0 <= x < 2^52) into u64x2 via IEEE-754 2^52 bias trick
static inline v128_t f64x2_exact_to_u64x2(v128_t x) {
    const v128_t bias = wasm_f64x2_splat(4503599627370496.0); // 2^52
    const v128_t mask52 = wasm_i64x2_splat(0x000FFFFFFFFFFFFFULL);
    return wasm_v128_and(wasm_f64x2_add(x, bias), mask52);
}

// Convert 2-element u64x2 (each < 2^22) into f64x2 via IEEE-754 2^52 bias trick
static inline v128_t u64x2_small_to_f64x2(v128_t x) {
    const v128_t bias_bits = wasm_i64x2_splat(0x4330000000000000ULL);
    const v128_t bias_f = wasm_f64x2_splat(4503599627370496.0);
    return wasm_f64x2_sub(wasm_v128_or(x, bias_bits), bias_f);
}

// 2-lane 64x64 -> 128-bit product using 22+22+20-bit split limbs & f64x2.relaxed_madd
static inline void mul64x2_128(v128_t va, v128_t vb, v128_t &out_lo, v128_t &out_hi) {
    const v128_t m22 = wasm_i64x2_splat(0x3FFFFFULL);
    const v128_t m20 = wasm_i64x2_splat(0xFFFFFULL);

    v128_t a0 = u64x2_small_to_f64x2(wasm_v128_and(va, m22));
    v128_t a1 = u64x2_small_to_f64x2(wasm_v128_and(wasm_u64x2_shr(va, 22), m22));
    v128_t a2 = u64x2_small_to_f64x2(wasm_v128_and(wasm_u64x2_shr(va, 44), m20));

    v128_t b0 = u64x2_small_to_f64x2(wasm_v128_and(vb, m22));
    v128_t b1 = u64x2_small_to_f64x2(wasm_v128_and(wasm_u64x2_shr(vb, 22), m22));
    v128_t b2 = u64x2_small_to_f64x2(wasm_v128_and(wasm_u64x2_shr(vb, 44), m20));

    // Exact partial diagonals in f64x2 (max value 3 * 2^44 < 2^46 << 2^52)
    v128_t d0 = wasm_f64x2_mul(a0, b0);
    v128_t d1 = wasm_f64x2_relaxed_madd(a1, b0, wasm_f64x2_mul(a0, b1));
    v128_t d2 = wasm_f64x2_relaxed_madd(a2, b0, wasm_f64x2_relaxed_madd(a1, b1, wasm_f64x2_mul(a0, b2)));
    v128_t d3 = wasm_f64x2_relaxed_madd(a2, b1, wasm_f64x2_mul(a1, b2));
    v128_t d4 = wasm_f64x2_mul(a2, b2);

    uint64_t p0[2], p1[2], p2[2], p3[2], p4[2];
    wasm_v128_store(p0, f64x2_exact_to_u64x2(d0));
    wasm_v128_store(p1, f64x2_exact_to_u64x2(d1));
    wasm_v128_store(p2, f64x2_exact_to_u64x2(d2));
    wasm_v128_store(p3, f64x2_exact_to_u64x2(d3));
    wasm_v128_store(p4, f64x2_exact_to_u64x2(d4));

    uint64_t lo_arr[2], hi_arr[2];
    for (int lane = 0; lane < 2; lane++) {
        uint64_t c0 = p0[lane];
        uint64_t s0 = c0 & 0x3FFFFFULL;

        uint64_t c1 = p1[lane] + (c0 >> 22);
        uint64_t s1 = c1 & 0x3FFFFFULL;

        uint64_t c2 = p2[lane] + (c1 >> 22);
        uint64_t s2 = c2 & 0xFFFFFULL; // 20 bits to complete 64 bits (22+22+20 = 64)

        uint64_t c3 = p3[lane] + (c2 >> 20);
        // Note: d3 is at bit 66 (22+44 = 66), while c2>>20 is at bit 64!
        // Let's align cleanly: p2 is at bit 44; s2 is bits [44..63], so carry (c2 >> 20) is at bit 64,
        // while p3 is at bit 66 = 64 + 2!
        uint64_t upper = (c2 >> 20) + (p3[lane] << 2) + (p4[lane] << 24);
        lo_arr[lane] = s0 | (s1 << 22) | (s2 << 44);
        hi_arr[lane] = upper;
        (void)c3;
    }
    out_lo = wasm_v128_load(lo_arr);
    out_hi = wasm_v128_load(hi_arr);
}

Vec4Split mul_split4(Vec4Split a, Vec4Split b) {
    // Recombine into 2 pairs of u64x2 for 22-bit f64x2.relaxed_madd 128-bit product
    v128_t a01 = wasm_i32x4_shuffle(a.lo, a.hi, 0, 4, 1, 5);
    v128_t a23 = wasm_i32x4_shuffle(a.lo, a.hi, 2, 6, 3, 7);
    v128_t b01 = wasm_i32x4_shuffle(b.lo, b.hi, 0, 4, 1, 5);
    v128_t b23 = wasm_i32x4_shuffle(b.lo, b.hi, 2, 6, 3, 7);

    v128_t lo01, hi01, lo23, hi23;
    mul64x2_128(a01, b01, lo01, hi01);
    mul64x2_128(a23, b23, lo23, hi23);

    Vec4Split z_lo, h1_vec, h0_eps;
    z_lo.lo = wasm_i32x4_shuffle(lo01, lo23, 0, 2, 4, 6);
    z_lo.hi = wasm_i32x4_shuffle(lo01, lo23, 1, 3, 5, 7);

    v128_t h0 = wasm_i32x4_shuffle(hi01, hi23, 0, 2, 4, 6);
    v128_t h1 = wasm_i32x4_shuffle(hi01, hi23, 1, 3, 5, 7);

    // z_lo may be >= MOD (in [MOD, 2^64-1]); canon_split4 reduces it into [0, MOD)
    z_lo = canon_split4(z_lo);

    // h1 < 2^32 < MOD
    h1_vec.lo = h1;
    h1_vec.hi = wasm_i32x4_splat(0);

    // h0 * (2^32 - 1) = (h0 << 32) - h0, always < MOD
    // Using 32-bit limbs: (hi = h0, lo = 0) - (hi = 0, lo = h0):
    // If h0 == 0 -> (0, 0). Else lo = -h0, hi = h0 - 1.
    v128_t h0_nz = wasm_i32x4_ne(h0, wasm_i32x4_splat(0));
    h0_eps.lo = wasm_i32x4_sub(wasm_i32x4_splat(0), h0);
    h0_eps.hi = wasm_i32x4_relaxed_laneselect(
        wasm_i32x4_sub(h0, wasm_i32x4_splat(1)),
        wasm_i32x4_splat(0),
        h0_nz);

    Vec4Split diff = sub_split4(z_lo, h1_vec);
    return add_split4(diff, h0_eps);
}

} // namespace gl64
