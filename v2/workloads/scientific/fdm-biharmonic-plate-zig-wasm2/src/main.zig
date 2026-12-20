const std = @import("std");
const stencil = @import("stencil.zig");
const pcg = @import("pcg.zig");

var g_heap_buf: [512 * 1024]u8 = undefined;

fn hashF64(h: *std.hash.XxHash64, x: f64) void {
    const scaled = x * 1e9;
    const offset: f64 = if (scaled >= 0.0) 0.5 else -0.5;
    const q: i64 = @intFromFloat(scaled + offset);
    var buf: [8]u8 = undefined;
    std.mem.writeInt(i64, &buf, q, .little);
    h.update(&buf);
}

fn hashUsize(h: *std.hash.XxHash64, v: usize) void {
    var buf: [8]u8 = undefined;
    std.mem.writeInt(u64, &buf, @intCast(v), .little);
    h.update(&buf);
}

fn solveMmsCase(alloc: std.mem.Allocator, n: usize) !f64 {
    const spec = stencil.GridSpec{
        .nx = n,
        .ny = n,
        .lx = 1.0,
        .ly = 1.0,
        .flexural_d = 1.0,
        .poisson_nu = 0.3,
    };
    const total = spec.totalNodes();
    const q = try alloc.alloc(f64, total);
    defer alloc.free(q);
    const w = try alloc.alloc(f64, total);
    defer alloc.free(w);

    const hx = spec.hx();
    const hy = spec.hy();
    const two_pi = 2.0 * std.math.pi;
    const pi4 = std.math.pi * std.math.pi * std.math.pi * std.math.pi;

    for (0..n) |j| {
        const y = @as(f64, @floatFromInt(j + 1)) * hy;
        const cy = @cos(two_pi * y);
        for (0..n) |i| {
            const x = @as(f64, @floatFromInt(i + 1)) * hx;
            const cx = @cos(two_pi * x);
            q[j * n + i] = 4.0 * pi4 * (-cx - cy + 4.0 * cx * cy);
        }
    }

    const stats = try pcg.solveBiharmonicPcg(alloc, spec, q, w, 1e-11, 2000);
    if (stats.rel_res > 1e-10) return error.DidNotConverge;

    var max_err: f64 = 0.0;
    for (0..n) |j| {
        const y = @as(f64, @floatFromInt(j + 1)) * hy;
        const sy = @sin(std.math.pi * y);
        for (0..n) |i| {
            const x = @as(f64, @floatFromInt(i + 1)) * hx;
            const sx = @sin(std.math.pi * x);
            const w_ex = sx * sx * sy * sy;
            max_err = @max(max_err, @abs(w[j * n + i] - w_ex));
        }
    }
    return max_err;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap_buf);
    const alloc = fba.allocator();
    var hasher = std.hash.XxHash64.init(0x2026_1218_beef_4321);

    // 1. Method of Manufactured Solutions: O(h^2) grid convergence verification
    const err_15 = solveMmsCase(alloc, 15) catch return 0xDEAD_0001;
    const err_31 = solveMmsCase(alloc, 31) catch return 0xDEAD_0002;
    const ratio = err_15 / err_31;
    // Second-order stencil: halving h reduces error by ~4x (allow [3.5, 4.5])
    if (ratio < 3.5 or ratio > 4.5 or err_31 > 0.01) return 0xDEAD_0003;
    hashF64(&hasher, err_15);
    hashF64(&hasher, err_31);

    // 2. Clamped rectangular steel/aluminum plate (Lx=1.6, Ly=1.0) under 3 physical load regimes
    fba.reset();
    const spec = stencil.GridSpec{
        .nx = 39,
        .ny = 25,
        .lx = 1.6,
        .ly = 1.0,
        .flexural_d = 12.5,
        .poisson_nu = 0.3,
    };
    const total = spec.totalNodes();
    const q = alloc.alloc(f64, total) catch return 0xDEAD_0004;
    const w = alloc.alloc(f64, total) catch return 0xDEAD_0005;
    const hx = spec.hx();
    const hy = spec.hy();

    // Case A: Uniform hydrostatic pressure q = 100.0
    @memset(q, 100.0);
    const st_unif = pcg.solveBiharmonicPcg(alloc, spec, q, w, 1e-10, 2500) catch return 0xDEAD_0006;
    if (st_unif.rel_res > 1e-9) return 0xDEAD_0007;
    const m_unif = stencil.computePlateMetrics(spec, w, q);
    // Timoshenko clamped plate formula for b/a = 1.6: w_max ~ 0.00230 * q * a^4 / D
    const timo_est = 0.00230 * 100.0 / spec.flexural_d;
    if (@abs(m_unif.max_w - timo_est) / timo_est > 0.06) return 0xDEAD_0008;

    hashUsize(&hasher, st_unif.iters);
    hashF64(&hasher, m_unif.max_w);
    hashF64(&hasher, m_unif.strain_energy);
    hashF64(&hasher, m_unif.max_mxx);
    hashF64(&hasher, m_unif.max_myy);

    // Case B: Concentrated off-center Gaussian patch load
    for (0..spec.ny) |j| {
        const y = @as(f64, @floatFromInt(j + 1)) * hy;
        for (0..spec.nx) |i| {
            const x = @as(f64, @floatFromInt(i + 1)) * hx;
            const dx = x - 0.58;
            const dy = y - 0.42;
            q[j * spec.nx + i] = 450.0 * @exp(-22.0 * (dx * dx + dy * dy));
        }
    }
    const st_gauss = pcg.solveBiharmonicPcg(alloc, spec, q, w, 1e-10, 2500) catch return 0xDEAD_0009;
    if (st_gauss.rel_res > 1e-9) return 0xDEAD_0010;
    const m_gauss = stencil.computePlateMetrics(spec, w, q);
    hashUsize(&hasher, st_gauss.iters);
    hashF64(&hasher, m_gauss.max_w);
    hashF64(&hasher, m_gauss.strain_energy);

    // Case C: Bimodal antisymmetric harmonic pressure
    for (0..spec.ny) |j| {
        const y = @as(f64, @floatFromInt(j + 1)) * hy;
        for (0..spec.nx) |i| {
            const x = @as(f64, @floatFromInt(i + 1)) * hx;
            q[j * spec.nx + i] = 180.0 * @sin(2.0 * std.math.pi * x / spec.lx) * @sin(std.math.pi * y / spec.ly) +
                95.0 * @sin(std.math.pi * x / spec.lx) * @sin(2.0 * std.math.pi * y / spec.ly);
        }
    }
    const st_harm = pcg.solveBiharmonicPcg(alloc, spec, q, w, 1e-10, 2500) catch return 0xDEAD_0011;
    if (st_harm.rel_res > 1e-9) return 0xDEAD_0012;
    const m_harm = stencil.computePlateMetrics(spec, w, q);
    hashUsize(&hasher, st_harm.iters);
    hashF64(&hasher, m_harm.max_w);
    hashF64(&hasher, m_harm.max_mxx);

    var idx: usize = 0;
    while (idx < total) : (idx += 9) {
        hashF64(&hasher, w[idx]);
    }

    return hasher.final();
}
