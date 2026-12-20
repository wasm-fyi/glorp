const std = @import("std");

pub const HalfSpace2D = struct {
    a: f64,
    b: f64,
    rhs: f64,
};

pub const HalfSpace3D = struct {
    a: f64,
    b: f64,
    c: f64,
    rhs: f64,
};

pub const LP2DResult = struct {
    feasible: bool,
    x: f64,
    y: f64,
    obj: f64,
    projections: u32,
};

pub const LP3DResult = struct {
    feasible: bool,
    x: f64,
    y: f64,
    z: f64,
    obj: f64,
    projections_3d: u32,
    projections_2d: u32,
};

const EPS: f64 = 1e-9;

/// Maximize `c * t` subject to `a[i] * t <= b[i]` and `lo_init <= t <= hi_init`.
pub fn solveLP1D(a: []const f64, b: []const f64, c: f64, lo_init: f64, hi_init: f64) ?f64 {
    var lo = lo_init;
    var hi = hi_init;
    for (a, b) |ai, bi| {
        if (ai > 1e-12) {
            const u = bi / ai;
            if (u < hi) hi = u;
        } else if (ai < -1e-12) {
            const l = bi / ai;
            if (l > lo) lo = l;
        } else {
            if (bi < -EPS) return null;
        }
        if (lo > hi + EPS) return null;
    }
    if (lo > hi) {
        return 0.5 * (lo + hi);
    }
    return if (c >= 0.0) hi else lo;
}

fn shuffleSlice(comptime T: type, slice: []T, rng: std.Random) void {
    if (slice.len <= 1) return;
    var i: usize = slice.len - 1;
    while (i > 0) : (i -= 1) {
        const j = rng.uintLessThan(usize, i + 1);
        const tmp = slice[i];
        slice[i] = slice[j];
        slice[j] = tmp;
    }
}

/// Seidel O(n) randomized incremental 2D LP solver inside box `[-bound, bound]^2`.
pub fn solveLP2D(
    alloc: std.mem.Allocator,
    input: []const HalfSpace2D,
    obj_x: f64,
    obj_y: f64,
    bound: f64,
    rng: std.Random,
) !LP2DResult {
    const hs = try alloc.dupe(HalfSpace2D, input);
    defer alloc.free(hs);
    shuffleSlice(HalfSpace2D, hs, rng);

    const n = hs.len;
    const a1d = try alloc.alloc(f64, n + 2);
    defer alloc.free(a1d);
    const b1d = try alloc.alloc(f64, n + 2);
    defer alloc.free(b1d);

    var x: f64 = if (obj_x >= 0.0) bound else -bound;
    var y: f64 = if (obj_y >= 0.0) bound else -bound;
    var projs: u32 = 0;

    for (hs, 0..) |h, i| {
        const lhs = @mulAdd(f64, h.a, x, h.b * y);
        if (lhs > h.rhs + EPS) {
            projs += 1;
            if (@abs(h.b) >= @abs(h.a)) {
                if (@abs(h.b) < 1e-13) {
                    return .{ .feasible = false, .x = 0, .y = 0, .obj = 0, .projections = projs };
                }
                // y = (h.rhs - h.a * x) / h.b
                const inv_b = 1.0 / h.b;
                const slope = -h.a * inv_b;
                const intercept = h.rhs * inv_b;
                const c1d = obj_x + obj_y * slope;

                for (0..i) |j| {
                    const p = hs[j];
                    a1d[j] = @mulAdd(f64, p.b, slope, p.a);
                    b1d[j] = @mulAdd(f64, -p.b, intercept, p.rhs);
                }
                // Box constraints on y: -bound <= slope * x + intercept <= bound
                a1d[i] = slope;
                b1d[i] = bound - intercept;
                a1d[i + 1] = -slope;
                b1d[i + 1] = bound + intercept;

                const x_opt = solveLP1D(a1d[0 .. i + 2], b1d[0 .. i + 2], c1d, -bound, bound) orelse {
                    return .{ .feasible = false, .x = 0, .y = 0, .obj = 0, .projections = projs };
                };
                x = x_opt;
                y = @mulAdd(f64, slope, x, intercept);
            } else {
                // x = (h.rhs - h.b * y) / h.a
                const inv_a = 1.0 / h.a;
                const slope = -h.b * inv_a;
                const intercept = h.rhs * inv_a;
                const c1d = obj_y + obj_x * slope;

                for (0..i) |j| {
                    const p = hs[j];
                    a1d[j] = @mulAdd(f64, p.a, slope, p.b);
                    b1d[j] = @mulAdd(f64, -p.a, intercept, p.rhs);
                }
                // Box constraints on x: -bound <= slope * y + intercept <= bound
                a1d[i] = slope;
                b1d[i] = bound - intercept;
                a1d[i + 1] = -slope;
                b1d[i + 1] = bound + intercept;

                const y_opt = solveLP1D(a1d[0 .. i + 2], b1d[0 .. i + 2], c1d, -bound, bound) orelse {
                    return .{ .feasible = false, .x = 0, .y = 0, .obj = 0, .projections = projs };
                };
                y = y_opt;
                x = @mulAdd(f64, slope, y, intercept);
            }
        }
    }

    return .{
        .feasible = true,
        .x = x,
        .y = y,
        .obj = @mulAdd(f64, obj_x, x, obj_y * y),
        .projections = projs,
    };
}

/// Seidel O(n) randomized incremental 3D LP solver inside box `[-bound, bound]^3`.
pub fn solveLP3D(
    alloc: std.mem.Allocator,
    input: []const HalfSpace3D,
    obj_x: f64,
    obj_y: f64,
    obj_z: f64,
    bound: f64,
    rng: std.Random,
) !LP3DResult {
    const hs = try alloc.dupe(HalfSpace3D, input);
    defer alloc.free(hs);
    shuffleSlice(HalfSpace3D, hs, rng);

    const n = hs.len;
    const sub2d = try alloc.alloc(HalfSpace2D, n + 2);
    defer alloc.free(sub2d);

    var x: f64 = if (obj_x >= 0.0) bound else -bound;
    var y: f64 = if (obj_y >= 0.0) bound else -bound;
    var z: f64 = if (obj_z >= 0.0) bound else -bound;
    var projs_3d: u32 = 0;
    var projs_2d: u32 = 0;

    for (hs, 0..) |h, i| {
        const lhs = @mulAdd(f64, h.a, x, @mulAdd(f64, h.b, y, h.c * z));
        if (lhs > h.rhs + EPS) {
            projs_3d += 1;
            const ax = @abs(h.a);
            const ay = @abs(h.b);
            const az = @abs(h.c);

            if (az >= ax and az >= ay) {
                if (az < 1e-13) {
                    return .{ .feasible = false, .x = 0, .y = 0, .z = 0, .obj = 0, .projections_3d = projs_3d, .projections_2d = projs_2d };
                }
                // z = (rhs - a*x - b*y) / c
                const inv_c = 1.0 / h.c;
                const sx = -h.a * inv_c;
                const sy = -h.b * inv_c;
                const ic = h.rhs * inv_c;
                for (0..i) |j| {
                    const p = hs[j];
                    sub2d[j] = .{
                        .a = @mulAdd(f64, p.c, sx, p.a),
                        .b = @mulAdd(f64, p.c, sy, p.b),
                        .rhs = @mulAdd(f64, -p.c, ic, p.rhs),
                    };
                }
                sub2d[i] = .{ .a = sx, .b = sy, .rhs = bound - ic };
                sub2d[i + 1] = .{ .a = -sx, .b = -sy, .rhs = bound + ic };

                const r2 = try solveLP2D(alloc, sub2d[0 .. i + 2], obj_x + obj_z * sx, obj_y + obj_z * sy, bound, rng);
                projs_2d += r2.projections;
                if (!r2.feasible) {
                    return .{ .feasible = false, .x = 0, .y = 0, .z = 0, .obj = 0, .projections_3d = projs_3d, .projections_2d = projs_2d };
                }
                x = r2.x;
                y = r2.y;
                z = @mulAdd(f64, sx, x, @mulAdd(f64, sy, y, ic));
            } else if (ay >= ax and ay >= az) {
                // y = (rhs - a*x - c*z) / b  (2D vars: (x, z))
                const inv_b = 1.0 / h.b;
                const sx = -h.a * inv_b;
                const sz = -h.c * inv_b;
                const ib = h.rhs * inv_b;
                for (0..i) |j| {
                    const p = hs[j];
                    sub2d[j] = .{
                        .a = @mulAdd(f64, p.b, sx, p.a),
                        .b = @mulAdd(f64, p.b, sz, p.c),
                        .rhs = @mulAdd(f64, -p.b, ib, p.rhs),
                    };
                }
                sub2d[i] = .{ .a = sx, .b = sz, .rhs = bound - ib };
                sub2d[i + 1] = .{ .a = -sx, .b = -sz, .rhs = bound + ib };

                const r2 = try solveLP2D(alloc, sub2d[0 .. i + 2], obj_x + obj_y * sx, obj_z + obj_y * sz, bound, rng);
                projs_2d += r2.projections;
                if (!r2.feasible) {
                    return .{ .feasible = false, .x = 0, .y = 0, .z = 0, .obj = 0, .projections_3d = projs_3d, .projections_2d = projs_2d };
                }
                x = r2.x;
                z = r2.y;
                y = @mulAdd(f64, sx, x, @mulAdd(f64, sz, z, ib));
            } else {
                // x = (rhs - b*y - c*z) / a  (2D vars: (y, z))
                const inv_a = 1.0 / h.a;
                const sy = -h.b * inv_a;
                const sz = -h.c * inv_a;
                const ia = h.rhs * inv_a;
                for (0..i) |j| {
                    const p = hs[j];
                    sub2d[j] = .{
                        .a = @mulAdd(f64, p.a, sy, p.b),
                        .b = @mulAdd(f64, p.a, sz, p.c),
                        .rhs = @mulAdd(f64, -p.a, ia, p.rhs),
                    };
                }
                sub2d[i] = .{ .a = sy, .b = sz, .rhs = bound - ia };
                sub2d[i + 1] = .{ .a = -sy, .b = -sz, .rhs = bound + ia };

                const r2 = try solveLP2D(alloc, sub2d[0 .. i + 2], obj_y + obj_x * sy, obj_z + obj_x * sz, bound, rng);
                projs_2d += r2.projections;
                if (!r2.feasible) {
                    return .{ .feasible = false, .x = 0, .y = 0, .z = 0, .obj = 0, .projections_3d = projs_3d, .projections_2d = projs_2d };
                }
                y = r2.x;
                z = r2.y;
                x = @mulAdd(f64, sy, y, @mulAdd(f64, sz, z, ia));
            }
        }
    }

    return .{
        .feasible = true,
        .x = x,
        .y = y,
        .z = z,
        .obj = @mulAdd(f64, obj_x, x, @mulAdd(f64, obj_y, y, obj_z * z)),
        .projections_3d = projs_3d,
        .projections_2d = projs_2d,
    };
}

/// SIMD-accelerated feasibility check for 2D constraints (batches of 4 half-spaces).
pub fn verifyFeasible2D(hs: []const HalfSpace2D, x: f64, y: f64, bound: f64) bool {
    if (@abs(x) > bound + 1e-6 or @abs(y) > bound + 1e-6) return false;
    const V = @Vector(4, f64);
    const vx: V = @splat(x);
    const vy: V = @splat(y);
    const veps: V = @splat(1e-6);

    var i: usize = 0;
    while (i + 4 <= hs.len) : (i += 4) {
        const va = V{ hs[i].a, hs[i + 1].a, hs[i + 2].a, hs[i + 3].a };
        const vb = V{ hs[i].b, hs[i + 1].b, hs[i + 2].b, hs[i + 3].b };
        const vr = V{ hs[i].rhs, hs[i + 1].rhs, hs[i + 2].rhs, hs[i + 3].rhs };
        const lhs = @mulAdd(V, va, vx, vb * vy);
        if (@reduce(.Or, lhs > vr + veps)) return false;
    }
    while (i < hs.len) : (i += 1) {
        if (hs[i].a * x + hs[i].b * y > hs[i].rhs + 1e-6) return false;
    }
    return true;
}

/// SIMD-accelerated feasibility check for 3D constraints (batches of 4 half-spaces).
pub fn verifyFeasible3D(hs: []const HalfSpace3D, x: f64, y: f64, z: f64, bound: f64) bool {
    if (@abs(x) > bound + 1e-6 or @abs(y) > bound + 1e-6 or @abs(z) > bound + 1e-6) return false;
    const V = @Vector(4, f64);
    const vx: V = @splat(x);
    const vy: V = @splat(y);
    const vz: V = @splat(z);
    const veps: V = @splat(1e-6);

    var i: usize = 0;
    while (i + 4 <= hs.len) : (i += 4) {
        const va = V{ hs[i].a, hs[i + 1].a, hs[i + 2].a, hs[i + 3].a };
        const vb = V{ hs[i].b, hs[i + 1].b, hs[i + 2].b, hs[i + 3].b };
        const vc = V{ hs[i].c, hs[i + 1].c, hs[i + 2].c, hs[i + 3].c };
        const vr = V{ hs[i].rhs, hs[i + 1].rhs, hs[i + 2].rhs, hs[i + 3].rhs };
        const lhs = @mulAdd(V, va, vx, @mulAdd(V, vb, vy, vc * vz));
        if (@reduce(.Or, lhs > vr + veps)) return false;
    }
    while (i < hs.len) : (i += 1) {
        if (hs[i].a * x + hs[i].b * y + hs[i].c * z > hs[i].rhs + 1e-6) return false;
    }
    return true;
}
