#include "zonemap.h"

static inline bool is_valid(const uint64_t valid[VALID_WORDS], uint32_t row) {
    return (valid[row >> 6] >> (row & 63u)) & 1ULL;
}

static inline void bloom_add_i32(uint64_t bloom[RG_BLOOM_WORDS], int32_t v) {
    uint64_t h = XXH64(&v, sizeof(v), 0x9E3779B97F4A7C15ULL);
    uint32_t h1 = (uint32_t)h;
    uint32_t h2 = (uint32_t)(h >> 32) | 1u;
    for (uint32_t i = 0; i < 4; i++) {
        uint32_t bit = (h1 + i * h2) & 1023u;
        bloom[bit >> 6] |= (1ULL << (bit & 63u));
    }
}

static inline bool bloom_may_contain_i32(const uint64_t bloom[RG_BLOOM_WORDS], int32_t v) {
    uint64_t h = XXH64(&v, sizeof(v), 0x9E3779B97F4A7C15ULL);
    uint32_t h1 = (uint32_t)h;
    uint32_t h2 = (uint32_t)(h >> 32) | 1u;
    for (uint32_t i = 0; i < 4; i++) {
        uint32_t bit = (h1 + i * h2) & 1023u;
        if ((bloom[bit >> 6] & (1ULL << (bit & 63u))) == 0) return false;
    }
    return true;
}

void build_row_group_stats(ColumnTable *tbl) {
    for (uint32_t g = 0; g < NUM_ROW_GROUPS; g++) {
        RowGroupStats *st = &tbl->stats[g];
        const RowGroupData *rg = &tbl->groups[g];
        memset(st, 0, sizeof(*st));
        st->row_count = RG_ROWS;

        st->min_ts = INT64_MAX;
        st->max_ts = INT64_MIN;
        st->min_tenant = INT32_MAX;
        st->max_tenant = INT32_MIN;
        st->min_amount = 1.0e300;
        st->max_amount = -1.0e300;

        for (uint32_t r = 0; r < RG_ROWS; r++) {
            if (is_valid(rg->ts_valid, r)) {
                int64_t v = rg->ts[r];
                if (v < st->min_ts) st->min_ts = v;
                if (v > st->max_ts) st->max_ts = v;
            } else {
                st->ts_nulls++;
            }

            if (is_valid(rg->tenant_valid, r)) {
                int32_t tv = rg->tenant[r];
                if (tv < st->min_tenant) st->min_tenant = tv;
                if (tv > st->max_tenant) st->max_tenant = tv;
                bloom_add_i32(st->tenant_bloom, tv);
            } else {
                st->tenant_nulls++;
            }

            if (is_valid(rg->amount_valid, r)) {
                double av = rg->amount[r];
                if (av < st->min_amount) st->min_amount = av;
                if (av > st->max_amount) st->max_amount = av;
            } else {
                st->amount_nulls++;
            }
        }
    }
}

static uint32_t get_nulls(const RowGroupStats *st, ColumnId col) {
    if (col == COL_TS) return st->ts_nulls;
    if (col == COL_TENANT) return st->tenant_nulls;
    return st->amount_nulls;
}

ZoneEvalResult eval_zone_map(const RowGroupStats *st, const PredExpr *expr, uint8_t node_idx) {
    const PredNode *n = &expr->nodes[node_idx];
    switch (n->op) {
        case PRED_AND: {
            ZoneEvalResult l = eval_zone_map(st, expr, n->left);
            if (l == ZM_ALL_FALSE) return ZM_ALL_FALSE;
            ZoneEvalResult r = eval_zone_map(st, expr, n->right);
            if (r == ZM_ALL_FALSE) return ZM_ALL_FALSE;
            if (l == ZM_ALL_TRUE && r == ZM_ALL_TRUE) return ZM_ALL_TRUE;
            return ZM_MAYBE;
        }
        case PRED_OR: {
            ZoneEvalResult l = eval_zone_map(st, expr, n->left);
            if (l == ZM_ALL_TRUE) return ZM_ALL_TRUE;
            ZoneEvalResult r = eval_zone_map(st, expr, n->right);
            if (r == ZM_ALL_TRUE) return ZM_ALL_TRUE;
            if (l == ZM_ALL_FALSE && r == ZM_ALL_FALSE) return ZM_ALL_FALSE;
            return ZM_MAYBE;
        }
        case PRED_NOT: {
            ZoneEvalResult c = eval_zone_map(st, expr, n->left);
            if (c == ZM_ALL_TRUE) return ZM_ALL_FALSE;
            if (c == ZM_ALL_FALSE) return ZM_ALL_TRUE;
            return ZM_MAYBE;
        }
        case PRED_IS_NULL: {
            uint32_t nulls = get_nulls(st, n->col);
            if (nulls == 0) return ZM_ALL_FALSE;
            if (nulls == st->row_count) return ZM_ALL_TRUE;
            return ZM_MAYBE;
        }
        case PRED_IS_NOT_NULL: {
            uint32_t nulls = get_nulls(st, n->col);
            if (nulls == st->row_count) return ZM_ALL_FALSE;
            if (nulls == 0) return ZM_ALL_TRUE;
            return ZM_MAYBE;
        }
        case PRED_EQ_I64: {
            if (st->ts_nulls == st->row_count) return ZM_ALL_FALSE;
            if (n->i_lo < st->min_ts || n->i_lo > st->max_ts) return ZM_ALL_FALSE;
            if (st->ts_nulls == 0 && st->min_ts == n->i_lo && st->max_ts == n->i_lo) return ZM_ALL_TRUE;
            return ZM_MAYBE;
        }
        case PRED_BETWEEN_I64: {
            if (st->ts_nulls == st->row_count) return ZM_ALL_FALSE;
            if (st->max_ts < n->i_lo || st->min_ts > n->i_hi) return ZM_ALL_FALSE;
            if (st->ts_nulls == 0 && st->min_ts >= n->i_lo && st->max_ts <= n->i_hi) return ZM_ALL_TRUE;
            return ZM_MAYBE;
        }
        case PRED_EQ_TENANT: {
            if (st->tenant_nulls == st->row_count) return ZM_ALL_FALSE;
            int32_t t = (int32_t)n->i_lo;
            if (t < st->min_tenant || t > st->max_tenant) return ZM_ALL_FALSE;
            if (!bloom_may_contain_i32(st->tenant_bloom, t)) return ZM_ALL_FALSE;
            if (st->tenant_nulls == 0 && st->min_tenant == t && st->max_tenant == t) return ZM_ALL_TRUE;
            return ZM_MAYBE;
        }
        case PRED_IN_TENANT: {
            if (st->tenant_nulls == st->row_count) return ZM_ALL_FALSE;
            bool any_possible = false;
            for (uint32_t i = 0; i < n->in_len; i++) {
                int32_t t = n->in_vals[i];
                if (t >= st->min_tenant && t <= st->max_tenant && bloom_may_contain_i32(st->tenant_bloom, t)) {
                    any_possible = true;
                    break;
                }
            }
            return any_possible ? ZM_MAYBE : ZM_ALL_FALSE;
        }
        case PRED_LT_F64: {
            if (st->amount_nulls == st->row_count) return ZM_ALL_FALSE;
            if (st->min_amount >= n->f_lo) return ZM_ALL_FALSE;
            if (st->amount_nulls == 0 && st->max_amount < n->f_lo) return ZM_ALL_TRUE;
            return ZM_MAYBE;
        }
        case PRED_BETWEEN_F64: {
            if (st->amount_nulls == st->row_count) return ZM_ALL_FALSE;
            if (st->max_amount < n->f_lo || st->min_amount > n->f_hi) return ZM_ALL_FALSE;
            if (st->amount_nulls == 0 && st->min_amount >= n->f_lo && st->max_amount <= n->f_hi) return ZM_ALL_TRUE;
            return ZM_MAYBE;
        }
    }
    return ZM_MAYBE;
}

static bool eval_row(const RowGroupData *rg, const PredExpr *expr, uint8_t node_idx, uint32_t r) {
    const PredNode *n = &expr->nodes[node_idx];
    switch (n->op) {
        case PRED_AND:
            return eval_row(rg, expr, n->left, r) && eval_row(rg, expr, n->right, r);
        case PRED_OR:
            return eval_row(rg, expr, n->left, r) || eval_row(rg, expr, n->right, r);
        case PRED_NOT:
            return !eval_row(rg, expr, n->left, r);
        case PRED_IS_NULL:
            if (n->col == COL_TS) return !is_valid(rg->ts_valid, r);
            if (n->col == COL_TENANT) return !is_valid(rg->tenant_valid, r);
            return !is_valid(rg->amount_valid, r);
        case PRED_IS_NOT_NULL:
            if (n->col == COL_TS) return is_valid(rg->ts_valid, r);
            if (n->col == COL_TENANT) return is_valid(rg->tenant_valid, r);
            return is_valid(rg->amount_valid, r);
        case PRED_EQ_I64:
            return is_valid(rg->ts_valid, r) && rg->ts[r] == n->i_lo;
        case PRED_BETWEEN_I64:
            return is_valid(rg->ts_valid, r) && rg->ts[r] >= n->i_lo && rg->ts[r] <= n->i_hi;
        case PRED_EQ_TENANT:
            return is_valid(rg->tenant_valid, r) && rg->tenant[r] == (int32_t)n->i_lo;
        case PRED_IN_TENANT: {
            if (!is_valid(rg->tenant_valid, r)) return false;
            int32_t tv = rg->tenant[r];
            for (uint32_t i = 0; i < n->in_len; i++) {
                if (tv == n->in_vals[i]) return true;
            }
            return false;
        }
        case PRED_LT_F64:
            return is_valid(rg->amount_valid, r) && rg->amount[r] < n->f_lo;
        case PRED_BETWEEN_F64:
            return is_valid(rg->amount_valid, r) && rg->amount[r] >= n->f_lo && rg->amount[r] <= n->f_hi;
    }
    return false;
}

uint32_t scan_row_group(const RowGroupData *rg, const PredExpr *expr, uint64_t *out_agg) {
    /* Vectorized SIMD128 pass to compute fast row-group checksum contribution of valid rows */
    v128_t vec_acc = wasm_i64x2_splat(0);
    uint32_t matched = 0;
    uint64_t agg = 0;

    for (uint32_t r = 0; r < RG_ROWS; r++) {
        if (eval_row(rg, expr, expr->root, r)) {
            matched++;
            uint64_t a = is_valid(rg->ts_valid, r) ? (uint64_t)rg->ts[r] : 0ULL;
            uint64_t b = is_valid(rg->tenant_valid, r) ? (uint64_t)(uint32_t)rg->tenant[r] : 0ULL;
            uint64_t c = is_valid(rg->amount_valid, r) ? (uint64_t)(int64_t)(rg->amount[r] * 100.0) : 0ULL;
            v128_t v = wasm_i64x2_make((int64_t)(a ^ (b << 17)), (int64_t)(c + r));
            vec_acc = wasm_i64x2_add(vec_acc, v);
        }
    }

    agg ^= (uint64_t)wasm_i64x2_extract_lane(vec_acc, 0);
    agg ^= (uint64_t)wasm_i64x2_extract_lane(vec_acc, 1) * 0x9E3779B97F4A7C15ULL;
    *out_agg = agg;
    return matched;
}
