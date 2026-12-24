// Differential-drive odometry dead-reckoning with fixed-point sin/cos LUT.

const LUT_SIZE = 256;
const STEPS = 512;

fn buildSinLut(dst: *[LUT_SIZE]i32) void {
    // Parabolic quarter-wave approximation scaled to [-1024, 1024]
    for (0..LUT_SIZE) |i| {
        const q = i & 63;
        const t: i32 = @intCast(if ((i & 64) != 0) 64 - q else q);
        const s = @divTrunc(t *% (128 -% t) *% 1024, 4096);
        dst[i] = if (i >= 128) -%s else s;
    }
}

export fn benchmark() u32 {
    var sin_src: [LUT_SIZE]i32 = undefined;
    var sin_lut: [LUT_SIZE]i32 = undefined;
    buildSinLut(&sin_src);
    @memcpy(sin_lut[0..LUT_SIZE], sin_src[0..LUT_SIZE]);

    var ticks_l: [STEPS]i32 = undefined;
    var ticks_r: [STEPS]i32 = undefined;
    var state: u32 = 0x2468_ACE1;
    for (0..STEPS) |i| {
        state = state *% 1103515245 +% 12345;
        const base: i32 = @intCast((state >> 16) & 63);
        const turn: i32 = @as(i32, @intCast((state >> 22) & 15)) -% 7;
        ticks_l[i] = base +% turn;
        ticks_r[i] = base -% turn;
    }

    var x: i32 = 0;
    var y: i32 = 0;
    var theta_fp: i32 = 0; // 8.8 fixed-point angle in [0, 256*256)
    var hash: u32 = 0x811C_9DC5;

    for (0..4) |pass| {
        for (0..STEPS) |i| {
            const dl = ticks_l[i] +% @as(i32, @intCast(pass));
            const dr = ticks_r[i];
            const ds = @divTrunc(dl +% dr, 2);
            const dtheta = (dr -% dl) *% 16;
            const mid_theta = theta_fp +% @divTrunc(dtheta, 2);
            const idx: usize = @intCast((@as(u32, @bitCast(mid_theta)) >> 8) & 255);
            const s = sin_lut[idx];
            const c = sin_lut[(idx + 64) & 255];

            x +%= @divTrunc(ds *% c, 64);
            y +%= @divTrunc(ds *% s, 64);
            theta_fp +%= dtheta;

            hash ^= @as(u32, @bitCast(x +% (y *% 3)));
            hash *%= 0x0100_0193;
        }
    }
    return hash ^ @as(u32, @bitCast(theta_fp));
}
