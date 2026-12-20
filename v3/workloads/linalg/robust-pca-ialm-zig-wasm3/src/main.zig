const std = @import("std");
const mat = @import("matrix.zig");
const ialm = @import("ialm.zig");

var heap_buf: [1024 * 1024]u8 = undefined;

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn randUniform(state: *u64) f64 {
    const bits = splitmix64(state) >> 11;
    return @as(f64, @floatFromInt(bits)) * (1.0 / 9007199254740992.0);
}

fn fnv1a64U64(h_in: u64, v: u64) u64 {
    var h = h_in;
    var x = v;
    for (0..8) |_| {
        h ^= (x & 0xff);
        h *%= 1099511628211;
        x >>= 8;
    }
    return h;
}

fn buildCorruptedLowRank(
    alloc: std.mem.Allocator,
    m: usize,
    n: usize,
    true_rank: usize,
    outlier_frac_pct: usize,
    rng: *u64,
) !struct { d: mat.Matrix, l_true: mat.Matrix, s_true: mat.Matrix } {
    var d = try mat.Matrix.init(alloc, m, n);
    var l_true = try mat.Matrix.init(alloc, m, n);
    var s_true = try mat.Matrix.init(alloc, m, n);

    const u_fac = try alloc.alloc(f64, m * true_rank);
    const v_fac = try alloc.alloc(f64, n * true_rank);
    for (u_fac) |*x| x.* = (randUniform(rng) - 0.5) * 3.0;
    for (v_fac) |*x| x.* = (randUniform(rng) - 0.5) * 3.0;

    for (0..m) |i| {
        for (0..n) |j| {
            var acc: f64 = 0.0;
            for (0..true_rank) |k| {
                acc += u_fac[i * true_rank + k] * v_fac[j * true_rank + k];
            }
            l_true.set(i, j, acc);
            var s_val: f64 = 0.0;
            if ((splitmix64(rng) % 100) < outlier_frac_pct) {
                const sign: f64 = if ((splitmix64(rng) & 1) == 0) 1.0 else -1.0;
                s_val = sign * (8.0 + randUniform(rng) * 8.0);
            }
            s_true.set(i, j, s_val);
            d.set(i, j, acc + s_val);
        }
    }
    return .{ .d = d, .l_true = l_true, .s_true = s_true };
}

fn verifyGolden(solver: *ialm.RpcaSolver, alloc: std.mem.Allocator) !u64 {
    var rng: u64 = 0x517cc1b727220a95;
    const prob = try buildCorruptedLowRank(alloc, 20, 20, 2, 8, &rng);
    const res = solver.solve(prob.d, 0.0, 1e-6, 120);
    if (res.rel_err > 1e-4) @trap();
    if (res.rank_l != 2) @trap();

    // Verify L recovery accuracy against ground-truth L_true
    var diff_sq: f64 = 0.0;
    var true_sq: f64 = 0.0;
    for (0..20 * 20) |idx| {
        const dl = solver.l.data[idx] - prob.l_true.data[idx];
        diff_sq += dl * dl;
        true_sq += prob.l_true.data[idx] * prob.l_true.data[idx];
    }
    const l_rel = @sqrt(diff_sq / true_sq);
    if (l_rel > 1e-3) @trap();

    var h: u64 = 14695981039346656037;
    h = fnv1a64U64(h, res.rank_l);
    h = fnv1a64U64(h, res.nnz_s);
    h = fnv1a64U64(h, @as(u64, @intFromFloat(@round(res.nuclear_norm_l * 1024.0))));
    return h;
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();

    var solver = ialm.RpcaSolver.init(alloc, 28, 24) catch @trap();
    var h = verifyGolden(&solver, alloc) catch @trap();

    const Case = struct { m: usize, n: usize, r: usize, out_pct: usize, iters: usize };
    const cases = [_]Case{
        .{ .m = 20, .n = 18, .r = 2, .out_pct = 8, .iters = 60 },
        .{ .m = 24, .n = 20, .r = 3, .out_pct = 8, .iters = 60 },
        .{ .m = 28, .n = 24, .r = 3, .out_pct = 6, .iters = 60 },
        .{ .m = 18, .n = 24, .r = 2, .out_pct = 8, .iters = 60 },
    };

    var rng: u64 = 0x9e3779b97f4a7c15;
    for (cases) |c| {
        const prob = buildCorruptedLowRank(alloc, c.m, c.n, c.r, c.out_pct, &rng) catch @trap();
        const res = solver.solve(prob.d, 0.0, 1e-6, c.iters);
        if (res.rel_err > 1e-3) @trap();

        h = fnv1a64U64(h, res.iters);
        h = fnv1a64U64(h, res.rank_l);
        h = fnv1a64U64(h, res.nnz_s);
        h = fnv1a64U64(h, @as(u64, @intFromFloat(@round(res.nuclear_norm_l * 256.0))));
        h = fnv1a64U64(h, @as(u64, @intFromFloat(@round(res.l1_norm_s * 256.0))));

        const len = c.m * c.n;
        var idx: usize = 0;
        while (idx < len) : (idx += 7) {
            const ql: i64 = @intFromFloat(@round(solver.l.data[idx] * 512.0));
            const qs: i64 = @intFromFloat(@round(solver.s.data[idx] * 512.0));
            h = fnv1a64U64(h, @bitCast(ql));
            h = fnv1a64U64(h, @bitCast(qs));
        }
    }

    return h;
}
