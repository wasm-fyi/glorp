const std = @import("std");
const seidel = @import("seidel.zig");

var arena_buf: [8 * 1024 * 1024]u8 align(16) = undefined;

fn quantize(v: f64) i64 {
    return @intFromFloat(@round(v * 10000.0));
}

fn randUnit(rng: std.Random) f64 {
    return rng.float(f64);
}

fn run2DPolygon(alloc: std.mem.Allocator, rng: std.Random, hasher: *std.hash.Wyhash) !void {
    const n: usize = 2400;
    const radius: f64 = 12.5;
    const hs = try alloc.alloc(seidel.HalfSpace2D, n);
    defer alloc.free(hs);

    for (0..n) |i| {
        const theta = (2.0 * std.math.pi * @as(f64, @floatFromInt(i))) / @as(f64, @floatFromInt(n));
        hs[i] = .{
            .a = @cos(theta),
            .b = @sin(theta),
            .rhs = radius,
        };
    }

    const cx = 3.0;
    const cy = 4.0;
    const res = try seidel.solveLP2D(alloc, hs, cx, cy, 100.0, rng);
    if (!res.feasible) @trap();
    if (!seidel.verifyFeasible2D(hs, res.x, res.y, 100.0)) @trap();

    // Analytic optimum on disk of radius 12.5 in direction (3, 4) is 12.5 * 5 = 62.5 at (7.5, 10.0)
    if (@abs(res.obj - 62.5) > 1e-3) @trap();

    const qx = quantize(res.x);
    const qy = quantize(res.y);
    const qo = quantize(res.obj);
    hasher.update(std.mem.asBytes(&qx));
    hasher.update(std.mem.asBytes(&qy));
    hasher.update(std.mem.asBytes(&qo));
    hasher.update(std.mem.asBytes(&res.projections));
}

fn run2DRandom(alloc: std.mem.Allocator, rng: std.Random, hasher: *std.hash.Wyhash) !void {
    const n: usize = 3200;
    const hs = try alloc.alloc(seidel.HalfSpace2D, n);
    defer alloc.free(hs);

    // Guarantee feasible interior point around (1.5, -0.75) with positive slack
    const px = 1.5;
    const py = -0.75;
    for (0..n) |i| {
        const ang = randUnit(rng) * 2.0 * std.math.pi;
        const a = @cos(ang);
        const b = @sin(ang);
        const slack = 1.2 + randUnit(rng) * 8.0;
        hs[i] = .{ .a = a, .b = b, .rhs = a * px + b * py + slack };
    }

    const res = try seidel.solveLP2D(alloc, hs, 1.7, -0.9, 50.0, rng);
    if (!res.feasible) @trap();
    if (!seidel.verifyFeasible2D(hs, res.x, res.y, 50.0)) @trap();
    if (res.obj < 1.7 * px - 0.9 * py - 1e-6) @trap();

    const qx = quantize(res.x);
    const qy = quantize(res.y);
    const qo = quantize(res.obj);
    hasher.update(std.mem.asBytes(&qx));
    hasher.update(std.mem.asBytes(&qy));
    hasher.update(std.mem.asBytes(&qo));
    hasher.update(std.mem.asBytes(&res.projections));
}

fn run2DInfeasible(alloc: std.mem.Allocator, rng: std.Random, hasher: *std.hash.Wyhash) !void {
    const n: usize = 1200;
    const hs = try alloc.alloc(seidel.HalfSpace2D, n);
    defer alloc.free(hs);

    for (0..n - 2) |i| {
        const ang = randUnit(rng) * 2.0 * std.math.pi;
        hs[i] = .{ .a = @cos(ang), .b = @sin(ang), .rhs = 5.0 + randUnit(rng) * 5.0 };
    }
    // Opposing infeasible wedge: x + y <= -2 and x + y >= 1
    hs[n - 2] = .{ .a = 1.0, .b = 1.0, .rhs = -2.0 };
    hs[n - 1] = .{ .a = -1.0, .b = -1.0, .rhs = -1.0 };

    const res = try seidel.solveLP2D(alloc, hs, 1.0, 2.0, 50.0, rng);
    if (res.feasible) @trap();
    const f_tag: u32 = 0xDEAD0002;
    hasher.update(std.mem.asBytes(&f_tag));
}

fn run3DEllipsoid(alloc: std.mem.Allocator, rng: std.Random, hasher: *std.hash.Wyhash) !void {
    // Tangent planes to ellipsoid x^2 / 4 + y^2 / 9 + z^2 / 1 <= 1
    const n: usize = 2400;
    const hs = try alloc.alloc(seidel.HalfSpace3D, n);
    defer alloc.free(hs);

    for (0..n) |i| {
        const t = @as(f64, @floatFromInt(i)) + 0.5;
        // Fibonacci sphere normal parameterization
        const z0 = 1.0 - 2.0 * t / @as(f64, @floatFromInt(n));
        const r_xy = @sqrt(@max(0.0, 1.0 - z0 * z0));
        const phi = t * 2.399963229728653;
        const nx = r_xy * @cos(phi);
        const ny = r_xy * @sin(phi);
        const nz = z0;

        // Point on ellipsoid with normal proportional to (nx, ny, nz):
        // Support function h(nx, ny, nz) = sqrt(4*nx^2 + 9*ny^2 + 1*nz^2)
        const rhs = @sqrt(4.0 * nx * nx + 9.0 * ny * ny + nz * nz);
        hs[i] = .{ .a = nx, .b = ny, .rhs = rhs, .c = nz };
    }

    const cx = 2.0;
    const cy = 1.0;
    const cz = 3.0;
    const expected_obj = @sqrt(4.0 * cx * cx + 9.0 * cy * cy + cz * cz); // sqrt(16 + 9 + 9) = sqrt(34)

    const res = try seidel.solveLP3D(alloc, hs, cx, cy, cz, 50.0, rng);
    if (!res.feasible) @trap();
    if (!seidel.verifyFeasible3D(hs, res.x, res.y, res.z, 50.0)) @trap();
    if (@abs(res.obj - expected_obj) > 2e-2) @trap();

    const qx = quantize(res.x);
    const qy = quantize(res.y);
    const qz = quantize(res.z);
    const qo = quantize(res.obj);
    hasher.update(std.mem.asBytes(&qx));
    hasher.update(std.mem.asBytes(&qy));
    hasher.update(std.mem.asBytes(&qz));
    hasher.update(std.mem.asBytes(&qo));
    hasher.update(std.mem.asBytes(&res.projections_3d));
    hasher.update(std.mem.asBytes(&res.projections_2d));
}

fn run3DRandom(alloc: std.mem.Allocator, rng: std.Random, hasher: *std.hash.Wyhash) !void {
    const n: usize = 1800;
    const hs = try alloc.alloc(seidel.HalfSpace3D, n);
    defer alloc.free(hs);

    const px = -1.2;
    const py = 2.1;
    const pz = 0.6;
    for (0..n) |i| {
        const a = randUnit(rng) * 2.0 - 1.0;
        const b = randUnit(rng) * 2.0 - 1.0;
        const c = randUnit(rng) * 2.0 - 1.0;
        const slack = 1.0 + randUnit(rng) * 6.0;
        hs[i] = .{ .a = a, .b = b, .c = c, .rhs = a * px + b * py + c * pz + slack };
    }

    const res = try seidel.solveLP3D(alloc, hs, -0.8, 1.5, 2.2, 40.0, rng);
    if (!res.feasible) @trap();
    if (!seidel.verifyFeasible3D(hs, res.x, res.y, res.z, 40.0)) @trap();

    const qx = quantize(res.x);
    const qy = quantize(res.y);
    const qz = quantize(res.z);
    const qo = quantize(res.obj);
    hasher.update(std.mem.asBytes(&qx));
    hasher.update(std.mem.asBytes(&qy));
    hasher.update(std.mem.asBytes(&qz));
    hasher.update(std.mem.asBytes(&qo));
}

fn run3DInfeasible(alloc: std.mem.Allocator, rng: std.Random, hasher: *std.hash.Wyhash) !void {
    const n: usize = 800;
    const hs = try alloc.alloc(seidel.HalfSpace3D, n);
    defer alloc.free(hs);

    for (0..n - 2) |i| {
        const a = randUnit(rng) * 2.0 - 1.0;
        const b = randUnit(rng) * 2.0 - 1.0;
        const c = randUnit(rng) * 2.0 - 1.0;
        hs[i] = .{ .a = a, .b = b, .c = c, .rhs = 10.0 + randUnit(rng) * 5.0 };
    }
    hs[n - 2] = .{ .a = 2.0, .b = -1.0, .c = 1.0, .rhs = -3.0 };
    hs[n - 1] = .{ .a = -2.0, .b = 1.0, .c = -1.0, .rhs = -1.0 };

    const res = try seidel.solveLP3D(alloc, hs, 1.0, 1.0, 1.0, 40.0, rng);
    if (res.feasible) @trap();
    const f_tag: u32 = 0xDEAD0003;
    hasher.update(std.mem.asBytes(&f_tag));
}

export fn benchmark() callconv(.c) u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    var prng = std.Random.DefaultPrng.init(0x5E1DE1_2D3D_0001);
    const rng = prng.random();
    var hasher = std.hash.Wyhash.init(0x9E3779B97F4A7C15);

    run2DPolygon(alloc, rng, &hasher) catch @trap();
    run2DRandom(alloc, rng, &hasher) catch @trap();
    run2DInfeasible(alloc, rng, &hasher) catch @trap();
    run3DEllipsoid(alloc, rng, &hasher) catch @trap();
    run3DRandom(alloc, rng, &hasher) catch @trap();
    run3DInfeasible(alloc, rng, &hasher) catch @trap();

    return hasher.final();
}
