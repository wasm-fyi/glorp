const std = @import("std");
const schema = @import("schema.zig");
const expr = @import("expr.zig");

// SIMD128 4-lane cost vector: [cpu_ops, io_pages, mem_pressure, startup_overhead]
pub const CostVec = schema.Vec4f;
pub const COST_WEIGHTS = CostVec{ 1.0, 4.25, 0.35, 1.5 };

const WORK_MEM_BYTES: f64 = 16.0 * 1024.0 * 1024.0;
const PAGE_BYTES: f64 = 8192.0;

inline fn clampF32(v: f64) f32 {
    if (v <= 0.0) return 0.0;
    if (v >= 1.0e28) return 1.0e28;
    return @floatCast(v);
}

inline fn log2Safe(n: f64) f64 {
    return if (n <= 1.0) 1.0 else std.math.log2(n);
}

pub fn evalCostVector(cv: CostVec) f64 {
    const weighted = cv * COST_WEIGHTS;
    const sum: f32 = @reduce(.Add, weighted);
    return @floatCast(sum);
}

// Compute local physical operator cost (excluding child subplan costs)
pub fn localOperatorCost(
    op: expr.Op,
    out_props: expr.LogicalProps,
    child0_props: ?expr.LogicalProps,
    child1_props: ?expr.LogicalProps,
) f64 {
    var cv = CostVec{ 0.0, 0.0, 0.0, 0.0 };

    switch (op) {
        .seq_scan => |tid| {
            const t = schema.TABLES[tid];
            const pages = @max(1.0, (t.rows * @as(f64, @floatFromInt(t.row_width))) / PAGE_BYTES);
            cv = CostVec{
                clampF32(t.rows * 0.015),
                clampF32(pages * 1.0),
                clampF32(16.0),
                clampF32(2.0),
            };
        },
        .index_scan => |s| {
            const t = schema.TABLES[s.table_id];
            const idx = schema.INDEXES[s.index_id];
            const sel: f64 = if (s.has_pred) schema.estimateSelectivity(s.pred) else 1.0;
            const matched = @max(1.0, t.rows * sel);
            const tree_height = @max(2.0, log2Safe(t.rows) / 7.0);
            const covering = (out_props.cols & ~idx.covering_cols) == 0;
            const leaf_pages = @max(1.0, (matched * 20.0) / PAGE_BYTES);
            const heap_io: f64 = if (covering)
                0.0
            else if (idx.is_clustered)
                @max(1.0, (matched * @as(f64, @floatFromInt(t.row_width))) / PAGE_BYTES)
            else
                matched * 0.65;
            cv = CostVec{
                clampF32(matched * 0.02 + tree_height * 4.0),
                clampF32(tree_height + leaf_pages + heap_io),
                clampF32(24.0),
                clampF32(tree_height * 2.0),
            };
        },
        .phys_filter => {
            const in_rows = if (child0_props) |c| c.rows else out_props.rows;
            cv = CostVec{
                clampF32(in_rows * 0.012),
                0.0,
                0.0,
                0.5,
            };
        },
        .phys_project => {
            const in_rows = if (child0_props) |c| c.rows else out_props.rows;
            cv = CostVec{
                clampF32(in_rows * 0.004),
                0.0,
                0.0,
                0.2,
            };
        },
        .hash_join => {
            const l = child0_props.?;
            const r = child1_props.?;
            // Probe left, build hash table on right
            const build_bytes = r.rows * @as(f64, @floatFromInt(r.row_width));
            const spill_factor: f64 = if (build_bytes > WORK_MEM_BYTES)
                1.0 + (build_bytes / WORK_MEM_BYTES) * 0.45
            else
                1.0;
            const cpu = (r.rows * 0.045 + l.rows * 0.032 + out_props.rows * 0.01) * spill_factor;
            const io = if (build_bytes > WORK_MEM_BYTES) (build_bytes / PAGE_BYTES) * 1.4 else 0.0;
            const mem = build_bytes / 1024.0;
            cv = CostVec{
                clampF32(cpu),
                clampF32(io),
                clampF32(mem * 0.05),
                clampF32(r.rows * 0.02 + 12.0),
            };
        },
        .merge_join => {
            const l = child0_props.?;
            const r = child1_props.?;
            const cpu = (l.rows + r.rows) * 0.018 + out_props.rows * 0.01;
            cv = CostVec{
                clampF32(cpu),
                0.0,
                clampF32(8.0),
                clampF32(4.0),
            };
        },
        .nested_loop_join => {
            const l = child0_props.?;
            const r = child1_props.?;
            const pairs = l.rows * r.rows;
            const cpu = pairs * 0.025 + out_props.rows * 0.01;
            cv = CostVec{
                clampF32(cpu),
                0.0,
                clampF32(4.0),
                clampF32(1.0),
            };
        },
        .hash_agg => {
            const c = child0_props.?;
            const ht_bytes = out_props.rows * @as(f64, @floatFromInt(out_props.row_width + 24));
            const spill_io: f64 = if (ht_bytes > WORK_MEM_BYTES) (ht_bytes / PAGE_BYTES) * 1.2 else 0.0;
            cv = CostVec{
                clampF32(c.rows * 0.038 + out_props.rows * 0.02),
                clampF32(spill_io),
                clampF32((ht_bytes / 1024.0) * 0.05),
                clampF32(out_props.rows * 0.015 + 8.0),
            };
        },
        .stream_agg => {
            const c = child0_props.?;
            cv = CostVec{
                clampF32(c.rows * 0.016 + out_props.rows * 0.008),
                0.0,
                clampF32(4.0),
                clampF32(1.0),
            };
        },
        .quick_sort => {
            const c = child0_props.?;
            const n = @max(1.0, c.rows);
            const sort_bytes = n * @as(f64, @floatFromInt(c.row_width));
            const spill_io: f64 = if (sort_bytes > WORK_MEM_BYTES) (sort_bytes / PAGE_BYTES) * 2.0 else 0.0;
            cv = CostVec{
                clampF32(n * log2Safe(n) * 0.024),
                clampF32(spill_io),
                clampF32((sort_bytes / 1024.0) * 0.04),
                clampF32(n * 0.015),
            };
        },
        .top_n => |t| {
            const c = child0_props.?;
            const n = @max(1.0, c.rows);
            const k = @max(2.0, @as(f64, @floatFromInt(t.limit)));
            cv = CostVec{
                clampF32(n * log2Safe(k) * 0.016),
                0.0,
                clampF32(k * 0.25),
                clampF32(k * 0.1),
            };
        },
        .phys_limit => |lim| {
            const n = @min(@as(f64, @floatFromInt(lim)), if (child0_props) |c| c.rows else out_props.rows);
            cv = CostVec{
                clampF32(n * 0.003),
                0.0,
                0.0,
                0.1,
            };
        },
        else => return std.math.inf(f64),
    }

    // Mix SIMD profile modulation slightly to account for data skew
    const skew_adj: f64 = @floatCast(1.0 + out_props.profile[2] * 0.02);
    return evalCostVector(cv) * skew_adj;
}

// Saturating float-to-int quantized cost for deterministic checksums
pub fn quantizeCost(c: f64) u64 {
    if (!std.math.isFinite(c) or c <= 0.0) return 0;
    const scaled = c * 100.0;
    if (scaled >= 1.8e19) return std.math.maxInt(u64);
    return @intFromFloat(scaled);
}
