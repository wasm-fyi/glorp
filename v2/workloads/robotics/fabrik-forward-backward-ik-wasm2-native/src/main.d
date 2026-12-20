module main;

import math3d;
import fabrik;

extern(C) @nogc nothrow:

private ulong fnv1a64_u32(ulong h, uint v) {
    for (uint s = 0; s < 32; s += 8) {
        h ^= (v >> s) & 0xFFu;
        h *= 1099511628211UL;
    }
    return h;
}

private uint quantize_coord(double x) {
    double c = m_clamp(x, -100.0, 100.0);
    long q = cast(long)(c * 65536.0);
    return cast(uint)(q & 0xFFFFFFFFL);
}

private bool check_bone_lengths(const FabrikChain* c, double eps) {
    for (uint i = 0; i + 1 < c.num_joints; i++) {
        double actual = v3_dist(c.joints[i + 1], c.joints[i]);
        if (m_fabs(actual - c.bone_len[i]) > eps) return false;
    }
    return true;
}

private bool verify_fabrik_invariants() {
    // 1. Unreachable target without cones must stretch straight with exact bone lengths
    FabrikChain c1;
    chain_init(&c1, 6, v3_make(0.0, 0.0, 0.0), v3_make(0.0, 1.0, 0.0));
    for (uint i = 0; i < 6; i++) {
        chain_set_joint(&c1, i, v3_make(0.0, cast(double)i * 1.2, 0.0));
    }
    chain_finalize_lengths(&c1);
    Vec3 far_target = v3_make(12.0, 15.0, -8.0);
    fabrik_solve(&c1, far_target, 1e-4, 32);
    if (!check_bone_lengths(&c1, 1e-6)) return false;

    Vec3 dir_expected = v3_norm(far_target, v3_make(0.0, 1.0, 0.0));
    Vec3 dir_actual = v3_norm(v3_sub(c1.joints[5], c1.joints[0]), v3_make(0.0, 1.0, 0.0));
    if (v3_dist(dir_expected, dir_actual) > 1e-6) return false;

    // 2. Reachable 6-DOF chain must converge within tolerance and preserve bone lengths
    Vec3 near_target = v3_make(2.4, 3.1, -1.6);
    fabrik_solve(&c1, near_target, 1e-4, 64);
    if (!check_bone_lengths(&c1, 1e-6)) return false;
    if (v3_dist(c1.joints[5], near_target) > 1e-3) return false;

    // 3. Constrained 4-joint chain with tight 25 deg cones must honor angular bounds
    FabrikChain c2;
    chain_init(&c2, 5, v3_make(0.0, 0.0, 0.0), v3_make(0.0, 0.0, 1.0));
    for (uint i = 0; i < 5; i++) {
        chain_set_joint(&c2, i, v3_make(0.0, 0.0, cast(double)i));
    }
    chain_finalize_lengths(&c2);
    for (uint i = 0; i < 4; i++) {
        chain_set_cone(&c2, i, 0.44, 0.44, 0.44, 0.44);
    }
    fabrik_solve(&c2, v3_make(3.5, 0.0, 0.5), 1e-4, 48);
    if (!check_bone_lengths(&c2, 1e-6)) return false;
    // Joint 0->1 angle from base_axis (0,0,1) must not exceed ~0.44 rad (cos >= cos(0.45))
    Vec3 d0 = v3_norm(v3_sub(c2.joints[1], c2.joints[0]), v3_make(0.0, 0.0, 1.0));
    if (v3_dot(d0, c2.base_axis) < m_cos(0.45)) return false;

    return true;
}

private ulong hash_chain(ulong h, const FabrikChain* c, uint iters) {
    h = fnv1a64_u32(h, iters);
    for (uint i = 0; i < c.num_joints; i++) {
        h = fnv1a64_u32(h, quantize_coord(c.joints[i].x));
        h = fnv1a64_u32(h, quantize_coord(c.joints[i].y));
        h = fnv1a64_u32(h, quantize_coord(c.joints[i].z));
    }
    return h;
}

ulong benchmark() {
    if (!verify_fabrik_invariants()) return 0xDEAD0001UL;

    ulong checksum = 14695981039346656037UL;

    // Scenario 1: 6-DOF industrial manipulator arm tracing a 3D helical weld seam
    FabrikChain arm6;
    chain_init(&arm6, 7, v3_make(0.0, 0.0, 0.0), v3_make(0.0, 0.0, 1.0));
    double[6] arm6_lens = [0.65, 1.15, 1.05, 0.75, 0.55, 0.35];
    double z_acc = 0.0;
    for (uint i = 0; i < 6; i++) {
        z_acc += arm6_lens[i];
        chain_set_joint(&arm6, i + 1, v3_make(0.0, 0.0, z_acc));
    }
    chain_finalize_lengths(&arm6);
    chain_set_cone(&arm6, 0, 0.75, 0.75, 0.75, 0.75);
    chain_set_cone(&arm6, 1, 1.15, 0.85, 1.15, 0.85);
    chain_set_cone(&arm6, 2, 1.25, 0.95, 1.10, 0.95);
    chain_set_cone(&arm6, 3, 1.05, 1.05, 1.05, 1.05);
    chain_set_cone(&arm6, 4, 0.90, 0.70, 0.90, 0.70);

    for (uint step = 0; step < 80; step++) {
        double u = cast(double)step / 79.0;
        double ang = u * TWO_PI * 2.5;
        double rad = 1.6 + 0.8 * m_sin(u * PI);
        Vec3 target = v3_make(
            rad * m_cos(ang),
            rad * m_sin(ang),
            1.4 + 1.8 * u
        );
        uint iters = fabrik_solve(&arm6, target, 1e-4, 36);
        if (!check_bone_lengths(&arm6, 1e-5)) return 0xDEAD0002UL;
        checksum = hash_chain(checksum, &arm6, iters);
    }

    // Scenario 2: 10-DOF continuum / snake manipulator with tight asymmetric cone limits
    FabrikChain snake;
    chain_init(&snake, 11, v3_make(0.0, 0.0, 0.0), v3_make(1.0, 0.0, 0.0));
    for (uint i = 1; i <= 10; i++) {
        chain_set_joint(&snake, i, v3_make(cast(double)i * 0.45, 0.0, 0.0));
    }
    chain_finalize_lengths(&snake);
    for (uint i = 0; i < 10; i++) {
        chain_set_cone(&snake, i, 0.58, 0.42, 0.52, 0.42);
    }

    for (uint step = 0; step < 64; step++) {
        double u = cast(double)step / 63.0;
        Vec3 target = v3_make(
            2.4 + 1.1 * m_cos(u * TWO_PI),
            1.7 * m_sin(u * TWO_PI * 1.5),
            1.3 * m_sin(u * PI)
        );
        uint iters = fabrik_solve(&snake, target, 2e-4, 40);
        if (!check_bone_lengths(&snake, 1e-5)) return 0xDEAD0003UL;
        checksum = hash_chain(checksum, &snake, iters);
    }

    // Scenario 3: 8-DOF unconstrained pick-and-place reach including boundary targets
    FabrikChain arm8;
    chain_init(&arm8, 9, v3_make(-0.5, 0.2, 0.0), v3_make(0.0, 1.0, 0.0));
    for (uint i = 1; i <= 8; i++) {
        double seg = 0.85 - 0.05 * cast(double)(i - 1);
        Vec3 prev = arm8.joints[i - 1];
        chain_set_joint(&arm8, i, v3_make(prev.x, prev.y + seg, prev.z));
    }
    chain_finalize_lengths(&arm8);

    for (uint step = 0; step < 64; step++) {
        double u = cast(double)step / 63.0;
        double s = (step & 1) == 0 ? 1.0 : -1.0;
        Vec3 target = v3_make(
            s * (1.2 + 2.5 * u),
            0.8 + 3.2 * m_cos(u * PI * 0.7),
            1.9 * m_sin(u * TWO_PI * 2.0)
        );
        uint iters = fabrik_solve(&arm8, target, 1e-4, 32);
        if (!check_bone_lengths(&arm8, 1e-5)) return 0xDEAD0004UL;
        checksum = hash_chain(checksum, &arm8, iters);
    }

    return checksum;
}
