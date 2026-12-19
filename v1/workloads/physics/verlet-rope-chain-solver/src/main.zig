const std = @import("std");
const rope_mod = @import("rope.zig");
const RopeChain = rope_mod.RopeChain;
const Vec3 = rope_mod.Vec3;
const SphereObstacle = rope_mod.SphereObstacle;

var g_arena_buf: [64 * 1024]u8 align(16) = undefined;

inline fn fnv1a64U64(h_in: u64, v: u64) u64 {
    var h = h_in;
    var s: u6 = 0;
    while (true) {
        h ^= (v >> s) & 0xff;
        h *%= 1099511628211;
        if (s == 56) break;
        s += 8;
    }
    return h;
}

fn hashRope(checksum_in: u64, chain: *const RopeChain) u64 {
    var h = checksum_in;
    for (chain.curr_pos) |p| {
        const qx: i64 = @intFromFloat(@round(p.x * 1e6));
        const qy: i64 = @intFromFloat(@round(p.y * 1e6));
        const qz: i64 = @intFromFloat(@round(p.z * 1e6));
        h = fnv1a64U64(h, @bitCast(qx));
        h = fnv1a64U64(h, @bitCast(qy));
        h = fnv1a64U64(h, @bitCast(qz));
    }
    return h;
}

fn verifyGoldenCatenary(fba: *std.heap.FixedBufferAllocator, checksum_in: u64) !u64 {
    const n: usize = 25;
    var chain = try RopeChain.init(fba.allocator(), n, false, false, 0.0);
    for (0..n) |i| {
        const x = @as(f64, @floatFromInt(i)) * 0.5;
        chain.curr_pos[i] = .{ .x = x, .y = 10.0, .z = 0.0 };
        chain.prev_pos[i] = chain.curr_pos[i];
        chain.inv_mass[i] = if (i == 0 or i == n - 1) 0.0 else 1.0;
    }
    // Compute rest lengths from unstretched 12.0m rope, then place endpoints at symmetric 10.4m span
    chain.computeRestLengths();
    for (0..n) |i| {
        const t = @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n - 1));
        const x = 0.8 + t * 10.4;
        const y = 10.0 - 1.2 * @sin(t * std.math.pi);
        chain.curr_pos[i] = .{ .x = x, .y = y, .z = 0.0 };
        chain.prev_pos[i] = chain.curr_pos[i];
    }

    for (0..260) |_| {
        chain.step(1.0 / 120.0, .{ .x = 0.0, .y = -9.81, .z = 0.0 }, .{ .x = 0.0, .y = 0.0, .z = 0.0 }, 0.05, 0.985, 20, null);
    }

    // Verify exact symmetry around midpoint & tight inextensibility
    if (chain.maxRelativeStretch() > 5e-3) return error.StretchExceeded;
    for (0..n / 2) |i| {
        const j = n - 1 - i;
        if (@abs(chain.curr_pos[i].y - chain.curr_pos[j].y) > 5e-3) {
            return error.AsymmetricCatenary;
        }
    }
    if (chain.curr_pos[n / 2].y >= 9.0) return error.InsufficientSag;

    return hashRope(checksum_in, &chain);
}

fn runHarborMooring(fba: *std.heap.FixedBufferAllocator, checksum_in: u64) !u64 {
    const n: usize = 48;
    var chain = try RopeChain.init(fba.allocator(), n, false, true, 0.0);
    for (0..n) |i| {
        const t = @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n - 1));
        chain.curr_pos[i] = .{ .x = t * 28.0, .y = 0.5 + t * 11.5, .z = 0.0 };
        chain.prev_pos[i] = chain.curr_pos[i];
        chain.inv_mass[i] = if (i == 0 or i == n - 1) 0.0 else 0.45;
    }
    chain.computeRestLengths();
    for (chain.rest_len) |*rl| {
        rl.* *= 1.12;
    }

    const obs = SphereObstacle{
        .center = .{ .x = 14.0, .y = 3.2, .z = 0.4 },
        .radius = 1.8,
    };

    var h = checksum_in;
    for (0..220) |tick| {
        const phase = @as(f64, @floatFromInt(tick)) * 0.035;
        // Buoy end heaves and surges on ocean swell
        chain.curr_pos[n - 1] = .{
            .x = 27.2 + 0.85 * @sin(phase),
            .y = 12.0 + 0.55 * @cos(phase * 1.3),
            .z = 0.65 * @sin(phase * 0.7),
        };
        const current = Vec3{
            .x = 1.8 + 0.6 * @sin(phase * 0.5),
            .y = 0.1 * @cos(phase),
            .z = 0.9 * @cos(phase * 0.4),
        };
        chain.step(1.0 / 90.0, .{ .x = 0.0, .y = -6.2, .z = 0.0 }, current, 0.35, 0.995, 22, obs);
        if ((tick % 40) == 39) {
            h = fnv1a64U64(h, @intFromFloat(@round(chain.totalPotentialEnergy(6.2) * 1000.0)));
        }
    }
    if (chain.maxRelativeStretch() > 2e-2) return error.MooringStretched;
    return hashRope(h, &chain);
}

fn runClosedMooringRing(fba: *std.heap.FixedBufferAllocator, checksum_in: u64) !u64 {
    const n: usize = 36;
    var ring = try RopeChain.init(fba.allocator(), n, true, true, -2.0);
    const radius: f64 = 4.5;
    for (0..n) |i| {
        const theta = (@as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n))) * std.math.tau;
        ring.curr_pos[i] = .{
            .x = radius * @cos(theta),
            .y = 4.0 + 0.4 * @sin(theta * 2.0),
            .z = radius * @sin(theta),
        };
        ring.prev_pos[i] = ring.curr_pos[i];
        // Pin 2 opposite lugs on the ring
        ring.inv_mass[i] = if (i == 0 or i == n / 2) 0.0 else 0.8;
    }
    ring.computeRestLengths();

    const obs = SphereObstacle{
        .center = .{ .x = 0.0, .y = 1.6, .z = 0.0 },
        .radius = 2.1,
    };

    for (0..180) |tick| {
        const t = @as(f64, @floatFromInt(tick)) * 0.05;
        ring.curr_pos[n / 2].y = 4.0 + 1.1 * @sin(t);
        ring.step(1.0 / 90.0, .{ .x = 0.0, .y = -9.81, .z = 0.0 }, .{ .x = 0.8, .y = 0.0, .z = -0.5 }, 0.15, 0.994, 14, obs);
    }
    return hashRope(checksum_in, &ring);
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    var checksum: u64 = 14695981039346656037;

    checksum = verifyGoldenCatenary(&fba, checksum) catch return 0xDEAD0001;
    fba.reset();

    checksum = runHarborMooring(&fba, checksum) catch return 0xDEAD0002;
    fba.reset();

    checksum = runClosedMooringRing(&fba, checksum) catch return 0xDEAD0003;
    return checksum;
}
