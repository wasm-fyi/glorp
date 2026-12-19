#include "bitweaving.h"

#define KAT_ROWS   317u
#define SCAN_ROWS  16384u

static uint32_t g_col_a_raw[SCAN_ROWS];
static uint32_t g_col_b_raw[SCAN_ROWS];
static uint32_t g_col_c_raw[SCAN_ROWS];
static uint32_t g_mask_a[SCAN_ROWS / 32u + 2u];
static uint32_t g_mask_b[SCAN_ROWS / 32u + 2u];
static uint32_t g_mask_c[SCAN_ROWS / 32u + 2u];
static uint32_t g_rids[SCAN_ROWS];

static bool scalar_eval(BwPredOp op, uint32_t x, uint32_t lo, uint32_t hi) {
    switch (op) {
        case BW_OP_EQ: return x == lo;
        case BW_OP_NE: return x != lo;
        case BW_OP_LT: return x < lo;
        case BW_OP_LE: return x <= lo;
        case BW_OP_GT: return x > lo;
        case BW_OP_GE: return x >= lo;
        case BW_OP_BETWEEN: return x >= lo && x <= hi;
    }
    return false;
}

static uint64_t verify_bitweaving_kat(void) {
    const uint32_t widths[3] = { 7u, 10u, 15u };
    const BwPredOp ops[7] = {
        BW_OP_EQ, BW_OP_NE, BW_OP_LT, BW_OP_LE, BW_OP_GT, BW_OP_GE, BW_OP_BETWEEN
    };
    uint64_t rng = 0x13579bdf2468ace0ULL;

    for (uint32_t wi = 0; wi < 3; wi++) {
        uint32_t k = widths[wi];
        uint32_t mod = 1u << k;
        for (uint32_t i = 0; i < KAT_ROWS; i++) {
            g_col_a_raw[i] = (uint32_t)(glorp_splitmix64(&rng) % mod);
        }
        g_col_a_raw[0] = 0u;
        g_col_a_raw[1] = mod - 1u;
        g_col_a_raw[2] = mod / 2u;

        BitWeavingHColumn col;
        bw_col_init(&col, k, g_col_a_raw, KAT_ROWS);

        for (uint32_t oi = 0; oi < 7; oi++) {
            uint32_t lo = (oi == 0) ? (mod / 2u) : (uint32_t)(glorp_splitmix64(&rng) % mod);
            uint32_t hi = lo + (uint32_t)(glorp_splitmix64(&rng) % (mod - lo));
            uint32_t simd_hits = bw_col_scan(&col, ops[oi], lo, hi, g_mask_a);
            uint32_t rids_n = bw_materialize_rows(g_mask_a, KAT_ROWS, g_rids);
            if (simd_hits != rids_n) return 0xDEAD5001ULL;

            uint32_t ref_hits = 0;
            for (uint32_t r = 0; r < KAT_ROWS; r++) {
                bool bit = ((g_mask_a[r >> 5] >> (r & 31u)) & 1u) != 0;
                bool ref = scalar_eval(ops[oi], g_col_a_raw[r], lo, hi);
                if (bit != ref) return 0xDEAD5002ULL | ((uint64_t)k << 16) | oi;
                if (ref) ref_hits++;
            }
            if (simd_hits != ref_hits) return 0xDEAD5003ULL;
        }
    }
    return 0;
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t kat = verify_bitweaving_kat();
    if (kat != 0) return kat;

    glorp_heap_reset();
    uint64_t rng = 0x9e3779b97f4a7c15ULL;
    for (uint32_t i = 0; i < SCAN_ROWS; i++) {
        uint64_t r = glorp_splitmix64(&rng);
        g_col_a_raw[i] = (uint32_t)(r & 0x7FFFu);          /* 15-bit code (price/qty) */
        g_col_b_raw[i] = (uint32_t)((r >> 16) & 0x3FFu);   /* 10-bit code (discount/ship) */
        g_col_c_raw[i] = (uint32_t)((r >> 28) & 0x7Fu);    /* 7-bit code (region/status) */
    }

    BitWeavingHColumn col_a, col_b, col_c;
    bw_col_init(&col_a, 15u, g_col_a_raw, SCAN_ROWS);
    bw_col_init(&col_b, 10u, g_col_b_raw, SCAN_ROWS);
    bw_col_init(&col_c, 7u, g_col_c_raw, SCAN_ROWS);

    uint64_t h = glorp_fnv1a64_init();
    uint32_t mask_words = (SCAN_ROWS + 31u) / 32u;

    for (uint32_t q = 0; q < 12; q++) {
        uint32_t a_lo = 2500u + q * 400u;
        uint32_t a_hi = a_lo + 9500u;
        uint32_t b_th = 320u + q * 45u;
        uint32_t c_tag = (q * 11u) & 0x7Fu;

        uint32_t ca = bw_col_scan(&col_a, BW_OP_BETWEEN, a_lo, a_hi, g_mask_a);
        uint32_t cb = bw_col_scan(&col_b, BW_OP_LT, b_th, 0u, g_mask_b);
        uint32_t cc = bw_col_scan(&col_c, ((q & 1u) == 0u) ? BW_OP_GE : BW_OP_EQ, c_tag, 0u, g_mask_c);

        /* Conjunctive bitvector intersection across all 3 columns */
        for (uint32_t w = 0; w < mask_words; w++) {
            g_mask_a[w] = g_mask_a[w] & g_mask_b[w] & g_mask_c[w];
        }

        uint32_t matched = bw_materialize_rows(g_mask_a, SCAN_ROWS, g_rids);
        uint64_t sum_a = 0;
        for (uint32_t i = 0; i < matched; i++) {
            uint32_t rid = g_rids[i];
            sum_a += g_col_a_raw[rid] + g_col_b_raw[rid];
        }

        h = glorp_fnv1a64_u64(h, sum_a);
        h = glorp_fnv1a64_u64(h, (uint64_t)ca | ((uint64_t)cb << 20) | ((uint64_t)cc << 40));
        h = glorp_fnv1a64_u64(h, matched);
    }

    return h;
}
