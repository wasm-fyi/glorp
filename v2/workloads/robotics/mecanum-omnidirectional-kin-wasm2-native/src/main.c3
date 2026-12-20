module main;

import mecanum;
import odometry;

fn ulong fnv1a64_u32(ulong h, uint v) {
    for (uint s = 0; s < 32; s += 8) {
        h ^= (ulong)((v >> s) & 0xFF);
        h *= 1099511628211;
    }
    return h;
}

fn uint quant_f64(double x, double scale) {
    if (x > 1e5) x = 1e5;
    if (x < -1e5) x = -1e5;
    long q = (long)(x * scale);
    return (uint)(q & 0xFFFFFFFF);
}

fn bool verify_mecanum_invariants() {
    MecanumKinematics kin;
    mecanum::kin_init(&kin, 0.0762, 0.24, 0.21, 28.0);

    // 1. Verify exact Moore-Penrose pseudoinverse identity J^+ * J == I_3
    for (uint r = 0; r < 3; r++) {
        for (uint c = 0; c < 3; c++) {
            double acc = 0.0;
            for (uint k = 0; k < 4; k++) {
                acc += kin.j_pinv[r][k] * kin.j_ik[k][c];
            }
            double expected = (r == c) ? 1.0 : 0.0;
            if (mecanum::m_fabs(acc - expected) > 1e-12) return false;
        }
    }

    // 2. Pure strafe (+vy) sign pattern: [-w, +w, +w, -w] and zero slip residual
    WheelSpeeds ws_strafe = mecanum::kin_ik(&kin, (Twist2D) { 0.0, 0.85, 0.0 });
    if (!(ws_strafe.fl < 0.0 && ws_strafe.fr > 0.0 && ws_strafe.rl > 0.0 && ws_strafe.rr < 0.0)) return false;
    if (mecanum::m_fabs(mecanum::kin_slip_residual(&kin, ws_strafe)) > 1e-12) return false;

    // 3. Pure CCW rotation (+omega) sign pattern: [-w, +w, -w, +w] and zero slip residual
    WheelSpeeds ws_rot = mecanum::kin_ik(&kin, (Twist2D) { 0.0, 0.0, 1.4 });
    if (!(ws_rot.fl < 0.0 && ws_rot.fr > 0.0 && ws_rot.rl < 0.0 && ws_rot.rr > 0.0)) return false;
    if (mecanum::m_fabs(mecanum::kin_slip_residual(&kin, ws_rot)) > 1e-12) return false;

    // 4. Desaturation preserves twist direction when wheel limits are exceeded
    Twist2D fast_cmd = { 2.5, -1.8, 3.2 };
    WheelSpeeds ws_sat = mecanum::kin_desaturate(&kin, mecanum::kin_ik(&kin, fast_cmd));
    Twist2D t_sat = mecanum::kin_fk(&kin, ws_sat);
    // Direction ratios must match fast_cmd
    if (mecanum::m_fabs(t_sat.vx * fast_cmd.vy - t_sat.vy * fast_cmd.vx) > 1e-9) return false;
    if (mecanum::m_fabs(t_sat.vx * fast_cmd.omega - t_sat.omega * fast_cmd.vx) > 1e-9) return false;

    // 5. FK(IK(t)) round-trip identity and zero nullspace residual for arbitrary twist
    WheelSpeeds ws_arb = mecanum::kin_ik(&kin, fast_cmd);
    if (mecanum::m_fabs(mecanum::kin_slip_residual(&kin, ws_arb)) > 1e-12) return false;
    Twist2D round = mecanum::kin_fk(&kin, ws_arb);
    if (mecanum::m_fabs(round.vx - fast_cmd.vx) > 1e-12) return false;
    if (mecanum::m_fabs(round.vy - fast_cmd.vy) > 1e-12) return false;
    if (mecanum::m_fabs(round.omega - fast_cmd.omega) > 1e-12) return false;

    return true;
}

fn ulong hash_step(ulong h, WheelSpeeds w, Twist2D fk_t, Pose2D p, double slip) {
    h = fnv1a64_u32(h, quant_f64(w.fl, 4096.0));
    h = fnv1a64_u32(h, quant_f64(w.fr, 4096.0));
    h = fnv1a64_u32(h, quant_f64(w.rl, 4096.0));
    h = fnv1a64_u32(h, quant_f64(w.rr, 4096.0));
    h = fnv1a64_u32(h, quant_f64(fk_t.vx, 16384.0));
    h = fnv1a64_u32(h, quant_f64(fk_t.vy, 16384.0));
    h = fnv1a64_u32(h, quant_f64(fk_t.omega, 16384.0));
    h = fnv1a64_u32(h, quant_f64(p.x, 16384.0));
    h = fnv1a64_u32(h, quant_f64(p.y, 16384.0));
    h = fnv1a64_u32(h, quant_f64(p.theta, 16384.0));
    h = fnv1a64_u32(h, quant_f64(slip, 16384.0));
    return h;
}

fn ulong benchmark() @export("benchmark") {
    if (!verify_mecanum_invariants()) return 0xDEAD0001;

    ulong checksum = 14695981039346656037;

    MecanumKinematics kin;
    Pose2D pose;

    // Episode 1: Compact warehouse AMR executing holonomic figure-8 with continuous heading spin
    mecanum::kin_init(&kin, 0.0762, 0.24, 0.21, 24.0);
    pose = (Pose2D) { 0.0, 0.0, 0.0 };
    double dt = 0.01;

    for (uint k = 0; k < 1000; k++) {
        double t = (double)k * dt;
        Twist2D world_cmd = {
            1.45 * odometry::odom_cos(0.65 * t),
            1.15 * odometry::odom_cos(1.30 * t),
            0.85 * odometry::odom_sin(0.45 * t),
        };
        Twist2D body_cmd = odometry::world_to_body_twist(pose.theta, world_cmd);
        WheelSpeeds ws = mecanum::kin_desaturate(&kin, mecanum::kin_ik(&kin, body_cmd));

        // Simulate realistic encoder slip on rear-left wheel during aggressive turns
        WheelSpeeds enc = ws;
        if (k >= 350 && k < 550) enc.rl *= 0.88;

        Twist2D est_twist = mecanum::kin_fk(&kin, enc);
        double slip = mecanum::kin_slip_residual(&kin, enc);
        odometry::pose_integrate_twist(&pose, est_twist, dt);

        if ((k & 3u) == 0u) {
            checksum = hash_step(checksum, ws, est_twist, pose, slip);
        }
    }

    // Episode 2: Wide-track factory AGV diagonal docking + saturation recovery
    mecanum::kin_init(&kin, 0.125, 0.52, 0.38, 18.0);
    pose = (Pose2D) { -1.2, 0.8, 0.4 };

    for (uint k = 0; k < 800; k++) {
        double t = (double)k * dt;
        Twist2D world_cmd = {
            1.8 * odometry::odom_sin(0.9 * t) + 0.6,
           -1.3 * odometry::odom_cos(0.7 * t),
            1.2 * odometry::odom_cos(0.5 * t),
        };
        Twist2D body_cmd = odometry::world_to_body_twist(pose.theta, world_cmd);
        WheelSpeeds ws = mecanum::kin_desaturate(&kin, mecanum::kin_ik(&kin, body_cmd));
        WheelSpeeds enc = ws;
        if ((k & 15u) < 4u) {
            enc.fr *= 0.94;
            enc.rr *= 1.03;
        }
        Twist2D est_twist = mecanum::kin_fk(&kin, enc);
        double slip = mecanum::kin_slip_residual(&kin, enc);
        odometry::pose_integrate_twist(&pose, est_twist, dt);

        if ((k & 3u) == 0u) {
            checksum = hash_step(checksum, ws, est_twist, pose, slip);
        }
    }

    return checksum;
}
