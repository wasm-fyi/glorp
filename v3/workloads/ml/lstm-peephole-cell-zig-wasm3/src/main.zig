const std = @import("std");
const gates = @import("gates.zig");
const lstm = @import("lstm.zig");

const D_IN: usize = 64;
const D_HID: usize = 96;
const SEQ_LEN: usize = 48;
const N_CLASSES: usize = 16;

var arena_buf: [1024 * 1024]u8 align(16) = undefined;

fn hashF32Slice(hasher: *std.hash.Wyhash, vals: []const f32, scale: f32) void {
    var i: usize = 0;
    while (i + 4 <= vals.len) : (i += 4) {
        const v: gates.Vec4 = vals[i..][0..4].*;
        const q = gates.quantizeQuad(v, scale);
        hasher.update(std.mem.asBytes(&q));
    }
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    var rng = std.Random.SplitMix64.init(0x4C53544D_50454550);
    const cell1 = lstm.PeepholeLstmCell.init(alloc, D_IN, D_HID, &rng) catch return 0xDEAD0001;
    const cell2 = lstm.PeepholeLstmCell.init(alloc, D_HID, D_HID, &rng) catch return 0xDEAD0002;

    const head_w = alloc.alloc(f32, N_CLASSES * D_HID) catch return 0xDEAD0003;
    const head_b = alloc.alloc(f32, N_CLASSES) catch return 0xDEAD0004;
    for (head_w) |*w| {
        const u = @as(f32, @floatFromInt(rng.next() >> 40)) * (1.0 / 16777216.0);
        w.* = (u * 2.0 - 1.0) / @sqrt(@as(f32, @floatFromInt(D_HID)));
    }
    for (head_b) |*b| b.* = 0.0;

    var h1: [D_HID]f32 align(16) = @splat(0.0);
    var c1: [D_HID]f32 align(16) = @splat(0.0);
    var h2: [D_HID]f32 align(16) = @splat(0.0);
    var c2: [D_HID]f32 align(16) = @splat(0.0);
    var pre: [4 * D_HID]f32 align(16) = @splat(0.0);
    var x_in: [D_IN]f32 align(16) = @splat(0.0);
    var logits: [N_CLASSES]f32 align(16) = @splat(0.0);
    var probs: [N_CLASSES]f32 align(16) = @splat(0.0);

    var hasher = std.hash.Wyhash.init(0x9E3779B97F4A7C15);

    for (0..SEQ_LEN) |t| {
        const tf = @as(f32, @floatFromInt(t));
        for (0..D_IN) |j| {
            const jf = @as(f32, @floatFromInt(j));
            x_in[j] = 0.65 * @sin(tf * 0.23 + jf * 0.17) + 0.35 * @cos(tf * 0.11 - jf * 0.29);
        }

        cell1.step(&x_in, &h1, &c1, &pre);
        cell2.step(&h1, &h2, &c2, &pre);

        // Residual projection head + numerically stable softmax
        var max_l: f32 = -1e30;
        for (0..N_CLASSES) |cls| {
            const row = head_w[cls * D_HID .. (cls + 1) * D_HID];
            const l = gates.dotF32x4(row, &h2) + head_b[cls];
            logits[cls] = l;
            if (l > max_l) max_l = l;
        }
        var sum_exp: f32 = 0.0;
        for (0..N_CLASSES) |cls| {
            const e = @exp(logits[cls] - max_l);
            probs[cls] = e;
            sum_exp += e;
        }
        const inv_sum = 1.0 / sum_exp;
        for (0..N_CLASSES) |cls| {
            probs[cls] *= inv_sum;
        }

        if ((t & 7) == 7 or t == SEQ_LEN - 1) {
            hashF32Slice(&hasher, &probs, 100000.0);
        }
    }

    hashF32Slice(&hasher, &h1, 100000.0);
    hashF32Slice(&hasher, &c1, 100000.0);
    hashF32Slice(&hasher, &h2, 100000.0);
    hashF32Slice(&hasher, &c2, 100000.0);

    return hasher.final();
}
