const std = @import("std");
const pid = @import("pid.zig");
const plant = @import("plant.zig");

const DT: f64 = 0.001; // 1 kHz servo loop
const TICKS: usize = 2000;

fn fnv1a64(h_in: u64, x: u64) u64 {
    var h = h_in ^ x;
    h *%= 0x100000001b3;
    h ^= h >> 33;
    h *%= 0xff51afd7ed558ccd;
    h ^= h >> 33;
    return h;
}

fn quantize(x: f64) u64 {
    const c = std.math.clamp(x, -100.0, 100.0);
    const q: i64 = @intFromFloat(c * 65536.0);
    return @bitCast(q);
}

fn verifyAntiWindupAndZeroKick() bool {
    // 1. Derivative-on-measurement (c_sp = 0) produces zero derivative kick on setpoint jump
    const cfg = pid.PidConfig{
        .kp = 12.0,
        .ki = 25.0,
        .kd = 0.6,
        .b_sp = 0.6,
        .c_sp = 0.0,
        .tau_d = 0.015,
        .kb = 20.0,
        .u_min = -24.0,
        .u_max = 24.0,
        .dt = DT,
    };
    var st = pid.PidState{};
    _ = st.step(cfg, 0.0, 0.0);
    _ = st.step(cfg, 5.0, 0.0);
    if (@abs(st.last_d) > 1e-12) return false;

    // 2. Prolonged saturation must clamp integrator via back-calculation anti-windup
    var st_aw = pid.PidState{};
    var i: usize = 0;
    while (i < 1500) : (i += 1) {
        _ = st_aw.step(cfg, 10.0, 0.0);
    }
    if (st_aw.sat_ticks < 1400) return false;
    // Without anti-windup, i_term = 25 * 10 * 1.5 = +375.0;
    // With kb=20 back-calculation, equilibrium is i_term = (ki*err_i)/kb + (u_max - p_term) = 12.5 - 48 = -35.5.
    if (st_aw.i_term > 0.0 or @abs(st_aw.i_term - (-35.5)) > 1.0) return false;
    return true;
}

export fn benchmark() u64 {
    if (!verifyAntiWindupAndZeroKick()) {
        return 0xDEAD000200000001;
    }

    const joints = [_]plant.JointParams{
        .{ .inertia = 0.045, .viscous = 0.14, .coulomb = 0.25, .kt_gear = 1.8 }, // Base yaw
        .{ .inertia = 0.065, .viscous = 0.18, .coulomb = 0.35, .kt_gear = 2.1 }, // Shoulder
        .{ .inertia = 0.028, .viscous = 0.09, .coulomb = 0.16, .kt_gear = 1.4 }, // Elbow
        .{ .inertia = 0.012, .viscous = 0.05, .coulomb = 0.08, .kt_gear = 1.0 }, // Wrist
    };

    const pos_cfgs = [_]pid.PidConfig{
        .{ .kp = 8.5, .ki = 2.2, .kd = 0.18, .b_sp = 0.7, .c_sp = 0.0, .tau_d = 0.012, .kb = 12.0, .u_min = -8.0, .u_max = 8.0, .dt = DT },
        .{ .kp = 9.0, .ki = 2.8, .kd = 0.22, .b_sp = 0.65, .c_sp = 0.0, .tau_d = 0.015, .kb = 14.0, .u_min = -7.0, .u_max = 7.0, .dt = DT },
        .{ .kp = 10.5, .ki = 3.2, .kd = 0.14, .b_sp = 0.75, .c_sp = 0.0, .tau_d = 0.010, .kb = 16.0, .u_min = -10.0, .u_max = 10.0, .dt = DT },
        .{ .kp = 12.0, .ki = 4.0, .kd = 0.10, .b_sp = 0.8, .c_sp = 0.0, .tau_d = 0.008, .kb = 18.0, .u_min = -12.0, .u_max = 12.0, .dt = DT },
    };

    const vel_cfgs = [_]pid.PidConfig{
        .{ .kp = 3.8, .ki = 18.0, .kd = 0.04, .b_sp = 0.85, .c_sp = 0.0, .tau_d = 0.006, .kb = 25.0, .u_min = -24.0, .u_max = 24.0, .dt = DT },
        .{ .kp = 4.5, .ki = 22.0, .kd = 0.05, .b_sp = 0.80, .c_sp = 0.0, .tau_d = 0.007, .kb = 24.0, .u_min = -24.0, .u_max = 24.0, .dt = DT },
        .{ .kp = 3.2, .ki = 15.0, .kd = 0.03, .b_sp = 0.85, .c_sp = 0.0, .tau_d = 0.005, .kb = 28.0, .u_min = -20.0, .u_max = 20.0, .dt = DT },
        .{ .kp = 2.6, .ki = 14.0, .kd = 0.02, .b_sp = 0.90, .c_sp = 0.0, .tau_d = 0.004, .kb = 30.0, .u_min = -18.0, .u_max = 18.0, .dt = DT },
    };

    var h: u64 = 0xcbf29ce484222325;

    for (0..4) |j_idx| {
        var j_state = plant.JointState{};
        var pos_pid = pid.PidState{};
        var vel_pid = pid.PidState{};
        var iae: f64 = 0.0;

        for (0..TICKS) |tick| {
            const t = @as(f64, @floatFromInt(tick)) * DT;
            // Multi-phase reference: large slewing step (hits saturation) + sinusoidal tracking + chirp
            const ref_pos = if (tick < 500)
                2.2
            else if (tick < 1100)
                1.2 + 0.9 * std.math.sin(2.0 * std.math.pi * 1.4 * (t - 0.5))
            else if (tick < 1550)
                -1.1
            else
                -1.1 + 0.6 * std.math.sin(2.0 * std.math.pi * (0.8 + 2.5 * (t - 1.55)) * (t - 1.55));

            // External disturbance torque step + sensor measurement ripple
            const load_tq = if (tick >= 750 and tick < 950)
                1.4
            else if (tick >= 1350 and tick < 1500)
                -1.1
            else
                0.25 * std.math.sin(2.0 * std.math.pi * 3.0 * t);

            const meas_noise = 0.0008 * std.math.sin(@as(f64, @floatFromInt(tick * 17 + j_idx * 5)));

            const vel_cmd = pos_pid.step(pos_cfgs[j_idx], ref_pos, j_state.pos + meas_noise);
            const volt_cmd = vel_pid.step(vel_cfgs[j_idx], vel_cmd, j_state.vel + meas_noise * 4.0);
            j_state.step(joints[j_idx], volt_cmd, load_tq, DT);

            iae += @abs(ref_pos - j_state.pos) * DT;

            if ((tick & 7) == 0) {
                h = fnv1a64(h, quantize(j_state.pos));
                h = fnv1a64(h, quantize(j_state.vel));
                h = fnv1a64(h, quantize(vel_pid.last_u_sat));
                h = fnv1a64(h, quantize(vel_pid.last_d));
                h = fnv1a64(h, quantize(vel_pid.i_term));
            }
        }

        h = fnv1a64(h, quantize(iae));
        h = fnv1a64(h, pos_pid.sat_ticks);
        h = fnv1a64(h, vel_pid.sat_ticks);
    }

    return h;
}
