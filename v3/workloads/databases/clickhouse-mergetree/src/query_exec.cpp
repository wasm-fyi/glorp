#include "mergetree.hpp"
#include <wasm_simd128.h>

namespace ch_mt {

// Binary-search sparse primary_idx to find the granule range [g_lo, g_hi] that can intersect
// [tenant_lo..tenant_hi, ts_lo..ts_hi].
static void find_candidate_granules(
    const DataPart *part,
    const QuerySpec &q,
    uint32_t &g_lo,
    uint32_t &g_hi) {

    uint32_t ng = part->num_granules;
    PrimaryKey target_lo{q.tenant_lo, q.ts_lo, 0ULL};
    PrimaryKey target_hi{q.tenant_hi, q.ts_hi, UINT64_MAX};

    // If entire part is strictly before target_lo or strictly after target_hi, return empty range
    if (cmp_pk(part->max_pk, target_lo) < 0 || cmp_pk(part->primary_idx[0], target_hi) > 0) {
        g_lo = 1;
        g_hi = 0;
        return;
    }

    // Lower bound: last granule g where primary_idx[g] <= target_lo
    uint32_t lo = 0, hi = ng;
    while (lo < hi) {
        uint32_t mid = lo + ((hi - lo) >> 1);
        if (cmp_pk(part->primary_idx[mid], target_lo) <= 0) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    g_lo = (lo > 0) ? (lo - 1u) : 0u;

    // Upper bound: last granule g where primary_idx[g] <= target_hi
    lo = g_lo;
    hi = ng;
    while (lo < hi) {
        uint32_t mid = lo + ((hi - lo) >> 1);
        if (cmp_pk(part->primary_idx[mid], target_hi) <= 0) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    g_hi = (lo > 0) ? (lo - 1u) : 0u;
}

// Vectorized granule evaluation using Wasm 3.0 relaxed-SIMD laneselect + dot product!
static void eval_granule_relaxed_simd(
    const ColumnBatch &b,
    const QuerySpec &q,
    uint64_t &matched_rows,
    int64_t &sum_revenue,
    uint64_t &weighted_digest) {

    const uint32_t n = b.count;
    const v128_t v_tlo = wasm_i32x4_splat((int32_t)q.tenant_lo);
    const v128_t v_thi = wasm_i32x4_splat((int32_t)q.tenant_hi);
    const v128_t v_tslo = wasm_i32x4_splat((int32_t)q.ts_lo);
    const v128_t v_tshi = wasm_i32x4_splat((int32_t)q.ts_hi);
    const v128_t v_minst = wasm_i32x4_splat((int32_t)q.min_status);
    const v128_t v_one = wasm_i32x4_splat(1);
    const v128_t v_zero = wasm_i32x4_splat(0);

    uint32_t i = 0;
    uint32_t local_cnt = 0;
    int64_t local_rev = 0;
    uint64_t local_dig = 0;

    for (; i + 4 <= n; i += 4) {
        v128_t vt = wasm_v128_load(&b.tenant_id[i]);
        v128_t vts = wasm_v128_load(&b.event_ts[i]);
        v128_t vst = wasm_v128_load(&b.status_code[i]);

        // Unsigned range check for tenant_id and event_ts + status_code >= min_status
        v128_t ok_t = wasm_v128_and(wasm_u32x4_ge(vt, v_tlo), wasm_u32x4_le(vt, v_thi));
        v128_t ok_ts = wasm_v128_and(wasm_u32x4_ge(vts, v_tslo), wasm_u32x4_le(vts, v_tshi));
        v128_t ok_st = wasm_u32x4_ge(vst, v_minst);
        v128_t mask = wasm_v128_and(wasm_v128_and(ok_t, ok_ts), ok_st);

        // Use relaxed_laneselect with all-0/all-1 mask
        v128_t hits = wasm_i32x4_relaxed_laneselect(v_one, v_zero, mask);
        int32_t hsum = wasm_i32x4_extract_lane(hits, 0) +
                       wasm_i32x4_extract_lane(hits, 1) +
                       wasm_i32x4_extract_lane(hits, 2) +
                       wasm_i32x4_extract_lane(hits, 3);
        if (hsum == 0) continue;

        int32_t m0 = wasm_i32x4_extract_lane(hits, 0);
        int32_t m1 = wasm_i32x4_extract_lane(hits, 1);
        int32_t m2 = wasm_i32x4_extract_lane(hits, 2);
        int32_t m3 = wasm_i32x4_extract_lane(hits, 3);

        int32_t ms[4] = {m0, m1, m2, m3};
        for (uint32_t k = 0; k < 4; k++) {
            if (ms[k] && ((q.region_mask >> (b.region_id[i + k] & 15u)) & 1u)) {
                local_cnt++;
                local_rev += b.revenue_cents[i + k];
                local_dig ^= (b.user_id[i + k] * 0x9E3779B97F4A7C15ULL) ^ (uint64_t)b.revenue_cents[i + k];
            }
        }
    }

    for (; i < n; i++) {
        if (b.tenant_id[i] >= q.tenant_lo && b.tenant_id[i] <= q.tenant_hi &&
            b.event_ts[i] >= q.ts_lo && b.event_ts[i] <= q.ts_hi &&
            b.status_code[i] >= q.min_status &&
            ((q.region_mask >> (b.region_id[i] & 15u)) & 1u)) {
            local_cnt++;
            local_rev += b.revenue_cents[i];
            local_dig ^= (b.user_id[i] * 0x9E3779B97F4A7C15ULL) ^ (uint64_t)b.revenue_cents[i];
        }
    }

    matched_rows += local_cnt;
    sum_revenue += local_rev;
    weighted_digest ^= local_dig;
}

uint32_t relaxed_simd_checksum_batch(const ColumnBatch &b) {
    const v128_t lut = wasm_i8x16_const(3, 7, 13, 19, 29, 37, 43, 53, 61, 67, 73, 83, 89, 97, 107, 113);
    const v128_t wt  = wasm_i8x16_const(1, 2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47);
    const v128_t mask0f = wasm_i8x16_splat(0x0F);
    v128_t acc = wasm_i32x4_splat(0x43485633);

    const uint8_t *p = (const uint8_t *)b.revenue_cents;
    uint32_t bytes = b.count * 8u;
    uint32_t i = 0;
    for (; i + 16 <= bytes; i += 16) {
        v128_t v = wasm_v128_load(&p[i]);
        v128_t lo = wasm_v128_and(v, mask0f);
        v128_t hi = wasm_v128_and(wasm_u8x16_shr(v, 4), mask0f);
        v128_t s = wasm_i8x16_add(wasm_i8x16_relaxed_swizzle(lut, lo),
                                  wasm_i8x16_relaxed_swizzle(lut, hi));
        acc = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(s, wt, acc);
    }
    return (uint32_t)wasm_i32x4_extract_lane(acc, 0) +
           (uint32_t)wasm_i32x4_extract_lane(acc, 1) * 3u +
           (uint32_t)wasm_i32x4_extract_lane(acc, 2) * 7u +
           (uint32_t)wasm_i32x4_extract_lane(acc, 3) * 13u;
}

QueryResult execute_query_on_parts(const DataPart *const *parts, uint32_t num_parts, const QuerySpec &q) {
    QueryResult res{};
    ColumnBatch batch = alloc_column_batch(INDEX_GRANULARITY);

    for (uint32_t p = 0; p < num_parts; p++) {
        const DataPart *part = parts[p];
        res.granules_total += part->num_granules;

        uint32_t g_lo = 1, g_hi = 0;
        find_candidate_granules(part, q, g_lo, g_hi);

        if (g_lo > g_hi) {
            res.granules_pruned += part->num_granules;
            continue;
        }

        res.granules_pruned += g_lo + (part->num_granules - 1u - g_hi);

        for (uint32_t g = g_lo; g <= g_hi; g++) {
            // MinMax timestamp index pruning inside candidate granule range
            if (part->granule_ts_max[g] < q.ts_lo || part->granule_ts_min[g] > q.ts_hi) {
                res.granules_pruned++;
                continue;
            }
            read_part_granule(part, g, batch, res.checksum_verified_frames);
            res.granules_scanned++;
            eval_granule_relaxed_simd(batch, q, res.matched_rows, res.sum_revenue, res.weighted_digest);
            res.weighted_digest ^= (uint64_t)relaxed_simd_checksum_batch(batch);
        }
    }

    free_column_batch(batch);
    return res;
}

} // namespace ch_mt
