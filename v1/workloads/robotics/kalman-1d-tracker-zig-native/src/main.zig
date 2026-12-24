const NOBS: usize = 512;
const SCALE: i32 = 1024;

var meas_src: [NOBS]i32 = undefined;
var meas: [NOBS]i32 = undefined;
var est_pos: [NOBS]i32 = undefined;

export fn benchmark() u32 {
    var seed: u32 = 0x6b616c6d;
    var true_x: i32 = 0;
    var true_v: i32 = 48;
    var i: usize = 0;
    while (i < NOBS) : (i += 1) {
        if ((i & 63) == 32) true_v = -%true_v +% 12;
        true_x +%= true_v;
        seed = seed *% 1664525 +% 1013904223;
        const noise: i32 = @as(i32, @intCast((seed >> 22) & 255)) -% 128;
        meas_src[i] = true_x +% noise;
    }

    @memcpy(&meas, &meas_src);

    // Constant-velocity 1D Kalman state (x, v) and 2x2 covariance P (scaled by SCALE)
    var x: i32 = 0;
    var v: i32 = 0;
    var p00: i32 = 4096;
    var p01: i32 = 0;
    var p11: i32 = 1024;
    const q00: i32 = 32;
    const q11: i32 = 16;
    const r_meas: i32 = 2048;

    i = 0;
    while (i < NOBS) : (i += 1) {
        // Predict: x = x + v, P = F P F^T + Q
        x +%= v;
        const np00 = p00 +% 2 *% p01 +% p11 +% q00;
        const np01 = p01 +% p11;
        const np11 = p11 +% q11;

        // Innovation and Kalman gain
        const innov = meas[i] -% x;
        var s_cov = np00 +% r_meas;
        if (s_cov <= 0) s_cov = 1;
        const k0 = @divTrunc(np00 *% SCALE, s_cov);
        const k1 = @divTrunc(np01 *% SCALE, s_cov);

        // Update state & covariance
        x +%= @divTrunc(k0 *% innov, SCALE);
        v +%= @divTrunc(k1 *% innov, SCALE);

        p00 = np00 -% @divTrunc(k0 *% np00, SCALE);
        p01 = np01 -% @divTrunc(k0 *% np01, SCALE);
        p11 = np11 -% @divTrunc(k1 *% np01, SCALE);
        if (p00 < 1) p00 = 1;
        if (p11 < 1) p11 = 1;

        est_pos[i] = x;
    }

    var acc: u32 = 2166136261;
    i = 0;
    while (i < NOBS) : (i += 1) {
        acc = (acc ^ @as(u32, @bitCast(est_pos[i]))) *% 16777619;
    }
    return acc ^ @as(u32, @bitCast(v));
}
