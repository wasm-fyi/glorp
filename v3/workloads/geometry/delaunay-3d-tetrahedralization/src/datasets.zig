const std = @import("std");
const pred = @import("predicates.zig");
const Vec3 = pred.Vec3;

inline fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

inline fn randUniform(rng: *u64) f64 {
    const v = splitmix64(rng) >> 11;
    return @as(f64, @floatFromInt(v)) * (1.0 / 9007199254740992.0);
}

/// Dataset 1: Exact 3D cubic lattice (10x10x10 = 1000 points) + 120 interior jittered points.
/// Every 2x2x2 cube has 8 EXACTLY cospherical vertices, heavily stressing Shewchuk
/// exact expansion arithmetic and Edelsbrunner-Mucke SoS tie-breaking!
pub fn generateCosphericalLattice(alloc: std.mem.Allocator) ![]Vec3 {
    const g: usize = 10;
    const grid_n = g * g * g; // 1000 exact grid points
    const extra: usize = 120;
    const pts = try alloc.alloc(Vec3, grid_n + extra);

    var idx: usize = 0;
    for (0..g) |iz| {
        const z = -1.0 + 2.0 * @as(f64, @floatFromInt(iz)) / @as(f64, @floatFromInt(g - 1));
        for (0..g) |iy| {
            const y = -1.0 + 2.0 * @as(f64, @floatFromInt(iy)) / @as(f64, @floatFromInt(g - 1));
            for (0..g) |ix| {
                const x = -1.0 + 2.0 * @as(f64, @floatFromInt(ix)) / @as(f64, @floatFromInt(g - 1));
                pts[idx] = Vec3.init(x, y, z);
                idx += 1;
            }
        }
    }

    var rng: u64 = 0xDE1A_0001_CAFE_BEEF;
    for (0..extra) |_| {
        const x = -0.85 + 1.7 * randUniform(&rng);
        const y = -0.85 + 1.7 * randUniform(&rng);
        const z = -0.85 + 1.7 * randUniform(&rng);
        pts[idx] = Vec3.init(x, y, z);
        idx += 1;
    }
    return pts;
}

/// Dataset 2: Concentric Fibonacci-spiral spherical shells (3 shells + core = 1050 pts).
/// Nearly cospherical shells trigger adaptive insphere filters frequently!
pub fn generateConcentricShells(alloc: std.mem.Allocator) ![]Vec3 {
    const shells = [3]struct { count: usize, radius: f64 }{
        .{ .count = 380, .radius = 1.0 },
        .{ .count = 320, .radius = 0.65 },
        .{ .count = 240, .radius = 0.32 },
    };
    const core: usize = 110;
    const total = shells[0].count + shells[1].count + shells[2].count + core;
    const pts = try alloc.alloc(Vec3, total);

    const golden_angle = std.math.pi * (3.0 - @sqrt(5.0));
    var idx: usize = 0;
    for (shells) |sh| {
        const nf = @as(f64, @floatFromInt(sh.count));
        for (0..sh.count) |i| {
            const y = 1.0 - (2.0 * (@as(f64, @floatFromInt(i)) + 0.5)) / nf;
            const r_xy = @sqrt(@max(0.0, 1.0 - y * y));
            const theta = golden_angle * @as(f64, @floatFromInt(i));
            pts[idx] = Vec3.init(
                sh.radius * r_xy * @cos(theta),
                sh.radius * y,
                sh.radius * r_xy * @sin(theta),
            );
            idx += 1;
        }
    }

    var rng: u64 = 0xDE1A_0002_54E1_1100;
    for (0..core) |_| {
        const r = 0.25 * std.math.cbrt(randUniform(&rng));
        const u = 2.0 * randUniform(&rng) - 1.0;
        const phi = 2.0 * std.math.pi * randUniform(&rng);
        const s = @sqrt(@max(0.0, 1.0 - u * u));
        pts[idx] = Vec3.init(r * s * @cos(phi), r * s * @sin(phi), r * u);
        idx += 1;
    }
    return pts;
}

/// Dataset 3: Anisotropic twisted torus / filament cloud (880 points) with high aspect ratios.
pub fn generateAnisotropicFilament(alloc: std.mem.Allocator) ![]Vec3 {
    const n: usize = 880;
    const pts = try alloc.alloc(Vec3, n);
    var rng: u64 = 0xDE1A_0003_F11A_9E07;

    for (0..n) |i| {
        const t = 2.0 * std.math.pi * @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n));
        const major_r = 0.85 + 0.15 * @cos(3.0 * t);
        const minor_r = 0.24 * @sqrt(randUniform(&rng));
        const phi = 2.0 * std.math.pi * randUniform(&rng);
        const x = (major_r + minor_r * @cos(phi)) * @cos(t);
        const y = (major_r + minor_r * @cos(phi)) * @sin(t);
        const z = 0.28 * @sin(2.0 * t) + minor_r * @sin(phi) * 0.45;
        pts[i] = Vec3.init(x * 1.4, y * 0.85, z);
    }
    return pts;
}
