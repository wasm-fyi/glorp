// Topological parent-to-child 2D integer transform propagation across an entity scene tree.

const Transform2D = struct {
    tx: i32,
    ty: i32,
    sx: i32, // Q8 fixed-point scale
    sy: i32,
};

export fn benchmark() u32 {
    const n_nodes: usize = 192;
    var parent: [n_nodes]u16 = undefined;
    var local: [n_nodes]Transform2D = undefined;
    var world: [n_nodes]Transform2D = undefined;
    var world_prev: [n_nodes]Transform2D = undefined;

    // Build topologically ordered scene tree (parent[i] < i for i > 0)
    var rng: u32 = 0x7E57_9133;
    parent[0] = 0xFFFF;
    local[0] = .{ .tx = 100, .ty = -50, .sx = 256, .sy = 256 };

    for (1..n_nodes) |i| {
        rng = rng *% 1664525 +% 1013904223;
        parent[i] = @intCast((rng >> 16) % i);
        local[i] = .{
            .tx = @as(i32, @intCast((rng >> 22) & 63)) -% 32,
            .ty = @as(i32, @intCast((rng >> 14) & 63)) -% 32,
            .sx = @as(i32, @intCast((rng >> 8) & 63)) +% 224,
            .sy = @as(i32, @intCast((rng >> 2) & 63)) +% 224,
        };
    }

    // Run 8 animation frames updating local roots/joints and syncing world transforms
    for (0..8) |frame| {
        for (0..n_nodes) |i| {
            if ((i & 7) == 0) {
                local[i].tx +%= @as(i32, @intCast(frame + 1));
                local[i].ty -%= @as(i32, @intCast((frame & 3) + 1));
            }
        }

        world[0] = local[0];
        for (1..n_nodes) |i| {
            const p = world[parent[i]];
            const l = local[i];
            world[i] = .{
                .tx = p.tx +% ((l.tx *% p.sx) >> 8),
                .ty = p.ty +% ((l.ty *% p.sy) >> 8),
                .sx = (p.sx *% l.sx) >> 8,
                .sy = (p.sy *% l.sy) >> 8,
            };
        }

        if (frame == 4) {
            @memcpy(&world_prev, &world);
        }
    }

    var digest: u32 = 0x811C_9DC5;
    for (0..n_nodes) |i| {
        const w = world[i];
        const wp = world_prev[i];
        digest ^= @as(u32, @bitCast(w.tx +% w.ty +% wp.tx +% wp.sy));
        digest *%= 0x0100_0193;
    }
    return digest;
}
