const std = @import("std");
const rle = @import("rle_bitpack.zig");

pub const Vec4i = @Vector(4, i32);

pub const DictPage = struct {
    values: []i32,
};

pub const DataPage = struct {
    num_values: usize,
    max_rep_level: u32,
    max_def_level: u32,
    rep_bit_width: u6,
    def_bit_width: u6,
    dict_bit_width: u6,
    rep_stream: []u8,
    def_stream: []u8,
    dict_stream: []u8, // prefixed with 1-byte bit_width followed by hybrid RLE/BitPack
};

pub const DecodedBatch = struct {
    rep: []u32,
    def: []u32,
    values: []i32,
    valid: []u8,
    num_rows: usize, // top-level records (rep == 0)
    num_defined: usize,
    simd_sum: i64,
    simd_hash: u32,
};

pub fn decodeDataPage(
    allocator: std.mem.Allocator,
    dict: *const DictPage,
    page: *const DataPage,
) !DecodedBatch {
    const n = page.num_values;
    const rep_out = try allocator.alloc(u32, n);
    const def_out = try allocator.alloc(u32, n);
    const dict_ids = try allocator.alloc(u32, n);
    const values = try allocator.alloc(i32, n);
    const valid = try allocator.alloc(u8, n);

    _ = rle.decodeHybrid(page.rep_stream, page.rep_bit_width, n, rep_out);
    _ = rle.decodeHybrid(page.def_stream, page.def_bit_width, n, def_out);

    var num_rows: usize = 0;
    var num_defined: usize = 0;
    for (0..n) |i| {
        if (rep_out[i] == 0) num_rows += 1;
        if (def_out[i] == page.max_def_level) num_defined += 1;
    }

    if (page.dict_stream.len > 0 and num_defined > 0) {
        const bw: u6 = @intCast(page.dict_stream[0]);
        _ = rle.decodeHybrid(page.dict_stream[1..], bw, num_defined, dict_ids[0..num_defined]);
    }

    // Materialize values from dictionary for defined slots (def == max_def_level)
    var d_cursor: usize = 0;
    for (0..n) |i| {
        if (def_out[i] == page.max_def_level) {
            const did = dict_ids[d_cursor];
            d_cursor += 1;
            values[i] = dict.values[@intCast(did)];
            valid[i] = 1;
        } else {
            values[i] = 0;
            valid[i] = 0;
        }
    }

    // SIMD128 analytical reduction over materialized column values
    var v_sum: Vec4i = @splat(0);
    var v_hash: Vec4i = @splat(0);
    const v_mul: Vec4i = @splat(0x27d4eb2d);
    var i: usize = 0;
    while (i + 4 <= n) : (i += 4) {
        const vv: Vec4i = values[i..][0..4].*;
        v_sum +%= vv;
        v_hash ^= vv *% v_mul;
    }
    var simd_sum: i64 = @as(i64, v_sum[0]) + @as(i64, v_sum[1]) + @as(i64, v_sum[2]) + @as(i64, v_sum[3]);
    var simd_hash: u32 = @bitCast(v_hash[0] ^ v_hash[1] ^ v_hash[2] ^ v_hash[3]);
    while (i < n) : (i += 1) {
        simd_sum += values[i];
        simd_hash ^= @as(u32, @bitCast(values[i])) *% 0x27d4eb2d;
    }

    return .{
        .rep = rep_out,
        .def = def_out,
        .values = values,
        .valid = valid,
        .num_rows = num_rows,
        .num_defined = num_defined,
        .simd_sum = simd_sum,
        .simd_hash = simd_hash,
    };
}
