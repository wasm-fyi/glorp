//! Multi-memory ORC Stripe Storage:
//! Dedicated static linear arenas simulating separate Wasm 3.0 memories for:
//!   1. Dictionary Memory (unique string offsets & lengths per stripe)
//!   2. String Blob Memory (packed UTF-8 string bytes)
//!   3. Encoded Stream Memory (RLEv2 compressed integer & dict-id streams + row-group stats)
//!   4. Output VectorBatch Memory (1,024-row columnar decode buffers)

const std = @import("std");
const rle = @import("orc_rle.zig");

pub const NUM_STRIPES: usize = 4;
pub const RG_PER_STRIPE: usize = 4;
pub const RG_ROWS: usize = 1024;
pub const STRIPE_ROWS: usize = RG_PER_STRIPE * RG_ROWS; // 4096 rows per stripe
pub const TOTAL_ROWS: usize = NUM_STRIPES * STRIPE_ROWS; // 16384 rows total
pub const MAX_DICT_ENTRIES: usize = 128;

pub const RowGroupStats = struct {
    min_orderkey: i64,
    max_orderkey: i64,
    min_custkey: i64,
    max_custkey: i64,
    min_shipdate: i64,
    max_shipdate: i64,
    min_price: i64,
    max_price: i64,
    sum_price: i64,
    row_count: u32,
};

pub const RgStreamSlice = struct {
    orderkey_off: u32,
    orderkey_len: u32,
    custkey_off: u32,
    custkey_len: u32,
    shipdate_off: u32,
    shipdate_len: u32,
    price_off: u32,
    price_len: u32,
    status_id_off: u32,
    status_id_len: u32,
    region_id_off: u32,
    region_id_len: u32,
};

pub const DictEntry = struct {
    blob_off: u32,
    blob_len: u16,
};

pub const StripeMeta = struct {
    stats: [RG_PER_STRIPE]RowGroupStats,
    streams: [RG_PER_STRIPE]RgStreamSlice,
    status_dict_start: u32,
    status_dict_count: u32,
    region_dict_start: u32,
    region_dict_count: u32,
};

// Dedicated Arena 1: Dictionary Entries
pub var g_dict_entries: [NUM_STRIPES * MAX_DICT_ENTRIES]DictEntry = undefined;
pub var g_dict_top: usize = 0;

// Dedicated Arena 2: String Blob Arena (64 KiB)
pub var g_string_blob: [65536]u8 = undefined;
pub var g_blob_top: usize = 0;

// Dedicated Arena 3: Encoded RLEv2 Streams Arena (1 MiB)
pub var g_stream_arena: [1048576]u8 = undefined;
pub var g_stream_top: usize = 0;

// Dedicated Arena 4: Output VectorBatch (1,024 rows)
pub const VectorBatch = struct {
    orderkey: [RG_ROWS]i64,
    custkey: [RG_ROWS]i64,
    shipdate: [RG_ROWS]i64,
    price: [RG_ROWS]i64,
    status_id: [RG_ROWS]i64,
    region_id: [RG_ROWS]i64,
    sel: [RG_ROWS]u16,
    sel_len: u32,
    mat_str_hashes: [RG_ROWS]u64,
};
pub var g_batch: VectorBatch = undefined;

pub var g_stripes: [NUM_STRIPES]StripeMeta = undefined;
pub var g_encode_stats: rle.EncodeStats = .{};

// Ground truth raw columns for verification (kept in scratch)
pub var g_gt_orderkey: [TOTAL_ROWS]i64 = undefined;
pub var g_gt_custkey: [TOTAL_ROWS]i64 = undefined;
pub var g_gt_shipdate: [TOTAL_ROWS]i64 = undefined;
pub var g_gt_price: [TOTAL_ROWS]i64 = undefined;
pub var g_gt_status_id: [TOTAL_ROWS]u16 = undefined;
pub var g_gt_region_id: [TOTAL_ROWS]u16 = undefined;

const STATUS_NAMES = [_][]const u8{
    "OPEN",
    "FULFILLED",
    "BACKORDER",
    "SHIPPED",
    "CANCELLED",
    "RETURNED",
};

const REGION_NAMES = [_][]const u8{
    "AMERICAS_NORTH",
    "AMERICAS_SOUTH",
    "EMEA_WEST",
    "EMEA_CENTRAL",
    "APAC_EAST",
    "APAC_SOUTH",
    "NORDICS",
    "ANZ",
};

inline fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn pushDictEntry(str_bytes: []const u8) DictEntry {
    const off: u32 = @intCast(g_blob_top);
    @memcpy(g_string_blob[g_blob_top .. g_blob_top + str_bytes.len], str_bytes);
    g_blob_top += str_bytes.len;
    const ent = DictEntry{
        .blob_off = off,
        .blob_len = @intCast(str_bytes.len),
    };
    g_dict_entries[g_dict_top] = ent;
    g_dict_top += 1;
    return ent;
}

fn encodeColStream(vals: []const i64) struct { off: u32, len: u32 } {
    const off: u32 = @intCast(g_stream_top);
    const written = rle.encodeRleV2(vals, g_stream_arena[g_stream_top..], &g_encode_stats);
    g_stream_top += written;
    return .{ .off = off, .len = @intCast(written) };
}

pub fn resetAndBuildOrcFile() void {
    g_dict_top = 0;
    g_blob_top = 0;
    g_stream_top = 0;
    g_encode_stats = .{};

    var rng: u64 = 0x57A8B057_08C02026;
    var tmp_i64: [RG_ROWS]i64 = undefined;

    for (0..NUM_STRIPES) |s_idx| {
        var sm = &g_stripes[s_idx];

        // Build per-stripe String Dictionaries in Dictionary + StringBlob arenas
        sm.status_dict_start = @intCast(g_dict_top);
        sm.status_dict_count = STATUS_NAMES.len;
        for (STATUS_NAMES) |sn| {
            _ = pushDictEntry(sn);
        }
        sm.region_dict_start = @intCast(g_dict_top);
        sm.region_dict_count = REGION_NAMES.len;
        for (REGION_NAMES) |rn| {
            _ = pushDictEntry(rn);
        }

        for (0..RG_PER_STRIPE) |rg_idx| {
            const global_rg = s_idx * RG_PER_STRIPE + rg_idx;
            const base_row = global_rg * RG_ROWS;

            var st = RowGroupStats{
                .min_orderkey = std.math.maxInt(i64),
                .max_orderkey = std.math.minInt(i64),
                .min_custkey = std.math.maxInt(i64),
                .max_custkey = std.math.minInt(i64),
                .min_shipdate = std.math.maxInt(i64),
                .max_shipdate = std.math.minInt(i64),
                .min_price = std.math.maxInt(i64),
                .max_price = std.math.minInt(i64),
                .sum_price = 0,
                .row_count = RG_ROWS,
            };

            // Partition shipdate & custkey bands cleanly across RowGroups so SARG
            // pushdown prunes non-overlapping row groups!
            const date_base: i64 = 20240101 + @as(i64, @intCast(global_rg)) * 100;
            const cust_band: i64 = @as(i64, @intCast((global_rg % 4) * 5000));

            for (0..RG_ROWS) |r| {
                const row_id = base_row + r;
                const rv = splitmix64(&rng);

                const ok: i64 = @as(i64, @intCast(row_id)) * 3 + 100;
                const ck: i64 = cust_band + @as(i64, @intCast(rv % 4800));
                const sd: i64 = date_base + @as(i64, @intCast((r >> 4) % 28));
                const pr: i64 = 500 + @as(i64, @intCast((rv >> 20) % 25000));
                const sid: u16 = @intCast((r >> 3) % STATUS_NAMES.len);
                const rid: u16 = @intCast(((rv >> 40) + global_rg) % REGION_NAMES.len);

                g_gt_orderkey[row_id] = ok;
                g_gt_custkey[row_id] = ck;
                g_gt_shipdate[row_id] = sd;
                g_gt_price[row_id] = pr;
                g_gt_status_id[row_id] = sid;
                g_gt_region_id[row_id] = rid;

                if (ok < st.min_orderkey) st.min_orderkey = ok;
                if (ok > st.max_orderkey) st.max_orderkey = ok;
                if (ck < st.min_custkey) st.min_custkey = ck;
                if (ck > st.max_custkey) st.max_custkey = ck;
                if (sd < st.min_shipdate) st.min_shipdate = sd;
                if (sd > st.max_shipdate) st.max_shipdate = sd;
                if (pr < st.min_price) st.min_price = pr;
                if (pr > st.max_price) st.max_price = pr;
                st.sum_price += pr;
            }

            sm.stats[rg_idx] = st;

            var sl: RgStreamSlice = undefined;
            const c_ok = encodeColStream(g_gt_orderkey[base_row .. base_row + RG_ROWS]);
            sl.orderkey_off = c_ok.off;
            sl.orderkey_len = c_ok.len;

            const c_ck = encodeColStream(g_gt_custkey[base_row .. base_row + RG_ROWS]);
            sl.custkey_off = c_ck.off;
            sl.custkey_len = c_ck.len;

            const c_sd = encodeColStream(g_gt_shipdate[base_row .. base_row + RG_ROWS]);
            sl.shipdate_off = c_sd.off;
            sl.shipdate_len = c_sd.len;

            const c_pr = encodeColStream(g_gt_price[base_row .. base_row + RG_ROWS]);
            sl.price_off = c_pr.off;
            sl.price_len = c_pr.len;

            for (0..RG_ROWS) |r| tmp_i64[r] = g_gt_status_id[base_row + r];
            const c_sid = encodeColStream(tmp_i64[0..RG_ROWS]);
            sl.status_id_off = c_sid.off;
            sl.status_id_len = c_sid.len;

            for (0..RG_ROWS) |r| tmp_i64[r] = g_gt_region_id[base_row + r];
            const c_rid = encodeColStream(tmp_i64[0..RG_ROWS]);
            sl.region_id_off = c_rid.off;
            sl.region_id_len = c_rid.len;

            sm.streams[rg_idx] = sl;
        }
    }
}
