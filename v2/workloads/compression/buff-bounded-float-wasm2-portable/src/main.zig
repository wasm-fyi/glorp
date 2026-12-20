const std = @import("std");
const buff = @import("buff.zig");

const NUM_SAMPLES: usize = 2048;
var arena_mem: [512 * 1024]u8 align(16) = undefined;
var src_col: [NUM_SAMPLES]f64 = undefined;
var dec_col: [NUM_SAMPLES]f64 = undefined;

inline fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn fillSensorColumn(col_id: usize, out: []f64, rng: *u64) void {
    for (out, 0..) |*slot, i| {
        const t: f64 = @as(f64, @floatFromInt(i)) * 0.03125;
        const u: f64 = @as(f64, @floatFromInt(splitmix64(rng) & 0xFFFF)) / 65536.0;
        slot.* = switch (col_id) {
            // Temperature (C): smooth wave + sensor jitter
            0 => 22.5 + 8.75 * @sin(t * 0.4) + (u - 0.5) * 0.8,
            // Atmospheric pressure (hPa)
            1 => 1013.25 + 14.5 * @cos(t * 0.15) + (u - 0.5) * 1.2,
            // GPS latitude around 37.7749
            2 => 37.7749 + 0.042 * @sin(t * 0.08) + (u - 0.5) * 0.002,
            // Power draw (Watts)
            else => 145.0 + 95.0 * (0.5 + 0.5 * @sin(t * 0.7)) + u * 12.5,
        };
    }
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_mem);
    const alloc = fba.allocator();

    var rng: u64 = 0xB0FF_2026_0001_51CE;
    var hasher = std.hash.XxHash64.init(0xB0FF_6464);

    const decimals = [_]u8{ 2, 3, 5, 2 };
    const thresholds = [_]f64{ 25.0, 1015.0, 37.78, 185.0 };
    const epsilons = [_]f64{ 0.01, 0.001, 0.00001, 0.01 };

    var total_raw_bytes: u64 = 0;
    var total_comp_bytes: u64 = 0;

    for (0..4) |c| {
        fillSensorColumn(c, &src_col, &rng);
        const enc = buff.compressColumn(alloc, &src_col, decimals[c]) catch return 0xDEAD2001;
        buff.decompressColumn(&enc, &dec_col) catch return 0xDEAD2002;

        // Verify bounded decimal precision error guarantee
        for (0..NUM_SAMPLES) |i| {
            const diff = @abs(src_col[i] - dec_col[i]);
            if (diff > epsilons[c]) return 0xDEAD2003;
            const bits: u64 = @bitCast(dec_col[i]);
            hasher.update(std.mem.asBytes(&bits));
        }

        // Verify BUFF predicate pushdown matches decoded scan
        const push_hits = buff.countGreaterThanPushdown(&enc, thresholds[c]);
        const scale: f64 = @floatFromInt(@as(u64, 1) << @intCast(enc.header.frac_bits));
        var exact_hits: u64 = 0;
        for (0..NUM_SAMPLES) |i| {
            const qf = @floor((thresholds[c] - enc.header.base_val) * scale);
            const q_val_f = @round((dec_col[i] - enc.header.base_val) * scale);
            if (q_val_f > qf) exact_hits += 1;
        }
        if (push_hits != exact_hits) return 0xDEAD2004;

        total_raw_bytes += NUM_SAMPLES * @sizeOf(f64);
        total_comp_bytes += enc.total_compressed_bytes;

        for (0..enc.header.byte_cols) |b| {
            hasher.update(enc.byte_col_slices[b]);
        }
        if (enc.tail_bits.len > 0) hasher.update(enc.tail_bits);
        hasher.update(std.mem.asBytes(&push_hits));
    }

    hasher.update(std.mem.asBytes(&total_raw_bytes));
    hasher.update(std.mem.asBytes(&total_comp_bytes));
    return hasher.final();
}
