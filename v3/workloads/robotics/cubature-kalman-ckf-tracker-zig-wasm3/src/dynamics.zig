const std = @import("std");

pub const STATE_DIM = 12; // [px, py, pz, vx, vy, vz, wx, wy, wz, bx, by, bz]
pub const MEAS_DIM = 8;   // 2 stations * [range, azimuth, elevation, doppler_range_rate]

pub const RadarStation = struct {
    px: f64,
    py: f64,
    pz: f64,
};

pub const STATIONS = [2]RadarStation{
    .{ .px = -45.0, .py = -25.0, .pz = 4.0 },
    .{ .px = 65.0, .py = -35.0, .pz = 8.0 },
};

pub inline fn wrapAngle(a: f64) f64 {
    var x = a;
    while (x > std.math.pi) x -= 2.0 * std.math.pi;
    while (x < -std.math.pi) x += 2.0 * std.math.pi;
    return x;
}

/// Nonlinear 12-state 3D coordinated-turn + aerodynamic drag + bias process model f(x, dt).
/// State:
///   0..2: position (px, py, pz)
///   3..5: velocity (vx, vy, vz)
///   6..8: angular turn rate vector (wx, wy, wz)
///   9..11: residual acceleration bias (bx, by, bz)
pub fn processModel(x: *const [STATE_DIM]f64, dt: f64) [STATE_DIM]f64 {
    var out: [STATE_DIM]f64 = undefined;

    const px = x[0];
    const py = x[1];
    const pz = x[2];
    const vx = x[3];
    const vy = x[4];
    const vz = x[5];
    const wx = x[6];
    const wy = x[7];
    const wz = x[8];
    const bx = x[9];
    const by = x[10];
    const bz = x[11];

    // Cross product omega x v (Coriolis/centripetal turn acceleration) + quadratic drag + bias
    const speed = @sqrt(vx * vx + vy * vy + vz * vz + 1e-8);
    const drag = 0.0022 * speed;

    const ax = (wy * vz - wz * vy) - drag * vx + bx;
    const ay = (wz * vx - wx * vz) - drag * vy + by;
    const az = (wx * vy - wy * vx) - drag * vz + bz;

    // Velocity-Verlet / midpoint integration
    const vx_mid = vx + 0.5 * dt * ax;
    const vy_mid = vy + 0.5 * dt * ay;
    const vz_mid = vz + 0.5 * dt * az;

    out[0] = px + dt * vx_mid;
    out[1] = py + dt * vy_mid;
    out[2] = pz + dt * vz_mid;

    out[3] = vx + dt * ax;
    out[4] = vy + dt * ay;
    out[5] = vz + dt * az;

    // Turn rates & biases evolve with mild damping
    const w_decay = @exp(-0.08 * dt);
    const b_decay = @exp(-0.04 * dt);
    out[6] = wx * w_decay;
    out[7] = wy * w_decay;
    out[8] = wz * w_decay;
    out[9] = bx * b_decay;
    out[10] = by * b_decay;
    out[11] = bz * b_decay;

    return out;
}

/// Nonlinear 8-D dual-station 3D radar + Doppler range-rate measurement model h(x).
pub fn measurementModel(x: *const [STATE_DIM]f64) [MEAS_DIM]f64 {
    var z: [MEAS_DIM]f64 = undefined;

    for (0..2) |s| {
        const st = STATIONS[s];
        const dx = x[0] - st.px;
        const dy = x[1] - st.py;
        const dz = x[2] - st.pz;

        const r_xy = @sqrt(dx * dx + dy * dy + 1e-8);
        const r = @sqrt(dx * dx + dy * dy + dz * dz + 1e-8);
        const az = std.math.atan2(dy, dx);
        const el = std.math.atan2(dz, r_xy);
        const r_dot = (dx * x[3] + dy * x[4] + dz * x[5]) / r;

        const base = s * 4;
        z[base + 0] = r;
        z[base + 1] = az;
        z[base + 2] = el;
        z[base + 3] = r_dot;
    }

    return z;
}
