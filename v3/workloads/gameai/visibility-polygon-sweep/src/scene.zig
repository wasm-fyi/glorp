const std = @import("std");

pub const Vec2 = extern struct {
    x: f64,
    y: f64,
};

pub const Segment = struct {
    a: Vec2,
    b: Vec2,
};

pub const Scene = struct {
    origin: Vec2,
    segments: []Segment,
};

fn addBox(list: *std.ArrayList(Segment), alloc: std.mem.Allocator, cx: f64, cy: f64, hw: f64, hh: f64, angle: f64) !void {
    const c = @cos(angle);
    const s = @sin(angle);
    const corners = [4]Vec2{
        .{ .x = -hw, .y = -hh },
        .{ .x = hw, .y = -hh },
        .{ .x = hw, .y = hh },
        .{ .x = -hw, .y = hh },
    };
    var world: [4]Vec2 = undefined;
    for (0..4) |i| {
        world[i] = .{
            .x = cx + corners[i].x * c - corners[i].y * s,
            .y = cy + corners[i].x * s + corners[i].y * c,
        };
    }
    for (0..4) |i| {
        try list.append(alloc, .{
            .a = world[i],
            .b = world[(i + 1) & 3],
        });
    }
}

fn addLWall(list: *std.ArrayList(Segment), alloc: std.mem.Allocator, x: f64, y: f64, len1: f64, len2: f64, rot: f64) !void {
    const c = @cos(rot);
    const s = @sin(rot);
    const p0 = Vec2{ .x = x, .y = y };
    const p1 = Vec2{ .x = x + len1 * c, .y = y + len1 * s };
    const p2 = Vec2{ .x = p1.x - len2 * s, .y = p1.y + len2 * c };
    try list.append(alloc, .{ .a = p0, .b = p1 });
    try list.append(alloc, .{ .a = p1, .b = p2 });
}

/// Generates a deterministic 2D architectural floorplan scene with outer room bounds,
/// rotated rectangular pillars, L-shaped partitions, and angled corridor dividers.
pub fn buildScene(alloc: std.mem.Allocator, scene_id: usize) !Scene {
    var list: std.ArrayList(Segment) = .empty;
    var prng = std.Random.DefaultPrng.init(0x5649_5350_4f4c_5931 +% @as(u64, scene_id) *% 0x9E37_79B9_7F4A_7C15);
    const rng = prng.random();

    const origins = [_]Vec2{
        .{ .x = 0.0, .y = 0.0 },
        .{ .x = -12.5, .y = 8.25 },
        .{ .x = 18.0, .y = -9.5 },
        .{ .x = 5.5, .y = 14.0 },
    };
    const origin = origins[scene_id & 3];

    // Outer enclosing boundary [-120, 120] x [-120, 120]
    try addBox(&list, alloc, 0.0, 0.0, 120.0, 120.0, 0.0);

    // Ring of rotated architectural pillars & chambers around the room
    const num_pillars: usize = 18 + (scene_id & 3) * 4;
    for (0..num_pillars) |i| {
        const theta = (@as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(num_pillars))) * std.math.tau + @as(f64, @floatFromInt(scene_id)) * 0.21;
        const radius = 28.0 + @as(f64, @floatFromInt(i % 4)) * 18.0 + rng.float(f64) * 6.0;
        const px = radius * @cos(theta);
        const py = radius * @sin(theta);

        // Ensure pillar doesn't enclose viewpoint
        const dx = px - origin.x;
        const dy = py - origin.y;
        if (dx * dx + dy * dy < 144.0) continue;

        const hw = 3.2 + rng.float(f64) * 3.5;
        const hh = 2.4 + rng.float(f64) * 3.0;
        const rot = theta * 0.7 + rng.float(f64) * 0.8;
        try addBox(&list, alloc, px, py, hw, hh, rot);
    }

    // L-shaped tactical room dividers
    const num_walls: usize = 14;
    for (0..num_walls) |i| {
        const ang = (@as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(num_walls))) * std.math.tau + 0.37;
        const r = 18.0 + @as(f64, @floatFromInt(i % 3)) * 22.0;
        const wx = r * @cos(ang);
        const wy = r * @sin(ang);
        const dx = wx - origin.x;
        const dy = wy - origin.y;
        if (dx * dx + dy * dy < 100.0) continue;
        try addLWall(&list, alloc, wx, wy, 9.0 + rng.float(f64) * 6.0, 6.0 + rng.float(f64) * 5.0, ang + 0.9);
    }

    return .{
        .origin = origin,
        .segments = try list.toOwnedSlice(alloc),
    };
}
