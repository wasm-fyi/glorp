const std = @import("std");
const la = @import("linalg.zig");

pub const Vec4 = la.Vec4;
pub const Mat3 = la.Mat3;

pub const Pose = struct {
    t: Vec4, // [x, y, z, 0] in meters
    r: Mat3, // platform-to-base rotation
};

pub const HexapodGeometry = struct {
    base_anchors: [6]Vec4,     // a_i in base frame
    plat_anchors: [6]Vec4,     // b_i in platform body frame
    min_stroke: f64,
    max_stroke: f64,
};

pub const IkResult = struct {
    lengths: [6]f64,
    dirs: [6]Vec4,
    inv_jac_det: f64,
    in_bounds: bool,
};

pub const FkResult = struct {
    pose: Pose,
    iterations: u32,
    residual: f64,
    converged: bool,
};

/// Build symmetric 6-UPS flight-simulator Stewart-Gough geometry.
pub fn initFlightSimHexapod() HexapodGeometry {
    const r_base: f64 = 1.45;
    const r_plat: f64 = 0.95;
    const sep_base: f64 = 18.0 * std.math.pi / 180.0;
    const sep_plat: f64 = 14.0 * std.math.pi / 180.0;

    var geom: HexapodGeometry = undefined;
    geom.min_stroke = 1.05;
    geom.max_stroke = 2.15;

    // Pair centers at 0, 120, 240 deg on base; rotated by 60 deg on upper platform
    for (0..3) |pair| {
        const th_b = @as(f64, @floatFromInt(pair)) * (2.0 * std.math.pi / 3.0);
        const th_p = th_b + (std.math.pi / 3.0);

        const ab0 = th_b - sep_base;
        const ab1 = th_b + sep_base;
        geom.base_anchors[pair * 2 + 0] = la.vec3(r_base * @cos(ab0), r_base * @sin(ab0), 0.0);
        geom.base_anchors[pair * 2 + 1] = la.vec3(r_base * @cos(ab1), r_base * @sin(ab1), 0.0);

        // Pair upper anchors across adjacent base pairs (standard 6-UPS hexapod cross-bracing)
        const ap_prev = th_p - (std.math.pi / 3.0) + sep_plat;
        const ap_next = th_p - sep_plat;
        const idx0 = (pair * 2 + 0);
        const idx1 = (pair * 2 + 1);
        geom.plat_anchors[idx0] = la.vec3(r_plat * @cos(ap_prev), r_plat * @sin(ap_prev), 0.0);
        geom.plat_anchors[idx1] = la.vec3(r_plat * @cos(ap_next), r_plat * @sin(ap_next), 0.0);
    }

    return geom;
}

/// Analytical Inverse Kinematics + 6x6 inverse velocity Jacobian determinant.
pub fn inverseKinematics(geom: *const HexapodGeometry, pose: Pose) IkResult {
    var res: IkResult = undefined;
    res.in_bounds = true;

    var j_inv: [6][6]f64 = undefined;
    for (0..6) |i| {
        const r_body = pose.r.mulVec(geom.plat_anchors[i]);
        const p_i = pose.t + r_body;
        const leg_vec = p_i - geom.base_anchors[i];
        const len = la.norm3(leg_vec);
        const u_i = if (len > 1e-9) leg_vec / @as(Vec4, @splat(len)) else la.vec3(0.0, 0.0, 1.0);

        res.lengths[i] = len;
        res.dirs[i] = u_i;
        if (len < geom.min_stroke or len > geom.max_stroke) {
            res.in_bounds = false;
        }

        const r_cross_u = la.cross3(r_body, u_i);
        j_inv[i][0] = u_i[0];
        j_inv[i][1] = u_i[1];
        j_inv[i][2] = u_i[2];
        j_inv[i][3] = r_cross_u[0];
        j_inv[i][4] = r_cross_u[1];
        j_inv[i][5] = r_cross_u[2];
    }

    var dummy_x: [6]f64 = undefined;
    const dummy_b = [6]f64{ 0.0, 0.0, 1.0, 0.0, 0.0, 0.0 };
    res.inv_jac_det = la.solveLinear6x6(&j_inv, &dummy_b, &dummy_x);
    return res;
}

/// 6x6 Newton-Raphson Forward Kinematics solving f_i(t, R) = ||t + R*b_i - a_i||^2 - L_i^2 = 0
/// with exact SE(3) left-perturbation Jacobian J_i = 2 * [l_i^T, (R*b_i x l_i)^T].
pub fn forwardKinematicsNewton(
    geom: *const HexapodGeometry,
    target_lengths: *const [6]f64,
    initial_guess: Pose,
) FkResult {
    var pose = initial_guess;
    var iter: u32 = 0;
    var max_res: f64 = 1e9;

    while (iter < 18) : (iter += 1) {
        var jac: [6][6]f64 = undefined;
        var neg_f: [6]f64 = undefined;
        max_res = 0.0;

        for (0..6) |i| {
            const r_body = pose.r.mulVec(geom.plat_anchors[i]);
            const p_i = pose.t + r_body;
            const leg = p_i - geom.base_anchors[i];
            const len2 = la.normSq3(leg);
            const tgt2 = target_lengths[i] * target_lengths[i];
            const err = len2 - tgt2;
            const abs_err = @abs(err);
            if (abs_err > max_res) max_res = abs_err;

            neg_f[i] = -err;
            const r_cross_l = la.cross3(r_body, leg);
            jac[i][0] = 2.0 * leg[0];
            jac[i][1] = 2.0 * leg[1];
            jac[i][2] = 2.0 * leg[2];
            jac[i][3] = 2.0 * r_cross_l[0];
            jac[i][4] = 2.0 * r_cross_l[1];
            jac[i][5] = 2.0 * r_cross_l[2];
        }

        if (max_res < 1e-11) {
            return .{
                .pose = pose,
                .iterations = iter,
                .residual = max_res,
                .converged = true,
            };
        }

        var delta: [6]f64 = undefined;
        const det = la.solveLinear6x6(&jac, &neg_f, &delta);
        if (@abs(det) < 1e-14) {
            return .{
                .pose = pose,
                .iterations = iter,
                .residual = max_res,
                .converged = false,
            };
        }

        pose.t += la.vec3(delta[0], delta[1], delta[2]);
        const d_rot = Mat3.expSO3(la.vec3(delta[3], delta[4], delta[5]));
        pose.r = d_rot.mul(pose.r);
    }

    return .{
        .pose = pose,
        .iterations = iter,
        .residual = max_res,
        .converged = max_res < 1e-8,
    };
}
