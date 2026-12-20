module fabrik;

import math3d;

extern(C) @nogc nothrow:

enum uint MAX_JOINTS = 16;

// Aristidou-Lasenby 4-quadrant elliptical rotational cone limit (radians in (0, PI/2]).
struct ConeLimit {
    bool active;
    double theta1; // +u half-angle
    double theta2; // +v half-angle
    double theta3; // -u half-angle
    double theta4; // -v half-angle
}

struct FabrikChain {
    uint num_joints;
    Vec3[MAX_JOINTS] joints;
    double[MAX_JOINTS] bone_len;     // bone_len[i] = |joints[i+1] - joints[i]|
    ConeLimit[MAX_JOINTS] cones;     // cone constraint at joint i for outgoing bone i
    Vec3 base_axis;                  // nominal forward axis at root joint 0
    double total_len;
}

void chain_init(FabrikChain* c, uint num_joints, Vec3 base_pos, Vec3 base_axis) {
    if (num_joints < 2) num_joints = 2;
    if (num_joints > MAX_JOINTS) num_joints = MAX_JOINTS;
    c.num_joints = num_joints;
    c.base_axis = v3_norm(base_axis, v3_make(0.0, 0.0, 1.0));
    c.total_len = 0.0;
    for (uint i = 0; i < MAX_JOINTS; i++) {
        c.joints[i] = base_pos;
        c.bone_len[i] = 0.0;
        c.cones[i].active = false;
        c.cones[i].theta1 = HALF_PI;
        c.cones[i].theta2 = HALF_PI;
        c.cones[i].theta3 = HALF_PI;
        c.cones[i].theta4 = HALF_PI;
    }
}

void chain_set_joint(FabrikChain* c, uint idx, Vec3 pos) {
    if (idx < c.num_joints) {
        c.joints[idx] = pos;
    }
}

void chain_set_cone(FabrikChain* c, uint idx, double t1, double t2, double t3, double t4) {
    if (idx < c.num_joints - 1) {
        c.cones[idx].active = true;
        c.cones[idx].theta1 = m_clamp(t1, 0.05, HALF_PI - 0.01);
        c.cones[idx].theta2 = m_clamp(t2, 0.05, HALF_PI - 0.01);
        c.cones[idx].theta3 = m_clamp(t3, 0.05, HALF_PI - 0.01);
        c.cones[idx].theta4 = m_clamp(t4, 0.05, HALF_PI - 0.01);
    }
}

void chain_finalize_lengths(FabrikChain* c) {
    c.total_len = 0.0;
    for (uint i = 0; i + 1 < c.num_joints; i++) {
        double l = v3_dist(c.joints[i + 1], c.joints[i]);
        c.bone_len[i] = l;
        c.total_len += l;
    }
}

// Project candidate child position `p_next` onto the 4-quadrant elliptical cone
// anchored at `p_curr` along unit axis `L_dir`, preserving exact bone length `bone_len`.
private Vec3 constrain_to_cone(
    Vec3 p_curr,
    Vec3 p_next,
    Vec3 L_dir,
    double bone_len,
    const ConeLimit* cone
) {
    if (!cone.active) {
        Vec3 dir = v3_norm(v3_sub(p_next, p_curr), L_dir);
        return v3_add(p_curr, v3_scale(dir, bone_len));
    }

    Vec3 d = v3_sub(p_next, p_curr);
    double proj_s = v3_dot(d, L_dir);

    // Closest point O on the line L at distance S along L_dir
    Vec3 u_axis, v_axis;
    build_ortho_basis(L_dir, &u_axis, &v_axis);

    double x_off = v3_dot(d, u_axis);
    double y_off = v3_dot(d, v_axis);

    // If behind the joint plane (proj_s <= 0), reflect/clamp onto forward cone rim
    double s_eff = proj_s > 1e-6 ? proj_s : 1e-6;

    // Select quadrant semi-axes of the ellipse at distance s_eff
    double rx = s_eff * m_tan(x_off >= 0.0 ? cone.theta1 : cone.theta3);
    double ry = s_eff * m_tan(y_off >= 0.0 ? cone.theta2 : cone.theta4);
    if (rx < 1e-9) rx = 1e-9;
    if (ry < 1e-9) ry = 1e-9;

    double norm_e = (x_off / rx) * (x_off / rx) + (y_off / ry) * (y_off / ry);
    if (proj_s > 0.0 && norm_e <= 1.0) {
        // Inside cone: preserve exact bone length along d
        Vec3 dir = v3_norm(d, L_dir);
        return v3_add(p_curr, v3_scale(dir, bone_len));
    }

    // Outside cone: project onto ellipse boundary (x/rx, y/ry) / sqrt(norm_e)
    double scale = 1.0 / m_sqrt(norm_e > 1e-18 ? norm_e : 1e-18);
    double cx = x_off * scale;
    double cy = y_off * scale;
    Vec3 clamped_vec = v3_add(
        v3_scale(L_dir, s_eff),
        v3_add(v3_scale(u_axis, cx), v3_scale(v_axis, cy))
    );
    Vec3 dir = v3_norm(clamped_vec, L_dir);
    return v3_add(p_curr, v3_scale(dir, bone_len));
}

// Execute Aristidou-Lasenby FABRIK solver for up to `max_iters` until `tol` is reached.
// Returns iterations executed.
uint fabrik_solve(FabrikChain* c, Vec3 target, double tol, uint max_iters) {
    uint n = c.num_joints;
    if (n < 2) return 0;

    Vec3 base_pos = c.joints[0];
    double dist_to_target = v3_dist(base_pos, target);

    // Unreachable target without active cones: direct straight-line stretch
    bool has_cones = false;
    for (uint i = 0; i + 1 < n; i++) {
        if (c.cones[i].active) { has_cones = true; break; }
    }

    if (!has_cones && dist_to_target >= c.total_len - 1e-9) {
        Vec3 dir = v3_norm(v3_sub(target, base_pos), c.base_axis);
        for (uint i = 0; i + 1 < n; i++) {
            c.joints[i + 1] = v3_add(c.joints[i], v3_scale(dir, c.bone_len[i]));
        }
        return 1;
    }

    uint iters = 0;
    double dif = v3_dist(c.joints[n - 1], target);

    while (dif > tol && iters < max_iters) {
        // Stage 1: Forward reaching (end-effector -> root)
        c.joints[n - 1] = target;
        for (int i = cast(int)n - 2; i >= 0; i--) {
            uint ui = cast(uint)i;
            double r = v3_dist(c.joints[ui + 1], c.joints[ui]);
            double lambda = (r > 1e-12) ? (c.bone_len[ui] / r) : 0.0;
            if (r <= 1e-12) {
                c.joints[ui] = v3_sub(c.joints[ui + 1], v3_scale(c.base_axis, c.bone_len[ui]));
            } else {
                c.joints[ui] = v3_add(
                    v3_scale(c.joints[ui + 1], 1.0 - lambda),
                    v3_scale(c.joints[ui], lambda)
                );
            }
        }

        // Stage 2: Backward reaching (root -> end-effector) with cone constraints
        c.joints[0] = base_pos;
        for (uint i = 0; i + 1 < n; i++) {
            Vec3 parent_dir = (i == 0)
                ? c.base_axis
                : v3_norm(v3_sub(c.joints[i], c.joints[i - 1]), c.base_axis);

            c.joints[i + 1] = constrain_to_cone(
                c.joints[i],
                c.joints[i + 1],
                parent_dir,
                c.bone_len[i],
                &c.cones[i]
            );
        }

        iters++;
        double new_dif = v3_dist(c.joints[n - 1], target);
        // Stop early if constrained reach plateaued
        if (has_cones && m_fabs(new_dif - dif) < 1e-7 && iters >= 8) {
            dif = new_dif;
            break;
        }
        dif = new_dif;
    }

    return iters;
}
