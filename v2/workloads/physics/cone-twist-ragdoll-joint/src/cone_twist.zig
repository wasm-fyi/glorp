const std = @import("std");
const qm = @import("quat_simd.zig");
const Vec4 = qm.Vec4;
const Quat = qm.Quat;

pub const RigidLimb = struct {
    pos: Vec4,
    vel: Vec4,
    rot: Quat,
    ang_vel: Vec4,
    inv_mass: f32,
    inv_inertia_local: Vec4, // diagonal in body frame
    radius: f32,
    half_len: f32,
};

pub const ConeTwistJoint = struct {
    body_a: usize,
    body_b: usize,
    local_anchor_a: Vec4,
    local_anchor_b: Vec4,
    frame_a: Quat,
    frame_b: Quat,
    swing_span_y: f32, // half-cone angle around local Y
    swing_span_z: f32, // half-cone angle around local Z
    twist_span: f32,   // half-twist angle around local X
    damping: f32,
    motor_target_twist: f32,
    motor_strength: f32,
    accum_swing_imp: f32,
    accum_twist_imp: f32,
};

/// Projects (sy, sz) onto ellipse (sy/ay)^2 + (sz/az)^2 = 1 via 4 Newton iterations.
pub fn projectOntoEllipse(sy: f32, sz: f32, ay: f32, az: f32) struct { py: f32, pz: f32 } {
    const x = @abs(sy);
    const y = @abs(sz);
    const a2 = ay * ay;
    const b2 = az * az;

    var t: f32 = @max(ay * (x - ay), az * (y - az));
    if (t < 0.0) t = 0.0;

    const ax = ay * x;
    const bz = az * y;

    for (0..4) |_| {
        const da = t + a2;
        const db = t + b2;
        const p = ax / da;
        const q = bz / db;
        const f = p * p + q * q - 1.0;
        const df = -2.0 * (p * p / da + q * q / db);
        if (df < -1e-12) {
            t = @max(0.0, t - f / df);
        }
    }

    const px = (a2 * x) / (t + a2);
    const pz = (b2 * y) / (t + b2);
    return .{
        .py = if (sy >= 0.0) px else -px,
        .pz = if (sz >= 0.0) pz else -pz,
    };
}

fn worldInvInertiaAlong(limb: *const RigidLimb, world_axis: Vec4) f32 {
    const local_axis = limb.rot.conj().rotateVec(world_axis);
    const weighted = local_axis * limb.inv_inertia_local;
    return qm.dot3(local_axis, weighted);
}

fn applyAngularImpulse(limb: *RigidLimb, world_imp: Vec4) void {
    if (limb.inv_mass <= 0.0) return;
    const local_imp = limb.rot.conj().rotateVec(world_imp);
    const local_dw = local_imp * limb.inv_inertia_local;
    limb.ang_vel += limb.rot.rotateVec(local_dw);
}

fn applyLinearAndAngularImpulse(limb: *RigidLimb, world_imp: Vec4, r: Vec4, sign: f32) void {
    if (limb.inv_mass <= 0.0) return;
    const imp = world_imp * qm.splat3(sign);
    limb.vel += imp * qm.splat3(limb.inv_mass);
    const torq = qm.cross3(r, imp);
    applyAngularImpulse(limb, torq);
}

pub fn solveConeTwistJoint(limbs: []RigidLimb, joint: *ConeTwistJoint, dt: f32) void {
    var A = &limbs[joint.body_a];
    var B = &limbs[joint.body_b];
    const inv_dt = 1.0 / dt;

    // 1. Positional Ball-and-Socket Anchor Constraint (3-DOF)
    const rA = A.rot.rotateVec(joint.local_anchor_a);
    const rB = B.rot.rotateVec(joint.local_anchor_b);
    const pA = A.pos + rA;
    const pB = B.pos + rB;
    const pos_err = pB - pA;

    const vA = A.vel + qm.cross3(A.ang_vel, rA);
    const vB = B.vel + qm.cross3(B.ang_vel, rB);
    const rel_v = vB - vA;

    // Solve each world axis (X, Y, Z) with Baumgarte stabilization
    const axes = [3]Vec4{
        qm.vec3(1, 0, 0),
        qm.vec3(0, 1, 0),
        qm.vec3(0, 0, 1),
    };
    for (axes) |ax| {
        const c_vel = qm.dot3(rel_v, ax) + 0.25 * inv_dt * qm.dot3(pos_err, ax);
        const rnA = qm.cross3(rA, ax);
        const rnB = qm.cross3(rB, ax);
        const eff = A.inv_mass + B.inv_mass + worldInvInertiaAlong(A, rnA) + worldInvInertiaAlong(B, rnB);
        if (eff > 1e-8) {
            const imp = ax * qm.splat3(-c_vel / eff);
            applyLinearAndAngularImpulse(A, imp, rA, -1.0);
            applyLinearAndAngularImpulse(B, imp, rB, 1.0);
        }
    }

    // 2. Swing-Twist Decomposition of Relative Joint Orientation
    const q_world_a = A.rot.mul(joint.frame_a);
    const q_world_b = B.rot.mul(joint.frame_b);
    const q_rel = q_world_a.conj().mul(q_world_b);

    const st = qm.swingTwistDecomposition(q_rel, qm.vec3(1, 0, 0));

    // Extract swing rotation vector in joint A frame (YZ plane)
    const swing_vec = qm.vec3(0.0, st.swing.v[1], st.swing.v[2]);
    const swing_sin = qm.len3(swing_vec);
    const swing_angle = 2.0 * std.math.atan2(swing_sin, st.swing.v[3]);

    if (swing_angle > 1e-5 and swing_sin > 1e-6) {
        const sy = swing_angle * (st.swing.v[1] / swing_sin);
        const sz = swing_angle * (st.swing.v[2] / swing_sin);

        const norm_e2 = (sy / joint.swing_span_y) * (sy / joint.swing_span_y) +
            (sz / joint.swing_span_z) * (sz / joint.swing_span_z);

        if (norm_e2 > 1.0) {
            const clamped = projectOntoEllipse(sy, sz, joint.swing_span_y, joint.swing_span_z);
            const err_y = sy - clamped.py;
            const err_z = sz - clamped.pz;
            const err_mag = @sqrt(err_y * err_y + err_z * err_z);

            if (err_mag > 1e-5) {
                const local_axis = qm.vec3(0.0, err_y / err_mag, err_z / err_mag);
                const world_axis = q_world_a.rotateVec(local_axis);
                const rel_w = qm.dot3(B.ang_vel - A.ang_vel, world_axis);
                const inv_i = worldInvInertiaAlong(A, world_axis) + worldInvInertiaAlong(B, world_axis);
                if (inv_i > 1e-8) {
                    const target_w = -0.35 * inv_dt * err_mag;
                    var j = (target_w - rel_w) / inv_i;
                    if (j > 0.0) j = 0.0; // unilateral cone stop
                    const imp = world_axis * qm.splat3(j);
                    applyAngularImpulse(A, imp * qm.splat3(-1.0));
                    applyAngularImpulse(B, imp);
                    joint.accum_swing_imp += @abs(j);
                }
            }
        }
    }

    // 3. Axial Twist Limit & Motor around Joint Twist Axis (X)
    const twist_axis_world = q_world_a.rotateVec(qm.vec3(1, 0, 0));
    const twist_angle = 2.0 * std.math.atan2(st.twist.v[0], st.twist.v[3]);
    const inv_it = worldInvInertiaAlong(A, twist_axis_world) + worldInvInertiaAlong(B, twist_axis_world);

    if (inv_it > 1e-8) {
        const rel_wt = qm.dot3(B.ang_vel - A.ang_vel, twist_axis_world);

        // Mild angular motor + joint damping
        const motor_err = joint.motor_target_twist - twist_angle;
        var j_motor = (motor_err * joint.motor_strength - rel_wt * joint.damping) / inv_it;
        const max_m = 0.15;
        j_motor = std.math.clamp(j_motor, -max_m, max_m);
        const m_imp = twist_axis_world * qm.splat3(j_motor);
        applyAngularImpulse(A, m_imp * qm.splat3(-1.0));
        applyAngularImpulse(B, m_imp);

        // Hard twist limit clamping
        var twist_viol: f32 = 0.0;
        if (twist_angle > joint.twist_span) {
            twist_viol = twist_angle - joint.twist_span;
        } else if (twist_angle < -joint.twist_span) {
            twist_viol = twist_angle + joint.twist_span;
        }
        if (@abs(twist_viol) > 1e-5) {
            const rel_wt2 = qm.dot3(B.ang_vel - A.ang_vel, twist_axis_world);
            var j_lim = (-0.35 * inv_dt * twist_viol - rel_wt2) / inv_it;
            if (twist_viol > 0.0 and j_lim > 0.0) j_lim = 0.0;
            if (twist_viol < 0.0 and j_lim < 0.0) j_lim = 0.0;
            const lim_imp = twist_axis_world * qm.splat3(j_lim);
            applyAngularImpulse(A, lim_imp * qm.splat3(-1.0));
            applyAngularImpulse(B, lim_imp);
            joint.accum_twist_imp += @abs(j_lim);
        }
    }
}
