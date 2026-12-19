const std = @import("std");
const mod = @import("cpg_model.zig");

pub const GroundTruth = struct {
    seq: []u8,
    labels: []u8, // 1 = CpG+, 0 = CpG-
};

fn sampleRow(prng: *std.Random.SplitMix64, row: [4]f64) u8 {
    const u = @as(f64, @floatFromInt(prng.next() & 0xFFFFFFFF)) / 4294967296.0;
    var acc: f64 = 0.0;
    for (0..3) |j| {
        acc += row[j];
        if (u < acc) return @intCast(j);
    }
    return 3;
}

pub fn synthGenomicContig(
    alloc: std.mem.Allocator,
    seed: u64,
    len: usize,
) !GroundTruth {
    var prng = std.Random.SplitMix64.init(seed);
    const seq = try alloc.alloc(u8, len);
    const labels = try alloc.alloc(u8, len);

    // Build alternating background and planted CpG islands (220..520 bp each)
    var pos: usize = 0;
    var in_cpg = false;
    var cur_base: u8 = @intCast(prng.next() & 3);

    while (pos < len) {
        const seg_len: usize = if (in_cpg)
            220 + @as(usize, @intCast(prng.next() % 300))
        else
            480 + @as(usize, @intCast(prng.next() % 520));
        const end_pos = @min(len, pos + seg_len);

        while (pos < end_pos) : (pos += 1) {
            const row = if (in_cpg) mod.CPG_PLUS_RAW[cur_base] else mod.CPG_MINUS_RAW[cur_base];
            cur_base = sampleRow(&prng, row);
            seq[pos] = cur_base;
            labels[pos] = if (in_cpg) 1 else 0;
        }
        in_cpg = !in_cpg;
    }

    return .{ .seq = seq, .labels = labels };
}
