#include "bitweaving.h"
#include <string.h>

static uint64_t make_guard_mask_lane(uint32_t bit_width, uint32_t codes_per_lane) {
    uint32_t seg = bit_width + 1u;
    uint64_t m = 0;
    for (uint32_t i = 0; i < codes_per_lane; i++) {
        m |= (1ULL << (i * seg + bit_width));
    }
    return m;
}

static uint64_t make_const_lane(uint32_t bit_width, uint32_t codes_per_lane, uint32_t c, bool with_guard) {
    uint32_t seg = bit_width + 1u;
    uint64_t code = (uint64_t)(c & ((1u << bit_width) - 1u));
    if (with_guard) code |= (1ULL << bit_width);
    uint64_t lane = 0;
    for (uint32_t i = 0; i < codes_per_lane; i++) {
        lane |= (code << (i * seg));
    }
    return lane;
}

void bw_col_init(BitWeavingHColumn *col, uint32_t bit_width, const uint32_t *values, uint32_t num_rows) {
    col->bit_width = bit_width;
    col->seg_width = bit_width + 1u;
    col->codes_per_lane = 64u / col->seg_width;
    col->codes_per_vec = 2u * col->codes_per_lane;
    col->num_rows = num_rows;
    col->num_vecs = (num_rows + col->codes_per_vec - 1u) / col->codes_per_vec;
    col->guard_mask_lane = make_guard_mask_lane(bit_width, col->codes_per_lane);
    col->vecs = (v128_t *)glorp_malloc((size_t)col->num_vecs * sizeof(v128_t));

    uint32_t val_mask = (1u << bit_width) - 1u;
    uint32_t row = 0;
    for (uint32_t v = 0; v < col->num_vecs; v++) {
        uint64_t lane0 = 0;
        uint64_t lane1 = 0;
        for (uint32_t i = 0; i < col->codes_per_lane && row < num_rows; i++, row++) {
            lane0 |= ((uint64_t)(values[row] & val_mask)) << (i * col->seg_width);
        }
        for (uint32_t i = 0; i < col->codes_per_lane && row < num_rows; i++, row++) {
            lane1 |= ((uint64_t)(values[row] & val_mask)) << (i * col->seg_width);
        }
        col->vecs[v] = wasm_i64x2_make((int64_t)lane0, (int64_t)lane1);
    }
}

static inline uint32_t extract_vec_mask(v128_t res, uint32_t bit_width, uint32_t codes_per_lane) {
    if (bit_width == 7u) {
        return (uint32_t)wasm_i8x16_bitmask(res) & 0xFFFFu;
    }
    if (bit_width == 15u) {
        return (uint32_t)wasm_i16x8_bitmask(res) & 0xFFu;
    }
    /* General extraction for k=10 (seg=11, 5 codes per 64-bit lane) */
    uint64_t lo = (uint64_t)wasm_i64x2_extract_lane(res, 0);
    uint64_t hi = (uint64_t)wasm_i64x2_extract_lane(res, 1);
    uint32_t seg = bit_width + 1u;
    uint32_t mask = 0;
    for (uint32_t i = 0; i < codes_per_lane; i++) {
        if ((lo >> (i * seg + bit_width)) & 1ULL) mask |= (1u << i);
        if ((hi >> (i * seg + bit_width)) & 1ULL) mask |= (1u << (i + codes_per_lane));
    }
    return mask;
}

uint32_t bw_col_scan(const BitWeavingHColumn *col, BwPredOp op, uint32_t c_lo, uint32_t c_hi, uint32_t *out_mask_words) {
    uint32_t mask_words = (col->num_rows + 31u) / 32u;
    memset(out_mask_words, 0, (size_t)mask_words * sizeof(uint32_t));

    v128_t m_guard = wasm_i64x2_splat((int64_t)col->guard_mask_lane);
    v128_t c_lo_zero = wasm_i64x2_splat((int64_t)make_const_lane(col->bit_width, col->codes_per_lane, c_lo, false));
    v128_t c_lo_guard = wasm_i64x2_splat((int64_t)make_const_lane(col->bit_width, col->codes_per_lane, c_lo, true));
    v128_t c_hi_guard = wasm_i64x2_splat((int64_t)make_const_lane(col->bit_width, col->codes_per_lane, c_hi, true));

    uint32_t total_hits = 0;
    uint32_t row_base = 0;
    uint32_t full_vec_mask = (1u << col->codes_per_vec) - 1u;

    for (uint32_t v = 0; v < col->num_vecs; v++) {
        v128_t x = col->vecs[v];
        v128_t pred;
        switch (op) {
            case BW_OP_EQ: {
                v128_t z = wasm_v128_xor(x, c_lo_zero);
                pred = wasm_v128_and(wasm_i64x2_sub(m_guard, z), m_guard);
                break;
            }
            case BW_OP_NE: {
                v128_t z = wasm_v128_xor(x, c_lo_zero);
                v128_t eq = wasm_v128_and(wasm_i64x2_sub(m_guard, z), m_guard);
                pred = wasm_v128_xor(eq, m_guard);
                break;
            }
            case BW_OP_GE: {
                v128_t xg = wasm_v128_or(x, m_guard);
                pred = wasm_v128_and(wasm_i64x2_sub(xg, c_lo_zero), m_guard);
                break;
            }
            case BW_OP_LT: {
                v128_t xg = wasm_v128_or(x, m_guard);
                v128_t ge = wasm_v128_and(wasm_i64x2_sub(xg, c_lo_zero), m_guard);
                pred = wasm_v128_xor(ge, m_guard);
                break;
            }
            case BW_OP_LE: {
                pred = wasm_v128_and(wasm_i64x2_sub(c_lo_guard, x), m_guard);
                break;
            }
            case BW_OP_GT: {
                v128_t le = wasm_v128_and(wasm_i64x2_sub(c_lo_guard, x), m_guard);
                pred = wasm_v128_xor(le, m_guard);
                break;
            }
            case BW_OP_BETWEEN:
            default: {
                v128_t ge = wasm_i64x2_sub(wasm_v128_or(x, m_guard), c_lo_zero);
                v128_t le = wasm_i64x2_sub(c_hi_guard, x);
                pred = wasm_v128_and(wasm_v128_and(ge, le), m_guard);
                break;
            }
        }

        uint32_t m = extract_vec_mask(pred, col->bit_width, col->codes_per_lane);
        uint32_t rem = col->num_rows - row_base;
        if (rem < col->codes_per_vec) {
            m &= (1u << rem) - 1u;
        } else {
            m &= full_vec_mask;
        }

        if (m != 0) {
            total_hits += (uint32_t)__builtin_popcount(m);
            uint32_t widx = row_base >> 5;
            uint32_t boff = row_base & 31u;
            out_mask_words[widx] |= (m << boff);
            if (boff + col->codes_per_vec > 32u && (widx + 1u) < mask_words) {
                out_mask_words[widx + 1u] |= (m >> (32u - boff));
            }
        }
        row_base += col->codes_per_vec;
    }

    return total_hits;
}

uint32_t bw_materialize_rows(const uint32_t *mask_words, uint32_t num_rows, uint32_t *out_rids) {
    uint32_t mask_cnt = (num_rows + 31u) / 32u;
    uint32_t n = 0;
    for (uint32_t wi = 0; wi < mask_cnt; wi++) {
        uint32_t w = mask_words[wi];
        uint32_t base = wi << 5;
        while (w != 0) {
            uint32_t bit = (uint32_t)__builtin_ctz(w);
            uint32_t rid = base + bit;
            if (rid < num_rows) {
                out_rids[n++] = rid;
            }
            w &= (w - 1u);
        }
    }
    return n;
}
