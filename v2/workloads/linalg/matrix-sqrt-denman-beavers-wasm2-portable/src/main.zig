const std = @import("std");
const db = @import("denman_beavers.zig");
const XxHash64 = std.hash.XxHash64;

// 4 MiB memory64-addressed arena reset on every benchmark() call
var g_arena_buf: [4 * 1024 * 1024]u8 align(16) = undefined;

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn mix64(h: u64, x: u64) u64 {
    var z = h ^ x;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn quantizeF64(v: f64, scale: f64) u64 {
    const s = v * scale;
    const q: i64 = if (s >= 0.0) @intFromFloat(s + 0.5) else @intFromFloat(s - 0.5);
    return @bitCast(q);
}

/// Generates a wide-spectrum SPD matrix A = B^T * B + diag_boost
fn buildSpdWideSpectrum(alloc: std.mem.Allocator, n: usize, seed: u64) ![]f64 {
    var rng = seed;
    const a = try alloc.alloc(f64, n * n);
    const b = try alloc.alloc(f64, n * n);
    defer alloc.free(b);

    for (0..(n * n)) |i| {
        const u = @as(f64, @floatFromInt(splitmix64(&rng) & 0xFFFF)) / 65535.0 - 0.5;
        b[i] = u * 0.45;
    }
    for (0..n) |i| {
        for (i..n) |j| {
            var s: f64 = 0.0;
            for (0..n) |t| {
                s += b[t * n + i] * b[t * n + j];
            }
            if (i == j) {
                // Eigenvalue spread from ~0.15 up to ~60
                const fi = @as(f64, @floatFromInt(i));
                s += 0.15 + 0.055 * fi * fi;
            }
            a[i * n + j] = s;
            a[j * n + i] = s;
        }
    }
    return a;
}

/// Generates a nonsymmetric right-half-plane convection-diffusion matrix with complex eigenvalues
fn buildNonsymConvDiff(alloc: std.mem.Allocator, n: usize, seed: u64) ![]f64 {
    var rng = seed;
    const a = try alloc.alloc(f64, n * n);
    @memset(a, 0.0);

    for (0..n) |i| {
        const fi = @as(f64, @floatFromInt(i + 1));
        a[i * n + i] = 4.2 + 0.18 * fi;
        if (i + 1 < n) {
            a[i * n + (i + 1)] = -1.65;
            a[(i + 1) * n + i] = -0.55;
        }
        if (i + 2 < n) {
            a[i * n + (i + 2)] = 0.35;
            a[(i + 2) * n + i] = -0.45;
        }
        // Skew perturbation keeping Re(lambda) > 0
        if (i + 3 < n) {
            for ((i + 3)..n) |j| {
                const u = @as(f64, @floatFromInt(splitmix64(&rng) & 0xFFFF)) / 65535.0 - 0.5;
                a[i * n + j] = 0.04 * u;
                a[j * n + i] = -0.04 * u;
            }
        }
    }
    return a;
}

fn hashDbResult(h_in: u64, res: db.DbResult, n: usize, seed: u64) u64 {
    if (!(res.rel_sqrt_err < 1e-10) or !(res.rel_inv_err < 1e-10)) {
        @trap();
    }
    var hasher = XxHash64.init(seed);
    var buf: [8]u8 = undefined;
    for (0..(n * n)) |i| {
        const qy = quantizeF64(res.y_sqrt[i], 1e7);
        std.mem.writeInt(u64, &buf, qy, .little);
        hasher.update(&buf);
        const qz = quantizeF64(res.z_inv_sqrt[i], 1e7);
        std.mem.writeInt(u64, &buf, qz, .little);
        hasher.update(&buf);
    }
    var h = mix64(h_in, hasher.final());
    h = mix64(h, @as(u64, res.iters));
    h = mix64(h, quantizeF64(res.rel_sqrt_err, 1e13));
    return h;
}

export fn benchmark() callconv(.c) u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();

    var h: u64 = 0xCBF29CE484222325;

    // Case 1: 32x32 wide-spectrum SPD matrix (cond > 300)
    const a1 = buildSpdWideSpectrum(alloc, 32, 0x1122334455667788) catch @trap();
    const r1 = db.solveDenmanBeavers(alloc, a1, 32, 32, 1e-12) catch @trap();
    h = hashDbResult(h, r1, 32, 0xA101);

    // Case 2: 28x28 nonsymmetric convection-diffusion matrix with complex eigenvalues
    const a2 = buildNonsymConvDiff(alloc, 28, 0x99AABBCCDDEEFF00) catch @trap();
    const r2 = db.solveDenmanBeavers(alloc, a2, 28, 32, 1e-12) catch @trap();
    h = hashDbResult(h, r2, 28, 0xB202);

    // Case 3: 40x40 wide-spectrum SPD matrix
    const a3 = buildSpdWideSpectrum(alloc, 40, 0xCAFEBABE12345678) catch @trap();
    const r3 = db.solveDenmanBeavers(alloc, a3, 40, 32, 1e-12) catch @trap();
    h = hashDbResult(h, r3, 40, 0xC303);

    return h;
}
