// ECS sparse-set join iterating dense position and velocity component arrays over multiple ticks.

export fn benchmark() u32 {
    const max_ent: usize = 256;
    const n_pos: usize = 192;
    const n_vel: usize = 160;
    const empty: u16 = 0xFFFF;

    var pos_sparse: [max_ent]u16 = @splat(empty);
    var pos_dense_ent: [n_pos]u16 = undefined;
    var pos_x: [n_pos]i32 = undefined;
    var pos_y: [n_pos]i32 = undefined;
    var pos_x_snap: [n_pos]i32 = undefined;

    var vel_sparse: [max_ent]u16 = @splat(empty);
    var vel_dense_ent: [n_vel]u16 = undefined;
    var vel_x: [n_vel]i32 = undefined;
    var vel_y: [n_vel]i32 = undefined;

    var rng: u32 = 0x1144_77AA;
    for (0..n_pos) |i| {
        const ent: u16 = @intCast((i * 5) % max_ent);
        pos_sparse[ent] = @intCast(i);
        pos_dense_ent[i] = ent;
        rng = rng *% 1664525 +% 1013904223;
        pos_x[i] = @as(i32, @intCast((rng >> 20) & 1023));
        pos_y[i] = @as(i32, @intCast((rng >> 10) & 1023));
    }

    for (0..n_vel) |i| {
        const ent: u16 = @intCast((i * 7 + 3) % max_ent);
        vel_sparse[ent] = @intCast(i);
        vel_dense_ent[i] = ent;
        rng = rng *% 1664525 +% 1013904223;
        vel_x[i] = @as(i32, @intCast((rng >> 24) & 31)) -% 16;
        vel_y[i] = @as(i32, @intCast((rng >> 16) & 31)) -% 16;
    }

    // Multi-tick integration joining smaller dense velocity array against sparse position map
    for (0..16) |tick| {
        if (tick == 8) {
            @memcpy(&pos_x_snap, &pos_x);
        }
        for (0..n_vel) |vi| {
            const ent = vel_dense_ent[vi];
            const pi = pos_sparse[ent];
            if (pi != empty) {
                pos_x[pi] +%= vel_x[vi];
                pos_y[pi] +%= vel_y[vi];
                // Simple drag/bounce
                if (pos_x[pi] > 2048 or pos_x[pi] < -2048) vel_x[vi] = -%vel_x[vi];
                if (pos_y[pi] > 2048 or pos_y[pi] < -2048) vel_y[vi] = -%vel_y[vi];
            }
        }
    }

    var digest: u32 = 0x811C_9DC5;
    for (0..n_pos) |i| {
        const v: u32 = @bitCast(pos_x[i] +% pos_y[i] +% pos_x_snap[i]);
        digest ^= v +% @as(u32, pos_dense_ent[i]);
        digest *%= 0x0100_0193;
    }
    return digest;
}
