#include "zonemap.h"

static void set_valid(uint64_t valid[VALID_WORDS], uint32_t r, bool v) {
    if (v) valid[r >> 6] |= (1ULL << (r & 63u));
    else valid[r >> 6] &= ~(1ULL << (r & 63u));
}

static void populate_table(ColumnTable *tbl) {
    uint64_t rng = 0x71A2B3C4D5E6F708ULL;
    for (uint32_t g = 0; g < NUM_ROW_GROUPS; g++) {
        RowGroupData *rg = &tbl->groups[g];
        memset(rg->ts_valid, 0, sizeof(rg->ts_valid));
        memset(rg->tenant_valid, 0, sizeof(rg->tenant_valid));
        memset(rg->amount_valid, 0, sizeof(rg->amount_valid));

        int64_t base_ts = (int64_t)g * 10000LL;
        int32_t group_tenant_base = (int32_t)((g & 7u) * 100u);

        for (uint32_t r = 0; r < RG_ROWS; r++) {
            uint64_t z = glorp_splitmix64(&rng);
            /* Timestamps mostly sorted per row-group with occasional NULLs (except group 0..7 clean) */
            bool ts_ok = (g < 8) || ((z & 31ULL) != 0);
            set_valid(rg->ts_valid, r, ts_ok);
            rg->ts[r] = base_ts + (int64_t)(r * 35u) + (int64_t)(z & 63ULL);

            /* Tenant IDs clustered by row-group bucket (sparse values make Bloom filters effective!) */
            bool tenant_ok = (g != 19) && ((z & 63ULL) != 1);
            set_valid(rg->tenant_valid, r, tenant_ok);
            rg->tenant[r] = group_tenant_base + (int32_t)(((z >> 8) % 12ULL) * 7ULL);

            /* Amount column: group 31 is all-NULL, others vary across ranges */
            bool amt_ok = (g != 31) && ((z & 15ULL) != 3);
            set_valid(rg->amount_valid, r, amt_ok);
            rg->amount[r] = (double)(g * 5u) + (double)((z >> 16) & 1023ULL) * 0.125;
        }
    }
}

static uint64_t run_query(const ColumnTable *tbl, const PredExpr *expr, bool verify_exact) {
    uint32_t pruned_false = 0;
    uint32_t pruned_true = 0;
    uint32_t scanned_groups = 0;
    uint64_t total_matches = 0;
    uint64_t total_agg = 0;

    for (uint32_t g = 0; g < NUM_ROW_GROUPS; g++) {
        ZoneEvalResult zr = eval_zone_map(&tbl->stats[g], expr, expr->root);
        uint64_t agg = 0;
        if (zr == ZM_ALL_FALSE) {
            pruned_false++;
            if (verify_exact) {
                /* Safety invariant: pruned ALL_FALSE group must yield 0 matches if scanned */
                uint32_t check = scan_row_group(&tbl->groups[g], expr, &agg);
                if (check != 0) total_agg ^= 0xBAD00001ULL + g;
            }
            continue;
        }
        if (zr == ZM_ALL_TRUE) {
            pruned_true++;
        }
        scanned_groups++;
        total_matches += scan_row_group(&tbl->groups[g], expr, &agg);
        total_agg ^= agg;
    }

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, pruned_false);
    h = glorp_fnv1a64_u64(h, pruned_true);
    h = glorp_fnv1a64_u64(h, scanned_groups);
    h = glorp_fnv1a64_u64(h, total_matches);
    h = glorp_fnv1a64_u64(h, total_agg);
    return h;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    ColumnTable *tbl = (ColumnTable *)glorp_malloc(sizeof(ColumnTable));
    populate_table(tbl);
    build_row_group_stats(tbl);

    uint64_t h = glorp_fnv1a64_init();

    /* Query 1: Time window + exact tenant (uses min/max + Bloom filter) */
    PredExpr q1;
    memset(&q1, 0, sizeof(q1));
    q1.nodes[0] = (PredNode){ .op = PRED_BETWEEN_I64, .col = COL_TS, .i_lo = 120000, .i_hi = 260000 };
    q1.nodes[1] = (PredNode){ .op = PRED_EQ_TENANT, .col = COL_TENANT, .i_lo = 214 }; /* inside range [200..277], tests Bloom! */
    q1.nodes[2] = (PredNode){ .op = PRED_AND, .left = 0, .right = 1 };
    q1.root = 2;
    h = glorp_fnv1a64_u64(h, run_query(tbl, &q1, true));

    /* Query 2: IN-list tenant + amount range */
    PredExpr q2;
    memset(&q2, 0, sizeof(q2));
    q2.nodes[0] = (PredNode){ .op = PRED_IN_TENANT, .col = COL_TENANT, .in_vals = { 14, 140, 521, 707 }, .in_len = 4 };
    q2.nodes[1] = (PredNode){ .op = PRED_BETWEEN_F64, .col = COL_AMOUNT, .f_lo = 80.0, .f_hi = 190.0 };
    q2.nodes[2] = (PredNode){ .op = PRED_AND, .left = 0, .right = 1 };
    q2.root = 2;
    h = glorp_fnv1a64_u64(h, run_query(tbl, &q2, true));

    /* Query 3: Null-count pruning + OR disjunction */
    PredExpr q3;
    memset(&q3, 0, sizeof(q3));
    q3.nodes[0] = (PredNode){ .op = PRED_IS_NULL, .col = COL_AMOUNT };
    q3.nodes[1] = (PredNode){ .op = PRED_LT_F64, .col = COL_AMOUNT, .f_lo = 25.0 };
    q3.nodes[2] = (PredNode){ .op = PRED_OR, .left = 0, .right = 1 };
    q3.nodes[3] = (PredNode){ .op = PRED_IS_NOT_NULL, .col = COL_TS };
    q3.nodes[4] = (PredNode){ .op = PRED_AND, .left = 2, .right = 3 };
    q3.root = 4;
    h = glorp_fnv1a64_u64(h, run_query(tbl, &q3, true));

    /* Query 4: NOT + exact TS */
    PredExpr q4;
    memset(&q4, 0, sizeof(q4));
    q4.nodes[0] = (PredNode){ .op = PRED_BETWEEN_I64, .col = COL_TS, .i_lo = 50000, .i_hi = 95000 };
    q4.nodes[1] = (PredNode){ .op = PRED_EQ_TENANT, .col = COL_TENANT, .i_lo = 528 };
    q4.nodes[2] = (PredNode){ .op = PRED_NOT, .left = 1 };
    q4.nodes[3] = (PredNode){ .op = PRED_AND, .left = 0, .right = 2 };
    q4.root = 3;
    h = glorp_fnv1a64_u64(h, run_query(tbl, &q4, false));

    return h;
}
