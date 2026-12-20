//! glorp v3: starburst-orc-vect
//! Vectorized columnar ORC reader using separate Wasm linear arenas for dictionary,
//! string blob, encoded RLEv2 streams, and output VectorBatch buffers, with SARG
//! filter pushdown, late materialization, and tail-call row-group scanning.

const std = @import("std");
const XxHash64 = std.hash.XxHash64;
const Crc32 = std.hash.Crc32;
const stripe = @import("orc_stripe.zig");
const exec = @import("orc_vect_exec.zig");

export fn benchmark() u64 {
    stripe.resetAndBuildOrcFile();

    const queries = [_]exec.QuerySpec{
        // Q1: Narrow date & custkey band -> heavy SARG pruning
        .{
            .min_shipdate = 20240400,
            .max_shipdate = 20240930,
            .min_custkey = 1000,
            .max_custkey = 9000,
            .min_price = 12000,
            .target_status_id = 1, // "FULFILLED"
        },
        // Q2: Upper date range with high price filter
        .{
            .min_shipdate = 20241000,
            .max_shipdate = 20241600,
            .min_custkey = 5000,
            .max_custkey = 18000,
            .min_price = 18000,
            .target_status_id = -1,
        },
        // Q3: Selective custkey range across all dates
        .{
            .min_shipdate = 20240000,
            .max_shipdate = 20242000,
            .min_custkey = 15000,
            .max_custkey = 19500,
            .min_price = 8000,
            .target_status_id = 3, // "SHIPPED"
        },
        // Q4: Broad aggregation query
        .{
            .min_shipdate = 20240100,
            .max_shipdate = 20241530,
            .min_custkey = 0,
            .max_custkey = 25000,
            .min_price = 15000,
            .target_status_id = 0, // "OPEN"
        },
    };

    var hasher = XxHash64.init(0x57A8B057);
    var total_pruned: u32 = 0;
    var total_scanned: u32 = 0;

    for (queries) |q| {
        const res = exec.executeQueryAndVerify(q);
        total_pruned += res.pruned_rowgroups;
        total_scanned += res.scanned_rowgroups;

        hasher.update(std.mem.asBytes(&res.matched_rows));
        hasher.update(std.mem.asBytes(&res.sum_price));
        hasher.update(std.mem.asBytes(&res.sum_orderkey));
        hasher.update(std.mem.asBytes(&res.pruned_rowgroups));
        hasher.update(std.mem.asBytes(&res.late_mat_strings));
        hasher.update(std.mem.asBytes(&res.str_digest));
        hasher.update(std.mem.asBytes(&res.region_counts));
        hasher.update(std.mem.asBytes(&res.region_sums));
    }

    const stream_crc = Crc32.hash(stripe.g_stream_arena[0..stripe.g_stream_top]);
    hasher.update(std.mem.asBytes(&stream_crc));
    hasher.update(std.mem.asBytes(&stripe.g_encode_stats));
    hasher.update(std.mem.asBytes(&total_pruned));
    hasher.update(std.mem.asBytes(&total_scanned));

    return hasher.final();
}
