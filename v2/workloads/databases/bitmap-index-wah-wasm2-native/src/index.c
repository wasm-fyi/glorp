#include "index.h"
#include "glorp_shim.h"
#include <stdlib.h>
#include <string.h>

static inline void dense_set(uint64_t *words, uint32_t row) {
    words[row >> 6] |= (1ULL << (row & 63u));
}

static void dense_op(uint64_t *dst, const uint64_t *a, const uint64_t *b, WahOp op) {
    for (size_t i = 0; i < DENSE_WORDS; i++) {
        switch (op) {
            case WAH_OP_AND:    dst[i] = a[i] & b[i]; break;
            case WAH_OP_OR:     dst[i] = a[i] | b[i]; break;
            case WAH_OP_XOR:    dst[i] = a[i] ^ b[i]; break;
            case WAH_OP_ANDNOT: dst[i] = a[i] & ~b[i]; break;
        }
    }
}

static bool build_attr(WahBitmap *wahs, uint64_t **denses, uint32_t card, const uint8_t *col) {
    for (uint32_t v = 0; v < card; v++) {
        denses[v] = (uint64_t *)calloc(DENSE_WORDS, sizeof(uint64_t));
        if (!denses[v]) return false;
        wah_init(&wahs[v], 64);
    }
    for (uint32_t r = 0; r < TABLE_ROWS; r++) {
        dense_set(denses[col[r]], r);
    }
    for (uint32_t v = 0; v < card; v++) {
        if (!wah_from_dense(&wahs[v], denses[v], TABLE_ROWS)) return false;
    }
    return true;
}

bool index_build(TableBitmapIndex *idx) {
    memset(idx, 0, sizeof(*idx));

    uint8_t *col_region = (uint8_t *)malloc(TABLE_ROWS);
    uint8_t *col_category = (uint8_t *)malloc(TABLE_ROWS);
    uint8_t *col_status = (uint8_t *)malloc(TABLE_ROWS);
    uint8_t *col_tier = (uint8_t *)malloc(TABLE_ROWS);
    if (!col_region || !col_category || !col_status || !col_tier) return false;

    uint64_t rng = 0x7761685F696E6478ULL;
    for (uint32_t r = 0; r < TABLE_ROWS; r++) {
        uint64_t z = glorp_splitmix64(&rng);
        /* Clustered region runs (long fill runs) with 3% noise */
        uint8_t reg = (uint8_t)((r >> 12) % REGION_CARD);
        if ((z & 31u) == 0u) reg = (uint8_t)((z >> 8) % REGION_CARD);
        col_region[r] = reg;

        /* Moderately clustered category (runs of ~128 rows + outliers) */
        uint8_t cat = (uint8_t)(((r >> 7) + (reg * 3u)) % CATEGORY_CARD);
        if (((z >> 16) & 15u) == 0u) cat = (uint8_t)((z >> 20) % CATEGORY_CARD);
        col_category[r] = cat;

        /* Skewed status: mostly status=1 (active), occasional 0/2/3 */
        uint32_t s_roll = (uint32_t)((z >> 24) & 63u);
        uint8_t st = (s_roll < 52u) ? 1u : (uint8_t)(s_roll & 3u);
        col_status[r] = st;

        /* Striped + block-correlated tier */
        col_tier[r] = (uint8_t)(((r >> 5) ^ (z >> 32)) % TIER_CARD);
    }

    bool ok = build_attr(idx->region, idx->dense_region, REGION_CARD, col_region)
           && build_attr(idx->category, idx->dense_category, CATEGORY_CARD, col_category)
           && build_attr(idx->status, idx->dense_status, STATUS_CARD, col_status)
           && build_attr(idx->tier, idx->dense_tier, TIER_CARD, col_tier);

    free(col_region);
    free(col_category);
    free(col_status);
    free(col_tier);
    return ok;
}

void index_destroy(TableBitmapIndex *idx) {
    for (uint32_t i = 0; i < REGION_CARD; i++) { wah_free(&idx->region[i]); free(idx->dense_region[i]); }
    for (uint32_t i = 0; i < CATEGORY_CARD; i++) { wah_free(&idx->category[i]); free(idx->dense_category[i]); }
    for (uint32_t i = 0; i < STATUS_CARD; i++) { wah_free(&idx->status[i]); free(idx->dense_status[i]); }
    for (uint32_t i = 0; i < TIER_CARD; i++) { wah_free(&idx->tier[i]); free(idx->dense_tier[i]); }
}

static bool eval_or_set(WahBitmap *out_w, uint64_t *out_d,
                        const WahBitmap *wahs, uint64_t *const *denses,
                        const uint32_t *vals, size_t n_vals) {
    WahBitmap tmp;
    wah_init(&tmp, 64);
    if (!wah_bitwise(out_w, &wahs[vals[0]], &wahs[vals[1]], WAH_OP_OR)) {
        wah_free(&tmp);
        return false;
    }
    dense_op(out_d, denses[vals[0]], denses[vals[1]], WAH_OP_OR);

    for (size_t i = 2; i < n_vals; i++) {
        if (!wah_bitwise(&tmp, out_w, &wahs[vals[i]], WAH_OP_OR)) {
            wah_free(&tmp);
            return false;
        }
        /* Swap buffers */
        WahBitmap swap = *out_w;
        *out_w = tmp;
        tmp = swap;
        dense_op(out_d, out_d, denses[vals[i]], WAH_OP_OR);
    }
    wah_free(&tmp);
    return true;
}

uint64_t index_run_queries(const TableBitmapIndex *idx) {
    uint64_t h = glorp_fnv1a64_init();

    /* Hash compressed word footprint across all index bitmaps */
    for (uint32_t i = 0; i < REGION_CARD; i++) h = glorp_fnv1a64_u64(h, (uint64_t)idx->region[i].len);
    for (uint32_t i = 0; i < CATEGORY_CARD; i++) h = glorp_fnv1a64_u64(h, (uint64_t)idx->category[i].len);
    for (uint32_t i = 0; i < STATUS_CARD; i++) h = glorp_fnv1a64_u64(h, (uint64_t)idx->status[i].len);
    for (uint32_t i = 0; i < TIER_CARD; i++) h = glorp_fnv1a64_u64(h, (uint64_t)idx->tier[i].len);

    WahBitmap w_reg, w_cat, w_q1, w_q2, w_q3;
    wah_init(&w_reg, 64);
    wah_init(&w_cat, 64);
    wah_init(&w_q1, 64);
    wah_init(&w_q2, 64);
    wah_init(&w_q3, 64);

    uint64_t *d_reg = (uint64_t *)calloc(DENSE_WORDS, sizeof(uint64_t));
    uint64_t *d_cat = (uint64_t *)calloc(DENSE_WORDS, sizeof(uint64_t));
    uint64_t *d_q1 = (uint64_t *)calloc(DENSE_WORDS, sizeof(uint64_t));
    uint64_t *d_q2 = (uint64_t *)calloc(DENSE_WORDS, sizeof(uint64_t));
    uint64_t *d_q3 = (uint64_t *)calloc(DENSE_WORDS, sizeof(uint64_t));
    uint32_t *rows_buf = (uint32_t *)malloc(TABLE_ROWS * sizeof(uint32_t));
    if (!d_reg || !d_cat || !d_q1 || !d_q2 || !d_q3 || !rows_buf) {
        return 0xDEAD0001ULL;
    }

    const uint32_t reg_sets[4][3] = {
        {0, 2, 5}, {1, 3, 7}, {2, 4, 6}, {0, 4, 7}
    };
    const uint32_t cat_sets[4][4] = {
        {1, 4, 9, 13}, {0, 5, 10, 15}, {2, 6, 11, 14}, {3, 7, 8, 12}
    };

    for (uint32_t q = 0; q < 16u; q++) {
        const uint32_t *rs = reg_sets[q & 3u];
        const uint32_t *cs = cat_sets[(q >> 2) & 3u];

        if (!eval_or_set(&w_reg, d_reg, idx->region, idx->dense_region, rs, 3)) return 0xDEAD0002ULL;
        if (!eval_or_set(&w_cat, d_cat, idx->category, idx->dense_category, cs, 4)) return 0xDEAD0003ULL;

        /* Q1 = (region IN rs) AND (category IN cs) */
        if (!wah_bitwise(&w_q1, &w_reg, &w_cat, WAH_OP_AND)) return 0xDEAD0004ULL;
        dense_op(d_q1, d_reg, d_cat, WAH_OP_AND);

        /* Q2 = Q1 ANDNOT (status == 0) */
        uint32_t st_idx = q % STATUS_CARD;
        if (!wah_bitwise(&w_q2, &w_q1, &idx->status[st_idx], WAH_OP_ANDNOT)) return 0xDEAD0005ULL;
        dense_op(d_q2, d_q1, idx->dense_status[st_idx], WAH_OP_ANDNOT);

        /* Q3 = Q2 XOR (tier == t_idx) */
        uint32_t t_idx = (q * 3u + 1u) % TIER_CARD;
        if (!wah_bitwise(&w_q3, &w_q2, &idx->tier[t_idx], WAH_OP_XOR)) return 0xDEAD0006ULL;
        dense_op(d_q3, d_q2, idx->dense_tier[t_idx], WAH_OP_XOR);

        /* Cross-check compressed WAH outputs against dense bitsets */
        if (!wah_equals_dense(&w_q1, d_q1, TABLE_ROWS) ||
            !wah_equals_dense(&w_q2, d_q2, TABLE_ROWS) ||
            !wah_equals_dense(&w_q3, d_q3, TABLE_ROWS)) {
            return 0xDEAD0007ULL;
        }

        uint32_t c1 = wah_popcount(&w_q1);
        uint32_t c2 = wah_popcount(&w_q2);
        uint32_t c3 = wah_popcount(&w_q3);
        uint32_t extracted = wah_extract_rows(&w_q3, rows_buf, TABLE_ROWS);
        if (extracted != c3) return 0xDEAD0008ULL;

        h = glorp_fnv1a64_u64(h, c1);
        h = glorp_fnv1a64_u64(h, c2);
        h = glorp_fnv1a64_u64(h, c3);
        h = glorp_fnv1a64_u64(h, (uint64_t)w_q3.len);
        if (extracted > 0) {
            h = glorp_fnv1a64_u64(h, rows_buf[0]);
            h = glorp_fnv1a64_u64(h, rows_buf[extracted / 2u]);
            h = glorp_fnv1a64_u64(h, rows_buf[extracted - 1u]);
        }
    }

    wah_free(&w_reg);
    wah_free(&w_cat);
    wah_free(&w_q1);
    wah_free(&w_q2);
    wah_free(&w_q3);
    free(d_reg);
    free(d_cat);
    free(d_q1);
    free(d_q2);
    free(d_q3);
    free(rows_buf);
    return h;
}
