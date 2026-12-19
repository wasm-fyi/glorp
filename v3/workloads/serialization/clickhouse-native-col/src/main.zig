const std = @import("std");
const cols = @import("columns.zig");
const lz4 = @import("lz4_block.zig");

/// Deterministic resettable arena in wasm64 linear memory (100% pure & idempotent)
var heap_backing: [6 * 1024 * 1024]u8 align(64) = undefined;

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

inline fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

const SERVICES = [_][]const u8{
    "", // LowCardinality index 0 default sentinel
    "api-gateway",
    "auth-verifier",
    "clickhouse-ingestor",
    "billing-worker",
    "search-ranker",
    "edge-cdn-proxy",
};

const ERRORS = [_][]const u8{
    "", // NULL sentinel at index 0 for LowCardinality(Nullable(String))
    "E_TIMEOUT",
    "E_CONN_RESET",
    "E_QUOTA_EXCEEDED",
    "E_BAD_SIGNATURE",
};

const TAG_POOL = [_][]const u8{
    "prod", "canary", "grpc", "http2", "tls13", "eu-west", "us-east", "cache-hit",
};

fn buildSyntheticBlock(gpa: std.mem.Allocator, batch_id: usize, nrows: usize, rng: *u64) !cols.NativeBlock {
    const dt_u64 = try cols.parseTypeName(gpa, "UInt64");
    const dt_i64 = try cols.parseTypeName(gpa, "Int64");
    const dt_f64 = try cols.parseTypeName(gpa, "Float64");
    const dt_str = try cols.parseTypeName(gpa, "String");
    const dt_null_u32 = try cols.parseTypeName(gpa, "Nullable(UInt32)");
    const dt_lc_str = try cols.parseTypeName(gpa, "LowCardinality(String)");
    const dt_lc_null_str = try cols.parseTypeName(gpa, "LowCardinality(Nullable(String))");
    const dt_arr_str = try cols.parseTypeName(gpa, "Array(String)");
    const dt_arr_null_i64 = try cols.parseTypeName(gpa, "Array(Nullable(Int64))");
    const dt_map_str_i64 = try cols.parseTypeName(gpa, "Map(String, Int64)");

    const ts_arr = try gpa.alloc(u64, nrows);
    const dur_arr = try gpa.alloc(i64, nrows);
    const cpu_arr = try gpa.alloc(f64, nrows);

    const status_nmap = try gpa.alloc(u8, nrows);
    const status_vals = try gpa.alloc(u32, nrows);

    const svc_indices = try gpa.alloc(u32, nrows);
    const err_indices = try gpa.alloc(u32, nrows);

    const tag_offs = try gpa.alloc(u64, nrows);
    var tag_elems = std.ArrayListUnmanaged([]const u8).empty;

    const span_offs = try gpa.alloc(u64, nrows);
    var span_nmap = std.ArrayListUnmanaged(u8).empty;
    var span_vals = std.ArrayListUnmanaged(i64).empty;

    const map_offs = try gpa.alloc(u64, nrows);
    var map_keys = std.ArrayListUnmanaged([]const u8).empty;
    var map_vals = std.ArrayListUnmanaged(i64).empty;

    for (0..nrows) |r| {
        const x1 = splitmix64(rng);
        const x2 = splitmix64(rng);

        ts_arr[r] = 1700000000000 + @as(u64, batch_id * 10000 + r * 7);
        dur_arr[r] = @intCast(50 + (x1 % 45000));
        cpu_arr[r] = @as(f64, @floatFromInt(1 + (x2 % 990))) / 1000.0;

        if ((x1 & 7) == 0) {
            status_nmap[r] = 1;
            status_vals[r] = 0;
        } else {
            status_nmap[r] = 0;
            status_vals[r] = switch (x1 % 4) {
                0 => 200,
                1 => 204,
                2 => 429,
                else => 503,
            };
        }

        svc_indices[r] = @intCast(1 + (x1 % (SERVICES.len - 1)));
        err_indices[r] = if ((x2 & 3) == 0) @intCast(1 + (x2 % (ERRORS.len - 1))) else 0;

        const ntags: usize = @intCast(1 + (x1 % 4));
        for (0..ntags) |t| {
            try tag_elems.append(gpa, TAG_POOL[(r + t + batch_id) % TAG_POOL.len]);
        }
        tag_offs[r] = @intCast(tag_elems.items.len);

        const nspans: usize = @intCast(x2 % 4);
        for (0..nspans) |sp| {
            if (((sp + r) & 3) == 0) {
                try span_nmap.append(gpa, 1);
                try span_vals.append(gpa, 0);
            } else {
                try span_nmap.append(gpa, 0);
                try span_vals.append(gpa, @intCast(10 + ((x1 >> @intCast(sp * 3)) & 0x3FF)));
            }
        }
        span_offs[r] = @intCast(span_vals.items.len);

        const nkv: usize = @intCast(1 + (x2 & 1));
        for (0..nkv) |k| {
            try map_keys.append(gpa, if (k == 0) "rx_bytes" else "tx_bytes");
            try map_vals.append(gpa, @intCast(128 + ((x1 >> @intCast(k * 5)) & 0xFFFF)));
        }
        map_offs[r] = @intCast(map_keys.items.len);
    }

    const svc_dict_strs = try gpa.dupe([]const u8, &SERVICES);
    const svc_dict_data = try gpa.create(cols.ColumnData);
    svc_dict_data.* = .{ .string = svc_dict_strs };

    const err_dict_strs = try gpa.dupe([]const u8, &ERRORS);
    const err_dict_data = try gpa.create(cols.ColumnData);
    err_dict_data.* = .{ .string = err_dict_strs };

    const c_ts = try gpa.create(cols.ColumnData);
    c_ts.* = .{ .uint64 = ts_arr };
    const c_dur = try gpa.create(cols.ColumnData);
    c_dur.* = .{ .int64 = dur_arr };
    const c_cpu = try gpa.create(cols.ColumnData);
    c_cpu.* = .{ .float64 = cpu_arr };

    const c_st_inner = try gpa.create(cols.ColumnData);
    c_st_inner.* = .{ .uint32 = status_vals };
    const c_st = try gpa.create(cols.ColumnData);
    c_st.* = .{ .nullable = .{ .null_map = status_nmap, .inner = c_st_inner } };

    const c_svc = try gpa.create(cols.ColumnData);
    c_svc.* = .{ .low_cardinality = .{ .dict = svc_dict_data, .indices = svc_indices, .has_nulls = false } };

    const c_err = try gpa.create(cols.ColumnData);
    c_err.* = .{ .low_cardinality = .{ .dict = err_dict_data, .indices = err_indices, .has_nulls = true } };

    const c_tags_elems = try gpa.create(cols.ColumnData);
    c_tags_elems.* = .{ .string = try tag_elems.toOwnedSlice(gpa) };
    const c_tags = try gpa.create(cols.ColumnData);
    c_tags.* = .{ .array = .{ .offsets = tag_offs, .elements = c_tags_elems } };

    const c_sp_inner = try gpa.create(cols.ColumnData);
    c_sp_inner.* = .{ .int64 = try span_vals.toOwnedSlice(gpa) };
    const c_sp_null = try gpa.create(cols.ColumnData);
    c_sp_null.* = .{ .nullable = .{ .null_map = try span_nmap.toOwnedSlice(gpa), .inner = c_sp_inner } };
    const c_spans = try gpa.create(cols.ColumnData);
    c_spans.* = .{ .array = .{ .offsets = span_offs, .elements = c_sp_null } };

    const c_mk = try gpa.create(cols.ColumnData);
    c_mk.* = .{ .string = try map_keys.toOwnedSlice(gpa) };
    const c_mv = try gpa.create(cols.ColumnData);
    c_mv.* = .{ .int64 = try map_vals.toOwnedSlice(gpa) };
    const c_map = try gpa.create(cols.ColumnData);
    c_map.* = .{ .map = .{ .offsets = map_offs, .keys = c_mk, .values = c_mv } };

    _ = dt_str;
    const block_cols = try gpa.alloc(cols.Column, 9);
    block_cols[0] = .{ .name = "ts_ms", .dtype = dt_u64, .data = c_ts };
    block_cols[1] = .{ .name = "service", .dtype = dt_lc_str, .data = c_svc };
    block_cols[2] = .{ .name = "error_code", .dtype = dt_lc_null_str, .data = c_err };
    block_cols[3] = .{ .name = "http_status", .dtype = dt_null_u32, .data = c_st };
    block_cols[4] = .{ .name = "duration_us", .dtype = dt_i64, .data = c_dur };
    block_cols[5] = .{ .name = "cpu_ratio", .dtype = dt_f64, .data = c_cpu };
    block_cols[6] = .{ .name = "tags", .dtype = dt_arr_str, .data = c_tags };
    block_cols[7] = .{ .name = "span_us", .dtype = dt_arr_null_i64, .data = c_spans };
    block_cols[8] = .{ .name = "io_counters", .dtype = dt_map_str_i64, .data = c_map };

    return .{ .rows = nrows, .columns = block_cols };
}

/// Vectorized columnar GROUP BY over LowCardinality dictionary indices (zero string materialization)
fn aggregateByService(blk: cols.NativeBlock) u64 {
    const svc_lc = blk.columns[1].data.low_cardinality;
    const dur = blk.columns[4].data.int64;
    const err_lc = blk.columns[2].data.low_cardinality;
    const spans = blk.columns[7].data.array;
    const span_null = spans.elements.nullable;
    const span_vals = span_null.inner.int64;

    var sum_dur: [16]i64 = @splat(0);
    var cnt_svc: [16]u64 = @splat(0);
    var err_cnt: [16]u64 = @splat(0);

    for (0..blk.rows) |r| {
        const sid = svc_lc.indices[r];
        sum_dur[sid] += dur[r];
        cnt_svc[sid] += 1;
        if (err_lc.indices[r] != 0) err_cnt[sid] += 1;
    }

    var non_null_spans: i64 = 0;
    for (0..span_vals.len) |i| {
        if (span_null.null_map[i] == 0) non_null_spans += span_vals[i];
    }

    var h: u64 = 14695981039346656037;
    for (0..SERVICES.len) |i| {
        h = fnvMix(h, @bitCast(sum_dur[i]));
        h = fnvMix(h, cnt_svc[i]);
        h = fnvMix(h, err_cnt[i]);
    }
    return fnvMix(h, @bitCast(non_null_spans));
}

fn runPipeline() !u64 {
    if (@sizeOf(usize) != 8) return error.UnexpectedPointerWidth;

    var fba = std.heap.FixedBufferAllocator.init(&heap_backing);
    const gpa = fba.allocator();

    var rng: u64 = 0x43484E4154495645;
    var acc: u64 = 14695981039346656037;

    for (0..4) |batch_id| {
        const blk = try buildSyntheticBlock(gpa, batch_id, 256, &rng);
        const wire1 = try cols.serializeNativeBlock(gpa, blk);
        const compressed = try lz4.wrapClickHouseCompressed(gpa, wire1);
        const decompressed = try lz4.unwrapClickHouseCompressed(gpa, compressed);
        if (!std.mem.eql(u8, wire1, decompressed)) return 0xDEAD0001;

        const dec_blk = try cols.deserializeNativeBlock(gpa, decompressed);
        if (dec_blk.rows != blk.rows or dec_blk.columns.len != blk.columns.len) return 0xDEAD0002;
        for (blk.columns, dec_blk.columns) |ca, cb| {
            if (!std.mem.eql(u8, ca.name, cb.name)) return 0xDEAD0003;
            if (!ca.dtype.eql(cb.dtype.*)) return 0xDEAD0004;
            if (!cols.columnDataEql(ca.data, cb.data)) return 0xDEAD0005;
        }

        const wire2 = try cols.serializeNativeBlock(gpa, dec_blk);
        if (!std.mem.eql(u8, wire1, wire2)) return 0xDEAD0006;

        acc = fnvMix(acc, std.hash.XxHash64.hash(0x1337, wire1));
        acc = fnvMix(acc, @intCast(compressed.len));
        acc = fnvMix(acc, aggregateByService(dec_blk));
    }

    // Negative check: corrupt CityHash128 tag in compressed block must fail
    const tiny = try buildSyntheticBlock(gpa, 99, 8, &rng);
    const tiny_wire = try cols.serializeNativeBlock(gpa, tiny);
    const tiny_comp = try lz4.wrapClickHouseCompressed(gpa, tiny_wire);
    tiny_comp[2] ^= 0xFF;
    var neg_ok: u64 = 0;
    if (lz4.unwrapClickHouseCompressed(gpa, tiny_comp)) |_| {
        return 0xDEAD0007;
    } else |err| {
        if (err == error.ChecksumMismatch) neg_ok += 1;
    }

    return fnvMix(acc, neg_ok);
}

pub export fn benchmark() u64 {
    return runPipeline() catch 0xDEADFFFF;
}
