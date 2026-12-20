#include "myers.hpp"
#include <string.h>
#include <wasm_simd128.h>

static inline v128_t add128(v128_t a, v128_t b) {
    v128_t sum = wasm_i64x2_add(a, b);
    v128_t sign = wasm_u64x2_splat(0x8000000000000000ULL);
    v128_t a_signed = wasm_v128_xor(a, sign);
    v128_t s_signed = wasm_v128_xor(sum, sign);
    /* carry[lane] = (sum[lane] <u a[lane]) ? -1 : 0 */
    v128_t carry_mask = wasm_i64x2_lt(s_signed, a_signed);
    v128_t carry_bit = wasm_u64x2_shr(carry_mask, 63);
    v128_t carry_to_hi = wasm_i64x2_shuffle(wasm_i64x2_splat(0), carry_bit, 0, 2);
    return wasm_i64x2_add(sum, carry_to_hi);
}

static inline v128_t shl1_128(v128_t v, uint64_t lsb) {
    v128_t shifted = wasm_i64x2_shl(v, 1);
    v128_t msb_lo = wasm_u64x2_shr(v, 63);
    v128_t carry_hi = wasm_i64x2_shuffle(wasm_u64x2_make(lsb, 0ULL), msb_lo, 0, 2);
    return wasm_v128_or(shifted, carry_hi);
}

static inline v128_t make_bit_mask_128(uint32_t bit_idx) {
    if (bit_idx < 64u) {
        return wasm_u64x2_make(1ULL << bit_idx, 0ULL);
    }
    return wasm_u64x2_make(0ULL, 1ULL << (bit_idx - 64u));
}

void myers_compile_pattern(MyersIndex &idx, const uint8_t *pat, uint32_t m) {
    if (m > 128u) m = 128u;
    idx.pat_len = m;
    memset(idx.peq_bytes, 0, sizeof(idx.peq_bytes));
    uint64_t *peq64 = (uint64_t *)idx.peq_bytes;
    for (uint32_t i = 0; i < m; i++) {
        uint8_t c = pat[i];
        if (i < 64u) {
            peq64[c * 2u] |= (1ULL << i);
        } else {
            peq64[c * 2u + 1u] |= (1ULL << (i - 64u));
        }
    }
}

uint32_t myers_global_distance_128(const MyersIndex &idx, const uint8_t *text, uint32_t n) {
    uint32_t m = idx.pat_len;
    if (m == 0u) return n;

    const v128_t *peq = (const v128_t *)idx.peq_bytes;
    v128_t pv = wasm_i64x2_splat(-1LL);
    v128_t mv = wasm_i64x2_splat(0LL);
    v128_t mask_m = make_bit_mask_128(m - 1u);
    int32_t score = (int32_t)m;

    for (uint32_t j = 0; j < n; j++) {
        v128_t eq = peq[text[j]];
        v128_t xv = wasm_v128_or(eq, mv);
        v128_t eq_and_pv = wasm_v128_and(eq, pv);
        v128_t xh = wasm_v128_or(wasm_v128_xor(add128(eq_and_pv, pv), pv), eq);

        v128_t ph = wasm_v128_or(mv, wasm_v128_not(wasm_v128_or(xh, pv)));
        v128_t mh = wasm_v128_and(pv, xh);

        if (wasm_v128_any_true(wasm_v128_and(ph, mask_m))) score++;
        if (wasm_v128_any_true(wasm_v128_and(mh, mask_m))) score--;

        ph = shl1_128(ph, 1ULL);
        mh = shl1_128(mh, 0ULL);

        pv = wasm_v128_or(mh, wasm_v128_not(wasm_v128_or(xv, ph)));
        mv = wasm_v128_and(ph, xv);
    }

    return (uint32_t)score;
}

uint32_t myers_search_128(const MyersIndex &idx, const uint8_t *text, uint32_t n,
                          uint32_t max_k, MyersMatch *out_matches, uint32_t max_matches) {
    uint32_t m = idx.pat_len;
    if (m == 0u) return 0u;

    const v128_t *peq = (const v128_t *)idx.peq_bytes;
    v128_t pv = wasm_i64x2_splat(-1LL);
    v128_t mv = wasm_i64x2_splat(0LL);
    v128_t mask_m = make_bit_mask_128(m - 1u);
    int32_t score = (int32_t)m;
    uint32_t hits = 0u;

    for (uint32_t j = 0; j < n; j++) {
        v128_t eq = peq[text[j]];
        v128_t xv = wasm_v128_or(eq, mv);
        v128_t eq_and_pv = wasm_v128_and(eq, pv);
        v128_t xh = wasm_v128_or(wasm_v128_xor(add128(eq_and_pv, pv), pv), eq);

        v128_t ph = wasm_v128_or(mv, wasm_v128_not(wasm_v128_or(xh, pv)));
        v128_t mh = wasm_v128_and(pv, xh);

        if (wasm_v128_any_true(wasm_v128_and(ph, mask_m))) score++;
        if (wasm_v128_any_true(wasm_v128_and(mh, mask_m))) score--;

        if ((uint32_t)score <= max_k) {
            if (hits < max_matches) {
                out_matches[hits++] = MyersMatch{j, (uint32_t)score};
            }
        }

        /* Semi-global search: Ph << 1 without setting bit 0 (free start position in text) */
        ph = shl1_128(ph, 0ULL);
        mh = shl1_128(mh, 0ULL);

        pv = wasm_v128_or(mh, wasm_v128_not(wasm_v128_or(xv, ph)));
        mv = wasm_v128_and(ph, xv);
    }

    return hits;
}

uint32_t wagner_fischer_distance(const uint8_t *pat, uint32_t m, const uint8_t *text, uint32_t n) {
    uint32_t dp[130];
    for (uint32_t i = 0; i <= m; i++) dp[i] = i;

    for (uint32_t j = 0; j < n; j++) {
        uint32_t prev = dp[0];
        dp[0] = j + 1u;
        for (uint32_t i = 1; i <= m; i++) {
            uint32_t cur = dp[i];
            uint32_t cost = (pat[i - 1u] == text[j]) ? 0u : 1u;
            uint32_t sub = prev + cost;
            uint32_t ins = dp[i - 1u] + 1u;
            uint32_t del = cur + 1u;
            uint32_t best = (sub < ins) ? sub : ins;
            if (del < best) best = del;
            dp[i] = best;
            prev = cur;
        }
    }
    return dp[m];
}
