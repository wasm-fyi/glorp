const std = @import("std");
const cr = @import("cyclic_reduction.zig");

var arena_buf: [2 * 1024 * 1024]u8 align(16) = undefined;

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn randUnit(state: *u64) f64 {
    const bits = splitmix64(state) >> 11;
    return @as(f64, @floatFromInt(bits)) * (1.0 / @as(f64, @floatFromInt(@as(u64, 1) << 53)));
}

fn buildSystem(
    a: []f64,
    b: []f64,
    c: []f64,
    d: []f64,
    kind: usize,
    seed: u64,
) void {
    const n = b.len;
    var rng = seed;
    for (0..n) |i| {
        const t = @as(f64, @floatFromInt(i + 1)) / @as(f64, @floatFromInt(n + 1));
        switch (kind) {
            0 => {
                // 1D Poisson + Helmholtz reaction: (-u'' + k^2 u = f)
                a[i] = if (i == 0) 0.0 else -1.0;
                c[i] = if (i + 1 == n) 0.0 else -1.0;
                b[i] = 2.04 + 0.05 * @sin(6.283185307179586 * t);
                d[i] = @sin(3.141592653589793 * 3.0 * t) + 0.25 * (randUnit(&rng) - 0.5);
            },
            1 => {
                // Natural cubic spline tridiagonal system
                const h_prev = 0.8 + 0.4 * @sin(5.0 * t);
                const h_next = 0.8 + 0.4 * @sin(5.0 * (t + 0.02));
                a[i] = if (i == 0) 0.0 else h_prev;
                c[i] = if (i + 1 == n) 0.0 else h_next;
                b[i] = 2.0 * (h_prev + h_next);
                d[i] = 6.0 * (@cos(7.0 * t) - 0.5 * @sin(11.0 * t));
            },
            2 => {
                // Convection-diffusion upwind diagonally dominant tridiagonal
                const peclet = 0.35 + 0.25 * t;
                a[i] = if (i == 0) 0.0 else -(1.0 + peclet);
                c[i] = if (i + 1 == n) 0.0 else -(1.0 - 0.5 * peclet);
                b[i] = 2.4 + 0.7 * peclet + 0.1 * randUnit(&rng);
                d[i] = @exp(-2.0 * (t - 0.5) * (t - 0.5)) * @cos(4.0 * t);
            },
            else => {
                // Implicit Crank-Nicolson heat-equation time step
                const r = 1.2 + 0.3 * @cos(8.0 * t);
                a[i] = if (i == 0) 0.0 else -0.5 * r;
                c[i] = if (i + 1 == n) 0.0 else -0.5 * r;
                b[i] = 1.0 + r + 0.02 * t;
                d[i] = (1.0 - 0.5 * r) * @sin(9.0 * t) + 0.4 * (randUnit(&rng) - 0.5);
            },
        }
    }
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    const level_list = [_]u5{ 6, 7, 8, 9, 10 };
    const max_n: usize = (@as(usize, 1) << 10) - 1;

    var ws = cr.CrWorkspace.init(alloc, max_n) catch unreachable;
    const a = alloc.alloc(f64, max_n) catch unreachable;
    const b = alloc.alloc(f64, max_n) catch unreachable;
    const c = alloc.alloc(f64, max_n) catch unreachable;
    const d = alloc.alloc(f64, max_n) catch unreachable;

    var acc: u64 = 0x243f6a8885a308d3;

    for (level_list, 0..) |levels, idx| {
        const n: usize = (@as(usize, 1) << levels) - 1;
        for (0..4) |kind| {
            const seed: u64 = 0x9e3779b97f4a7c15 ^ (@as(u64, idx) << 16) ^ @as(u64, kind);
            buildSystem(a[0..n], b[0..n], c[0..n], d[0..n], kind, seed);

            const x = cr.solveCyclicReduction(&ws, a[0..n], b[0..n], c[0..n], d[0..n], levels);
            const rel_res = cr.maxRelResidual(a[0..n], b[0..n], c[0..n], d[0..n], x);

            var hasher = std.hash.XxHash64.init(acc);
            for (x) |val| {
                const q: i64 = @intFromFloat(@round(val * 1e7));
                hasher.update(std.mem.asBytes(&q));
            }
            const q_res: i64 = @intFromFloat(@round(rel_res * 1e9));
            hasher.update(std.mem.asBytes(&q_res));
            acc = hasher.final() ^ std.math.rotl(u64, acc, 11);
        }
    }

    return acc;
}
