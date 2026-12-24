// Pure pursuit lookahead curvature steering for a differential-drive robot.

const NUM_WAYPOINTS = 128;

fn isqrt(v: u32) u32 {
    var x = v;
    var res: u32 = 0;
    var bit: u32 = 1 << 30;
    while (bit > x) bit >>= 2;
    while (bit != 0) {
        if (x >= res +% bit) {
            x -%= res +% bit;
            res = (res >> 1) +% bit;
        } else {
            res >>= 1;
        }
        bit >>= 2;
    }
    return res;
}

export fn benchmark() u32 {
    var wp_x: [NUM_WAYPOINTS]i32 = undefined;
    var wp_y: [NUM_WAYPOINTS]i32 = undefined;
    var path_x: [NUM_WAYPOINTS]i32 = undefined;
    var path_y: [NUM_WAYPOINTS]i32 = undefined;

    var seed: u32 = 0x51A3_1234;
    var px: i32 = 0;
    var py: i32 = 0;
    for (0..NUM_WAYPOINTS) |i| {
        seed = seed *% 1664525 +% 1013904223;
        const dx: i32 = 40 +% @as(i32, @intCast((seed >> 16) & 31));
        const dy: i32 = @as(i32, @intCast((seed >> 24) & 63)) -% 32;
        px +%= dx;
        py +%= dy;
        wp_x[i] = px;
        wp_y[i] = py;
    }

    @memcpy(path_x[0..NUM_WAYPOINTS], wp_x[0..NUM_WAYPOINTS]);
    @memcpy(path_y[0..NUM_WAYPOINTS], wp_y[0..NUM_WAYPOINTS]);

    var rx: i32 = 0;
    var ry: i32 = 0;
    var heading_cos: i32 = 1024;
    var heading_sin: i32 = 0;
    const lookahead_sq: i32 = 120 * 120;
    var wp_idx: usize = 0;
    var acc: u32 = 0x9E37_79B9;

    for (0..320) |_| {
        while (wp_idx + 1 < NUM_WAYPOINTS) {
            const dx = path_x[wp_idx] -% rx;
            const dy = path_y[wp_idx] -% ry;
            const d2 = dx *% dx +% dy *% dy;
            if (d2 >= lookahead_sq) break;
            wp_idx += 1;
        }
        const gx = path_x[wp_idx] -% rx;
        const gy = path_y[wp_idx] -% ry;
        const local_x = @divTrunc(gx *% heading_cos +% gy *% heading_sin, 1024);
        const local_y = @divTrunc(-%gx *% heading_sin +% gy *% heading_cos, 1024);
        var dist_sq = local_x *% local_x +% local_y *% local_y;
        if (dist_sq < 64) dist_sq = 64;
        const curvature = @divTrunc(local_y *% 2048, dist_sq);
        const v_left = 32 -% @divTrunc(curvature *% 12, 64);
        const v_right = 32 +% @divTrunc(curvature *% 12, 64);
        const v_lin = @divTrunc(v_left +% v_right, 2);
        const dtheta = @divTrunc(v_right -% v_left, 4);

        const nc = heading_cos -% @divTrunc(heading_sin *% dtheta, 256);
        const ns = heading_sin +% @divTrunc(heading_cos *% dtheta, 256);
        const norm_sq: u32 = @bitCast(nc *% nc +% ns *% ns);
        const norm = isqrt(if (norm_sq == 0) 1 else norm_sq);
        heading_cos = @divTrunc(nc *% 1024, @as(i32, @intCast(if (norm == 0) 1 else norm)));
        heading_sin = @divTrunc(ns *% 1024, @as(i32, @intCast(if (norm == 0) 1 else norm)));
        rx +%= @divTrunc(v_lin *% heading_cos, 1024);
        ry +%= @divTrunc(v_lin *% heading_sin, 1024);

        acc = (acc *% 31) ^ @as(u32, @bitCast(curvature)) ^ @as(u32, @bitCast(rx +% ry));
    }
    return acc;
}
