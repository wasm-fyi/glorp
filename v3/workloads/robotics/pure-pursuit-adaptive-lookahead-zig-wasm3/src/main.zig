const std = @import("std");
const pursuit = @import("pursuit.zig");

const DT: f64 = 0.02;
const SIM_STEPS: usize = 2000;

fn fnv1a64(h_in: u64, x: u64) u64 {
    var h = h_in ^ x;
    h *%= 0x100000001b3;
    h ^= h >> 33;
    h *%= 0xff51afd7ed558ccd;
    h ^= h >> 33;
    return h;
}

fn quantize(x: f64) u64 {
    const c = std.math.clamp(x, -200.0, 200.0);
    const q: i64 = @intFromFloat(c * 65536.0);
    return @bitCast(q);
}

fn verifyLookaheadGeometry() bool {
    // 1. Circle intersection along x-axis segment [0, 10] from origin with r=3.5 -> (3.5, 0)
    const hit = pursuit.segmentCircleIntersect(0.0, 0.0, 10.0, 0.0, 0.0, 0.0, 3.5) orelse return false;
    if (@abs(hit.x - 3.5) > 1e-9 or @abs(hit.y) > 1e-9) return false;

    // 2. Pure Pursuit curvature theorem: on a point (lx, ly) with dist L_d, gamma = 2*ly / L_d^2.
    // For R = 5.0m circle centered at (0, 5), point at x=3, y=1 => L_d^2 = 9+1 = 10, gamma = 2/10 = 0.2 = 1/R.
    const gamma_check = (2.0 * 1.0) / (3.0 * 3.0 + 1.0 * 1.0);
    if (@abs(gamma_check - 0.2) > 1e-9) return false;
    return true;
}

export fn benchmark() u64 {
    if (!verifyLookaheadGeometry()) {
        return 0xDEAD000300000001;
    }

    const cfg = pursuit.PursuitConfig{
        .ld_min = 1.6,
        .ld_max = 6.2,
        .kv_speed = 0.42,
        .k_curv = 2.8,
        .wheelbase = 1.85,
        .track_width = 0.85,
        .max_steer = 0.62,
        .v_max = 8.5,
        .curv_speed_gain = 4.2,
    };

    var ring = pursuit.PathRing{};
    ring.buildCircuit(cfg.v_max, cfg.curv_speed_gain);

    var h: u64 = 0xcbf29ce484222325;

    // Pass 1: Ackermann bicycle kinematics with steering actuator lag
    {
        var x = ring.pts[0].x - 0.35;
        var y = ring.pts[0].y - 0.45;
        var yaw = std.math.atan2(ring.pts[1].y - ring.pts[0].y, ring.pts[1].x - ring.pts[0].x) + 0.15;
        var v: f64 = 1.5;
        var steer: f64 = 0.0;
        var hint: usize = 0;
        var max_cte: f64 = 0.0;

        for (0..SIM_STEPS) |step| {
            const out = pursuit.computePursuit(&ring, x, y, yaw, v, hint, cfg);
            hint = out.nearest_idx;
            if (step > 80 and out.cte > max_cte) max_cte = out.cte;

            // 1st-order longitudinal speed + steering servo lag
            v += 2.8 * (out.v_target - v) * DT;
            steer += 8.5 * (out.steer_angle - steer) * DT;

            x += v * std.math.cos(yaw) * DT;
            y += v * std.math.sin(yaw) * DT;
            yaw += (v / cfg.wheelbase) * std.math.tan(steer) * DT;

            if ((step & 7) == 0) {
                h = fnv1a64(h, quantize(x));
                h = fnv1a64(h, quantize(y));
                h = fnv1a64(h, quantize(steer));
                h = fnv1a64(h, quantize(out.ld));
                h = fnv1a64(h, quantize(out.cte));
            }
        }
        if (max_cte > 3.5) return 0xDEAD000300000002;
        h = fnv1a64(h, quantize(max_cte));
    }

    // Pass 2: Differential-drive robot tracking the same curvature-adaptive circuit
    {
        var x = ring.pts[64].x + 0.30;
        var y = ring.pts[64].y - 0.35;
        var yaw = std.math.atan2(ring.pts[65].y - ring.pts[64].y, ring.pts[65].x - ring.pts[64].x) - 0.12;
        var vl: f64 = 1.0;
        var vr: f64 = 1.0;
        var hint: usize = 64;
        var max_cte: f64 = 0.0;

        for (0..SIM_STEPS) |step| {
            const v_cur = 0.5 * (vl + vr);
            const out = pursuit.computePursuit(&ring, x, y, yaw, v_cur, hint, cfg);
            hint = out.nearest_idx;
            if (step > 80 and out.cte > max_cte) max_cte = out.cte;

            vl += 6.0 * (out.v_left - vl) * DT;
            vr += 6.0 * (out.v_right - vr) * DT;

            const v_fwd = 0.5 * (vl + vr);
            const omega = (vr - vl) / cfg.track_width;
            x += v_fwd * std.math.cos(yaw) * DT;
            y += v_fwd * std.math.sin(yaw) * DT;
            yaw += omega * DT;

            if ((step & 7) == 0) {
                h = fnv1a64(h, quantize(x));
                h = fnv1a64(h, quantize(y));
                h = fnv1a64(h, quantize(vl));
                h = fnv1a64(h, quantize(vr));
                h = fnv1a64(h, quantize(out.gamma));
            }
        }
        if (max_cte > 3.5) return 0xDEAD000300000003;
        h = fnv1a64(h, quantize(max_cte));
    }

    return h;
}
