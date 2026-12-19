const std = @import("std");
const network = @import("network.zig");
const SocialNetwork = network.SocialNetwork;
const MAX_N = network.MAX_N;

const Vec4f = @Vector(4, f32);

pub const CentralitySummary = struct {
    lambda1: f32,
    eig_iters: u32,
    katz_iters: u32,
    bon_pos_iters: u32,
    bon_neg_iters: u32,
    vector_hash: u64,
};

fn simdDot(a: []const f32, b: []const f32, n: usize) f32 {
    var acc: Vec4f = @splat(0.0);
    var i: usize = 0;
    while (i + 4 <= n) : (i += 4) {
        const va: Vec4f = a[i..][0..4].*;
        const vb: Vec4f = b[i..][0..4].*;
        acc += va * vb;
    }
    var sum = @reduce(.Add, acc);
    while (i < n) : (i += 1) {
        sum += a[i] * b[i];
    }
    return sum;
}

fn simdScale(dst: []f32, src: []const f32, s: f32, n: usize) void {
    const vs: Vec4f = @splat(s);
    var i: usize = 0;
    while (i + 4 <= n) : (i += 4) {
        const vx: Vec4f = src[i..][0..4].*;
        dst[i..][0..4].* = vx * vs;
    }
    while (i < n) : (i += 1) {
        dst[i] = src[i] * s;
    }
}

fn simdMaxAbsDiff(a: []const f32, b: []const f32, n: usize) f32 {
    var vmax: Vec4f = @splat(0.0);
    var i: usize = 0;
    while (i + 4 <= n) : (i += 4) {
        const va: Vec4f = a[i..][0..4].*;
        const vb: Vec4f = b[i..][0..4].*;
        const diff = @abs(va - vb);
        vmax = @max(vmax, diff);
    }
    var m = @reduce(.Max, vmax);
    while (i < n) : (i += 1) {
        const d = @abs(a[i] - b[i]);
        if (d > m) m = d;
    }
    return m;
}

const RankedNode = struct {
    node: u32,
    score: f32,
};

fn cmpRankedDesc(_: void, a: RankedNode, b: RankedNode) bool {
    if (a.score != b.score) return a.score > b.score;
    return a.node < b.node;
}

fn quantizeAndHash(h: u64, vec: []const f32, n: usize) u64 {
    var ranked: [MAX_N]RankedNode = undefined;
    for (0..n) |i| {
        ranked[i] = .{ .node = @intCast(i), .score = vec[i] };
    }
    std.sort.pdq(RankedNode, ranked[0..n], {}, cmpRankedDesc);

    var buf: [64]u8 = undefined;
    var hasher = std.hash.Wyhash.init(h);
    const top_k = @min(n, 10);
    for (0..top_k) |i| {
        std.mem.writeInt(u32, buf[0..4], ranked[i].node, .little);
        const q: i32 = @intFromFloat(@round(ranked[i].score * 10000.0));
        std.mem.writeInt(i32, buf[4..8], q, .little);
        hasher.update(buf[0..8]);
    }
    for (0..n) |i| {
        const q: i32 = @intFromFloat(@round(vec[i] * 10000.0));
        std.mem.writeInt(i32, buf[0..4], q, .little);
        hasher.update(buf[0..4]);
    }
    return hasher.final();
}

pub fn analyzeNetwork(net: *const SocialNetwork) CentralitySummary {
    const n = net.n;
    const inv_sqrt_n: f32 = 1.0 / @sqrt(@as(f32, @floatFromInt(n)));

    var x: [MAX_N]f32 align(16) = @splat(0.0);
    var y: [MAX_N]f32 align(16) = @splat(0.0);
    var next_x: [MAX_N]f32 align(16) = @splat(0.0);

    // 1. Principal Eigenvector Centrality (Power Iteration)
    for (0..n) |i| x[i] = inv_sqrt_n;
    var eig_iters: u32 = 0;
    var lambda1: f32 = 1.0;

    for (0..500) |it| {
        eig_iters = @intCast(it + 1);
        net.spmv(x[0..n], y[0..n]);
        const norm2 = simdDot(y[0..n], y[0..n], n);
        const norm = @sqrt(norm2);
        if (norm == 0.0) break;
        simdScale(next_x[0..n], y[0..n], 1.0 / norm, n);
        lambda1 = simdDot(x[0..n], y[0..n], n) / simdDot(x[0..n], x[0..n], n);
        const diff = simdMaxAbsDiff(next_x[0..n], x[0..n], n);
        @memcpy(x[0..n], next_x[0..n]);
        if (diff < 1e-6) break;
    }

    var h = quantizeAndHash(0x9E3779B97F4A7C15, x[0..n], n);
    const lq: i32 = @intFromFloat(@round(lambda1 * 10000.0));
    h ^= @as(u64, @as(u32, @bitCast(lq)));

    // 2. Katz Centrality: x = alpha * A * x + beta * 1, alpha = 0.80 / lambda1
    const alpha: f32 = 0.80 / @max(lambda1, 1.0);
    const beta: f32 = 1.0;
    for (0..n) |i| x[i] = 1.0;
    var katz_iters: u32 = 0;

    for (0..400) |it| {
        katz_iters = @intCast(it + 1);
        net.spmv(x[0..n], y[0..n]);
        const va: Vec4f = @splat(alpha);
        const vb: Vec4f = @splat(beta);
        var i: usize = 0;
        while (i + 4 <= n) : (i += 4) {
            const vy: Vec4f = y[i..][0..4].*;
            next_x[i..][0..4].* = vy * va + vb;
        }
        while (i < n) : (i += 1) {
            next_x[i] = alpha * y[i] + beta;
        }
        const diff = simdMaxAbsDiff(next_x[0..n], x[0..n], n);
        @memcpy(x[0..n], next_x[0..n]);
        if (diff < 1e-6) break;
    }
    h = quantizeAndHash(h, x[0..n], n);

    // 3. Bonacich Power Centrality (cooperative +beta and competitive -beta)
    const bon_alpha: f32 = 1.0;
    const bon_betas = [2]f32{ 0.55 / @max(lambda1, 1.0), -0.55 / @max(lambda1, 1.0) };
    var bon_iters = [2]u32{ 0, 0 };

    for (0..2) |mode| {
        const bval = bon_betas[mode];
        for (0..n) |i| x[i] = 0.0;
        for (0..400) |it| {
            bon_iters[mode] = @intCast(it + 1);
            // tmp = bon_alpha * 1 + bval * x
            const valpha: Vec4f = @splat(bon_alpha);
            const vbeta: Vec4f = @splat(bval);
            var i: usize = 0;
            while (i + 4 <= n) : (i += 4) {
                const vx: Vec4f = x[i..][0..4].*;
                y[i..][0..4].* = valpha + vbeta * vx;
            }
            while (i < n) : (i += 1) {
                y[i] = bon_alpha + bval * x[i];
            }
            net.spmv(y[0..n], next_x[0..n]);
            const diff = simdMaxAbsDiff(next_x[0..n], x[0..n], n);
            @memcpy(x[0..n], next_x[0..n]);
            if (diff < 1e-6) break;
        }
        h = quantizeAndHash(h, x[0..n], n);
    }

    return .{
        .lambda1 = lambda1,
        .eig_iters = eig_iters,
        .katz_iters = katz_iters,
        .bon_pos_iters = bon_iters[0],
        .bon_neg_iters = bon_iters[1],
        .vector_hash = h,
    };
}
