const std = @import("std");
const blas = @import("simd_blas.zig");
const hals = @import("nmf_hals.zig");
const kl = @import("nmf_kl.zig");

var g_heap_buf: [2 * 1024 * 1024]u8 = undefined;

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9E3779B97F4A7C15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) *% 0x94D049BB133111EB;
    return z ^ (z >> 31);
}

fn randUniform(state: *u64) f64 {
    const u = splitmix64(state) >> 11;
    return @as(f64, @floatFromInt(u)) * (1.0 / 9007199254740992.0);
}

inline fn mix64(h: u64, v: u64) u64 {
    var x = (h ^ v) *% 0x9E3779B97F4A7C15;
    x = (x ^ (x >> 30)) *% 0xBF58476D1CE4E5B9;
    return x ^ (x >> 31);
}

inline fn quantHash(h: u64, val: f64, scale: f64) u64 {
    const clean: f64 = if (val == 0.0) 0.0 else val;
    const clamped = std.math.clamp(clean * scale, -9.0e15, 9.0e15);
    const q: i64 = @intFromFloat(@round(clamped));
    return mix64(h, @bitCast(q));
}

fn generateNonNegProblem(
    allocator: std.mem.Allocator,
    m: usize,
    n: usize,
    true_r: usize,
    noise_amp: f64,
    seed: u64,
) !struct { v: []f64, v_t: []f64, w_init: []f64, h_init: []f64 } {
    var rng = seed;
    const w_true = try allocator.alloc(f64, true_r * m);
    const h_true = try allocator.alloc(f64, true_r * n);
    for (w_true) |*x| {
        const u = randUniform(&rng);
        x.* = if (u > 0.35) (u - 0.35) * 2.5 else 0.02 * u;
    }
    for (h_true) |*x| {
        const u = randUniform(&rng);
        x.* = if (u > 0.30) (u - 0.30) * 2.2 else 0.02 * u;
    }

    const v = try allocator.alloc(f64, m * n);
    const v_t = try allocator.alloc(f64, n * m);
    for (0..m) |i| {
        for (0..n) |j| {
            var s: f64 = 0.0;
            for (0..true_r) |k| {
                s += w_true[k * m + i] * h_true[k * n + j];
            }
            s += noise_amp * randUniform(&rng);
            v[i * n + j] = s;
            v_t[j * m + i] = s;
        }
    }

    const w_init = try allocator.alloc(f64, true_r * m);
    const h_init = try allocator.alloc(f64, true_r * n);
    for (w_init) |*x| x.* = 0.2 + randUniform(&rng);
    for (h_init) |*x| x.* = 0.2 + randUniform(&rng);

    return .{ .v = v, .v_t = v_t, .w_init = w_init, .h_init = h_init };
}

fn checkNonNegative(arr: []const f64) bool {
    for (arr) |x| {
        if (x < 0.0 or std.math.isNan(x)) return false;
    }
    return true;
}

fn runWorkload(allocator: std.mem.Allocator) !u64 {
    var acc: u64 = 14695981039346656037;

    // 1. 96x64 rank-6 noiseless non-negative factorization via HALS
    {
        const prob = try generateNonNegProblem(allocator, 96, 64, 6, 0.0, 0x4E4D465F30310001);
        const st = try hals.runHals(allocator, prob.v, prob.v_t, prob.w_init, prob.h_init, 96, 64, 6, 45);
        if (!checkNonNegative(prob.w_init) or !checkNonNegative(prob.h_init)) return 0xDEAD0101;
        if (st.final_err >= st.init_err * 0.15 or st.rel_err > 0.05) return 0xDEAD0102;
        acc = mix64(acc, st.iters);
        acc = quantHash(acc, st.init_err, 1e6);
        acc = quantHash(acc, st.final_err, 1e7);
        acc = quantHash(acc, st.rel_err, 1e8);
        acc = quantHash(acc, st.factor_sum, 1e6);
    }

    // 2. 80x72 rank-5 count matrix factorization via Lee-Seung KL divergence updates
    {
        const prob = try generateNonNegProblem(allocator, 80, 72, 5, 0.02, 0x4E4D465F30320002);
        const st = try kl.runKlUpdates(allocator, prob.v, prob.w_init, prob.h_init, 80, 72, 5, 45);
        if (!checkNonNegative(prob.w_init) or !checkNonNegative(prob.h_init)) return 0xDEAD0201;
        if (st.final_kl >= st.init_kl * 0.25 or st.mass_diff > 1e-6) return 0xDEAD0202;
        acc = quantHash(acc, st.init_kl, 1e5);
        acc = quantHash(acc, st.final_kl, 1e6);
        acc = quantHash(acc, st.mass_diff, 1e10);
        acc = quantHash(acc, st.rel_frob, 1e8);
    }

    // 3. 72x84 rank-7 noisy NMF via HALS
    {
        const prob = try generateNonNegProblem(allocator, 72, 84, 7, 0.03, 0x4E4D465F30330003);
        const st = try hals.runHals(allocator, prob.v, prob.v_t, prob.w_init, prob.h_init, 72, 84, 7, 40);
        if (!checkNonNegative(prob.w_init) or !checkNonNegative(prob.h_init)) return 0xDEAD0301;
        if (st.final_err >= st.init_err * 0.20 or st.rel_err > 0.06) return 0xDEAD0302;
        acc = quantHash(acc, st.final_err, 1e7);
        acc = quantHash(acc, st.rel_err, 1e8);
        acc = quantHash(acc, st.factor_sum, 1e6);
    }

    return acc;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap_buf);
    return runWorkload(fba.allocator()) catch 0xDEAD_FFFF_FFFF_FFFF;
}
