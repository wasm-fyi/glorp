const std = @import("std");
const rle = @import("rle_bitpack.zig");
const pq = @import("parquet_page.zig");

pub const ExpectedPage = struct {
    rep: []u32,
    def: []u32,
    values: []i32,
};

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

pub fn generateAndEncodePage(
    allocator: std.mem.Allocator,
    seed: u64,
    num_values: usize,
    dict_cardinality: usize,
    dict_bw: u6,
) !struct { dict: pq.DictPage, page: pq.DataPage, exp: ExpectedPage } {
    var rng = seed;

    const dict_vals = try allocator.alloc(i32, dict_cardinality);
    for (0..dict_cardinality) |i| {
        const r = splitmix64(&rng);
        dict_vals[i] = @as(i32, @intCast(r & 0xFFFF)) - 12000;
    }

    const rep = try allocator.alloc(u32, num_values);
    const def = try allocator.alloc(u32, num_values);
    const exp_vals = try allocator.alloc(i32, num_values);
    var dict_ids: std.ArrayListUnmanaged(u32) = .empty;

    for (0..num_values) |i| {
        const r = splitmix64(&rng);
        // Create realistic repetition runs (nested lists of 1..5 items) and occasional empty/null entries
        if (i == 0 or (r & 7) < 3) {
            rep[i] = 0; // new top-level record
        } else if ((r & 15) == 15) {
            rep[i] = 2; // nested sub-item
        } else {
            rep[i] = 1; // list continuation
        }

        // Definition level 0..3 (3 = defined value, <3 = null at various nesting depths)
        if ((i % 40) >= 32) {
            def[i] = 2; // RLE-friendly null streak
        } else if ((r & 31) == 0) {
            def[i] = 1;
        } else {
            def[i] = 3;
        }

        if (def[i] == 3) {
            // Mix RLE-friendly clustered dictionary IDs and high-entropy IDs
            var did: u32 = undefined;
            if ((i % 64) < 20) {
                did = @intCast((i / 64) % dict_cardinality);
            } else {
                did = @intCast((r >> 16) % dict_cardinality);
            }
            try dict_ids.append(allocator, did);
            exp_vals[i] = dict_vals[did];
        } else {
            exp_vals[i] = 0;
        }
    }

    const rep_stream = try rle.encodeHybrid(allocator, rep, 2);
    const def_stream = try rle.encodeHybrid(allocator, def, 2);
    const raw_dict_stream = try rle.encodeHybrid(allocator, dict_ids.items, dict_bw);

    var dict_stream = try allocator.alloc(u8, raw_dict_stream.len + 1);
    dict_stream[0] = @intCast(dict_bw);
    @memcpy(dict_stream[1..], raw_dict_stream);

    return .{
        .dict = .{ .values = dict_vals },
        .page = .{
            .num_values = num_values,
            .max_rep_level = 2,
            .max_def_level = 3,
            .rep_bit_width = 2,
            .def_bit_width = 2,
            .dict_bit_width = dict_bw,
            .rep_stream = rep_stream,
            .def_stream = def_stream,
            .dict_stream = dict_stream,
        },
        .exp = .{
            .rep = rep,
            .def = def,
            .values = exp_vals,
        },
    };
}
