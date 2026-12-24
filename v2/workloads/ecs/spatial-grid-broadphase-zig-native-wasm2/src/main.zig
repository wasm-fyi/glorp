// Uniform 2D spatial grid broadphase inserting moving entity AABBs and counting overlapping pairs.

const Body = struct {
    x: i32,
    y: i32,
    vx: i32,
    vy: i32,
    half: i32,
};

export fn benchmark() u32 {
    const n_bodies: usize = 96;
    const grid_dim: usize = 8;
    const n_cells: usize = grid_dim * grid_dim;
    const cell_cap: usize = 16;

    var bodies: [n_bodies]Body = undefined;
    var bodies_snap: [n_bodies]Body = undefined;

    var rng: u32 = 0x2468_1357;
    for (0..n_bodies) |i| {
        rng = rng *% 1664525 +% 1013904223;
        bodies[i] = .{
            .x = @intCast((rng >> 20) & 255),
            .y = @intCast((rng >> 12) & 255),
            .vx = @as(i32, @intCast((rng >> 8) & 15)) -% 8,
            .vy = @as(i32, @intCast((rng >> 4) & 15)) -% 8,
            .half = @as(i32, @intCast((rng & 7))) +% 6,
        };
    }

    var cell_counts: [n_cells]u8 = undefined;
    var cell_items: [n_cells * cell_cap]u8 = undefined;
    var total_overlaps: u32 = 0;
    var digest: u32 = 0x811C_9DC5;

    for (0..6) |step| {
        if (step == 3) {
            @memcpy(&bodies_snap, &bodies);
        }
        for (0..n_cells) |c| cell_counts[c] = 0;

        // Advance bodies and bin AABBs into 8x8 grid (cell size = 32)
        for (0..n_bodies) |i| {
            var b = &bodies[i];
            b.x = (b.x +% b.vx) & 255;
            b.y = (b.y +% b.vy) & 255;

            const x0: usize = @intCast(@max(0, b.x -% b.half) >> 5);
            const x1: usize = @intCast(@min(255, b.x +% b.half) >> 5);
            const y0: usize = @intCast(@max(0, b.y -% b.half) >> 5);
            const y1: usize = @intCast(@min(255, b.y +% b.half) >> 5);

            for (y0 .. y1 + 1) |cy| {
                for (x0 .. x1 + 1) |cx| {
                    const cid = cy * grid_dim + cx;
                    const cnt = cell_counts[cid];
                    if (cnt < cell_cap) {
                        cell_items[cid * cell_cap + cnt] = @intCast(i);
                        cell_counts[cid] = cnt + 1;
                    }
                }
            }
        }

        // Check candidate pairs within each cell
        for (0..n_cells) |cid| {
            const cnt: usize = cell_counts[cid];
            const base = cid * cell_cap;
            for (0..cnt) |a| {
                const ia = cell_items[base + a];
                const ba = bodies[ia];
                for (a + 1..cnt) |b_idx| {
                    const ib = cell_items[base + b_idx];
                    const bb = bodies[ib];
                    const dx = if (ba.x > bb.x) ba.x -% bb.x else bb.x -% ba.x;
                    const dy = if (ba.y > bb.y) ba.y -% bb.y else bb.y -% ba.y;
                    const sum_h = ba.half +% bb.half;
                    if (dx <= sum_h and dy <= sum_h) {
                        total_overlaps +%= 1;
                        digest ^= (@as(u32, ia) << 8) | @as(u32, ib);
                        digest *%= 0x0100_0193;
                    }
                }
            }
        }
    }

    for (0..n_bodies) |i| {
        digest ^= @as(u32, @bitCast(bodies_snap[i].x +% bodies[i].y));
        digest *%= 0x0100_0193;
    }
    return digest ^ (total_overlaps << 16);
}
