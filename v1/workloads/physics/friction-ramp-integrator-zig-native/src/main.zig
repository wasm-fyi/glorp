const NBLK: usize = 64;

var pos_init: [NBLK]i32 = undefined;
var pos: [NBLK]i32 = undefined;
var vel: [NBLK]i32 = undefined;
var mu_static: [NBLK]i32 = undefined;
var mu_kinetic: [NBLK]i32 = undefined;

fn absI32(v: i32) i32 {
    return if (v < 0) -%v else v;
}

export fn benchmark() u32 {
    // 4 sloped ramp segments: (gravity_tangential, normal_force)
    const seg_gt = [4]i32{ 180, 95, -60, 140 };
    const seg_fn = [4]i32{ 220, 240, 250, 210 };

    var seed: u32 = 0x66726963;
    var i: usize = 0;
    while (i < NBLK) : (i += 1) {
        seed = seed *% 1664525 +% 1013904223;
        pos_init[i] = @intCast((seed >> 16) & 1023);
        vel[i] = @as(i32, @intCast((seed >> 24) & 63)) -% 24;
        mu_static[i] = 90 +% @as(i32, @intCast((seed >> 20) & 63));
        mu_kinetic[i] = mu_static[i] -% 25;
    }

    @memcpy(&pos, &pos_init);

    var stuck_ticks: u32 = 0;
    var step: u32 = 0;
    while (step < 128) : (step += 1) {
        i = 0;
        while (i < NBLK) : (i += 1) {
            const seg: usize = @intCast((@as(u32, @bitCast(pos[i])) >> 8) & 3);
            const ft = seg_gt[seg];
            const fn_val = seg_fn[seg];

            if (vel[i] == 0) {
                const fs_max = @divTrunc(mu_static[i] *% fn_val, 256);
                if (absI32(ft) <= fs_max) {
                    stuck_ticks +%= 1;
                } else {
                    const fk = @divTrunc(mu_kinetic[i] *% fn_val, 256);
                    vel[i] +%= if (ft > 0) (ft -% fk) >> 3 else (ft +% fk) >> 3;
                }
            } else {
                const fk = @divTrunc(mu_kinetic[i] *% fn_val, 256);
                const f_net = if (vel[i] > 0) ft -% fk else ft +% fk;
                const prev_v = vel[i];
                vel[i] +%= f_net >> 3;
                // Stop if friction reversed velocity sign across zero
                if ((prev_v > 0 and vel[i] < 0) or (prev_v < 0 and vel[i] > 0)) {
                    vel[i] = 0;
                }
            }
            pos[i] +%= vel[i] >> 2;
        }
    }

    var acc: u32 = 2166136261 ^ stuck_ticks;
    i = 0;
    while (i < NBLK) : (i += 1) {
        acc = (acc ^ @as(u32, @bitCast(pos[i])) ^ @as(u32, @bitCast(vel[i]))) *% 16777619;
    }
    return acc;
}
