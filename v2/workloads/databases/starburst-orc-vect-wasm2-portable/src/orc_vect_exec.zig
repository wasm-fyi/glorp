//! Vectorized ORC Query Execution Engine with SARG Filter Pushdown,
//! SIMD Predicate Evaluation, Late Dictionary Materialization, and Tail-Call Pipeline.

const std = @import("std");
const XxHash64 = std.hash.XxHash64;
const rle = @import("orc_rle.zig");
const stripe = @import("orc_stripe.zig");

pub const QuerySpec = struct {
    min_shipdate: i64,
    max_shipdate: i64,
    min_custkey: i64,
    max_custkey: i64,
    min_price: i64,
    target_status_id: i64, // -1 means wildcard
};

pub const QueryResult = struct {
    matched_rows: u64 = 0,
    sum_price: i64 = 0,
    sum_orderkey: i64 = 0,
    pruned_rowgroups: u32 = 0,
    scanned_rowgroups: u32 = 0,
    late_mat_strings: u64 = 0,
    region_counts: [8]u32 = .{ 0, 0, 0, 0, 0, 0, 0, 0 },
    region_sums: [8]i64 = .{ 0, 0, 0, 0, 0, 0, 0, 0 },
    str_digest: u64 = 0,
};

fn sargOverlaps(st: stripe.RowGroupStats, q: QuerySpec) bool {
    if (st.max_shipdate < q.min_shipdate or st.min_shipdate > q.max_shipdate) return false;
    if (st.max_custkey < q.min_custkey or st.min_custkey > q.max_custkey) return false;
    if (st.max_price < q.min_price) return false;
    return true;
}

/// Vectorized SIMD filter evaluating 4 rows simultaneously across shipdate,
/// custkey, and price predicates, producing a compact selection vector `sel`.
fn vectorizedFilterBatch(q: QuerySpec) void {
    const v_sd_lo: @Vector(4, i64) = @splat(q.min_shipdate);
    const v_sd_hi: @Vector(4, i64) = @splat(q.max_shipdate);
    const v_ck_lo: @Vector(4, i64) = @splat(q.min_custkey);
    const v_ck_hi: @Vector(4, i64) = @splat(q.max_custkey);
    const v_pr_lo: @Vector(4, i64) = @splat(q.min_price);

    var sel_len: u32 = 0;
    var i: usize = 0;
    while (i + 4 <= stripe.RG_ROWS) : (i += 4) {
        const vsd: @Vector(4, i64) = stripe.g_batch.shipdate[i..][0..4].*;
        const vck: @Vector(4, i64) = stripe.g_batch.custkey[i..][0..4].*;
        const vpr: @Vector(4, i64) = stripe.g_batch.price[i..][0..4].*;

        const m_sd = (vsd >= v_sd_lo) & (vsd <= v_sd_hi);
        const m_ck = (vck >= v_ck_lo) & (vck <= v_ck_hi);
        const m_pr = (vpr >= v_pr_lo);
        const m_all = m_sd & m_ck & m_pr;

        const flags: [4]bool = m_all;
        inline for (0..4) |lane| {
            if (flags[lane]) {
                const row: usize = i + lane;
                if (q.target_status_id < 0 or stripe.g_batch.status_id[row] == q.target_status_id) {
                    stripe.g_batch.sel[sel_len] = @intCast(row);
                    sel_len += 1;
                }
            }
        }
    }
    stripe.g_batch.sel_len = sel_len;
}

/// Tail-recursive ORC RowGroup scanner pipeline (exercises Wasm 3.0 return_call).
fn scanRowGroupTail(
    s_idx: usize,
    rg_idx: usize,
    q: QuerySpec,
    res: *QueryResult,
) void {
    if (s_idx >= stripe.NUM_STRIPES) return;
    if (rg_idx >= stripe.RG_PER_STRIPE) {
        return @call(.always_tail, scanRowGroupTail, .{ s_idx + 1, 0, q, res });
    }

    const sm = &stripe.g_stripes[s_idx];
    const st = sm.stats[rg_idx];

    // SARG Pushdown: prune entire RowGroup without decoding any RLEv2 stream
    if (!sargOverlaps(st, q)) {
        res.pruned_rowgroups += 1;
        return @call(.always_tail, scanRowGroupTail, .{ s_idx, rg_idx + 1, q, res });
    }

    res.scanned_rowgroups += 1;
    const sl = sm.streams[rg_idx];

    // Decode predicate columns first (early filter columns)
    rle.decodeRleV2(
        stripe.g_stream_arena[sl.shipdate_off .. sl.shipdate_off + sl.shipdate_len],
        &stripe.g_batch.shipdate,
    );
    rle.decodeRleV2(
        stripe.g_stream_arena[sl.custkey_off .. sl.custkey_off + sl.custkey_len],
        &stripe.g_batch.custkey,
    );
    rle.decodeRleV2(
        stripe.g_stream_arena[sl.price_off .. sl.price_off + sl.price_len],
        &stripe.g_batch.price,
    );
    rle.decodeRleV2(
        stripe.g_stream_arena[sl.status_id_off .. sl.status_id_off + sl.status_id_len],
        &stripe.g_batch.status_id,
    );

    vectorizedFilterBatch(q);

    // Late materialization: only decode payload & dictionary strings if rows survived!
    if (stripe.g_batch.sel_len > 0) {
        rle.decodeRleV2(
            stripe.g_stream_arena[sl.orderkey_off .. sl.orderkey_off + sl.orderkey_len],
            &stripe.g_batch.orderkey,
        );
        rle.decodeRleV2(
            stripe.g_stream_arena[sl.region_id_off .. sl.region_id_off + sl.region_id_len],
            &stripe.g_batch.region_id,
        );

        const n_sel = stripe.g_batch.sel_len;
        for (0..n_sel) |k| {
            const r = stripe.g_batch.sel[k];
            const ok = stripe.g_batch.orderkey[r];
            const pr = stripe.g_batch.price[r];
            const sid: usize = @intCast(stripe.g_batch.status_id[r]);
            const rid: usize = @intCast(stripe.g_batch.region_id[r]);

            res.matched_rows += 1;
            res.sum_price += pr;
            res.sum_orderkey += ok;
            res.region_counts[rid] += 1;
            res.region_sums[rid] += pr;

            // Materialize dictionary string slices from Dictionary + StringBlob arenas
            const s_ent = stripe.g_dict_entries[sm.status_dict_start + sid];
            const r_ent = stripe.g_dict_entries[sm.region_dict_start + rid];
            const s_bytes = stripe.g_string_blob[s_ent.blob_off .. s_ent.blob_off + s_ent.blob_len];
            const r_bytes = stripe.g_string_blob[r_ent.blob_off .. r_ent.blob_off + r_ent.blob_len];

            var h = XxHash64.init(@intCast(ok));
            h.update(s_bytes);
            h.update(r_bytes);
            res.str_digest ^= h.final();
            res.late_mat_strings += 2;
        }
    }

    return @call(.always_tail, scanRowGroupTail, .{ s_idx, rg_idx + 1, q, res });
}

pub fn executeQueryAndVerify(q: QuerySpec) QueryResult {
    var res = QueryResult{};
    scanRowGroupTail(0, 0, q, &res);

    // Cross-check against unpruned ground truth scan
    var gt_rows: u64 = 0;
    var gt_sum_price: i64 = 0;
    var gt_sum_ok: i64 = 0;
    for (0..stripe.TOTAL_ROWS) |i| {
        const sd = stripe.g_gt_shipdate[i];
        const ck = stripe.g_gt_custkey[i];
        const pr = stripe.g_gt_price[i];
        const sid: i64 = stripe.g_gt_status_id[i];
        if (sd >= q.min_shipdate and sd <= q.max_shipdate and
            ck >= q.min_custkey and ck <= q.max_custkey and
            pr >= q.min_price and
            (q.target_status_id < 0 or sid == q.target_status_id))
        {
            gt_rows += 1;
            gt_sum_price += pr;
            gt_sum_ok += stripe.g_gt_orderkey[i];
        }
    }

    if (res.matched_rows != gt_rows or
        res.sum_price != gt_sum_price or
        res.sum_orderkey != gt_sum_ok)
    {
        @trap();
    }

    return res;
}
