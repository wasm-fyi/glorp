const std = @import("std");
const math = std.math;

pub const Vec2 = struct {
    x: f64,
    y: f64,

    pub fn add(a: Vec2, b: Vec2) Vec2 {
        return .{ .x = a.x + b.x, .y = a.y + b.y };
    }
    pub fn sub(a: Vec2, b: Vec2) Vec2 {
        return .{ .x = a.x - b.x, .y = a.y - b.y };
    }
    pub fn scale(a: Vec2, s: f64) Vec2 {
        return .{ .x = a.x * s, .y = a.y * s };
    }
    pub fn dot(a: Vec2, b: Vec2) f64 {
        return a.x * b.x + a.y * b.y;
    }
    pub fn norm2(a: Vec2) f64 {
        return a.x * a.x + a.y * a.y;
    }
    pub fn norm(a: Vec2) f64 {
        return math.sqrt(a.norm2());
    }
    pub fn rotate(a: Vec2, yaw: f64) Vec2 {
        const c = math.cos(yaw);
        const s = math.sin(yaw);
        return .{ .x = a.x * c - a.y * s, .y = a.x * s + a.y * c };
    }
};

pub const StanceFoot = enum(u8) {
    left = 0,
    right = 1,

    pub fn opposite(self: StanceFoot) StanceFoot {
        return if (self == .left) .right else .left;
    }
};

pub const BipedParams = struct {
    gravity: f64 = 9.81,
    com_height: f64 = 0.88,
    foot_half_len: f64 = 0.11,
    foot_half_width: f64 = 0.055,
    nominal_hip_width: f64 = 0.20,
    min_lateral_clearance: f64 = 0.13,
    max_lateral_reach: f64 = 0.48,
    max_sagittal_fwd: f64 = 0.52,
    max_sagittal_bwd: f64 = 0.36,
    max_step_radius: f64 = 0.56,
    min_step_time: f64 = 0.24,
    max_step_time: f64 = 0.65,
    flywheel_cmp_offset: f64 = 0.045,

    pub fn omega0(self: BipedParams) f64 {
        return math.sqrt(self.gravity / self.com_height);
    }
};

pub const BipedState = struct {
    com_pos: Vec2,
    com_vel: Vec2,
    stance_pos: Vec2,
    stance_yaw: f64,
    stance_foot: StanceFoot,
};

pub const StepBounds = struct {
    // Local coordinates relative to stance foot frame
    x_min: f64,
    x_max: f64,
    y_min: f64,
    y_max: f64,
    max_radius: f64,
};

pub const RecoveryPlan = struct {
    dcm_initial: Vec2,
    cmp_optimal: Vec2,
    target_foothold: Vec2,
    predicted_dcm_at_td: Vec2,
    step_duration: f64,
    capture_steps_needed: u8,
    residual_dcm_err: f64,
    zero_step_capturable: bool,
};

pub fn computeDcm(com_pos: Vec2, com_vel: Vec2, omega0: f64) Vec2 {
    return com_pos.add(com_vel.scale(1.0 / omega0));
}

pub fn stanceStepBounds(params: BipedParams, stance: StanceFoot) StepBounds {
    // If left foot is stance, swing foot is right (negative Y in stance frame)
    if (stance == .left) {
        return .{
            .x_min = -params.max_sagittal_bwd,
            .x_max = params.max_sagittal_fwd,
            .y_min = -params.max_lateral_reach,
            .y_max = -params.min_lateral_clearance,
            .max_radius = params.max_step_radius,
        };
    } else {
        return .{
            .x_min = -params.max_sagittal_bwd,
            .x_max = params.max_sagittal_fwd,
            .y_min = params.min_lateral_clearance,
            .y_max = params.max_lateral_reach,
            .max_radius = params.max_step_radius,
        };
    }
}

pub fn clampPointToSupportPolygon(
    world_pt: Vec2,
    stance_pos: Vec2,
    stance_yaw: f64,
    half_len: f64,
    half_width: f64,
) Vec2 {
    const local = world_pt.sub(stance_pos).rotate(-stance_yaw);
    const clamped = Vec2{
        .x = math.clamp(local.x, -half_len, half_len),
        .y = math.clamp(local.y, -half_width, half_width),
    };
    return stance_pos.add(clamped.rotate(stance_yaw));
}

pub fn projectFootholdToBounds(
    world_pt: Vec2,
    stance_pos: Vec2,
    stance_yaw: f64,
    bounds: StepBounds,
) Vec2 {
    var local = world_pt.sub(stance_pos).rotate(-stance_yaw);
    local.x = math.clamp(local.x, bounds.x_min, bounds.x_max);
    local.y = math.clamp(local.y, bounds.y_min, bounds.y_max);

    const r = local.norm();
    if (r > bounds.max_radius and r > 1e-9) {
        // Scale toward the closest valid point inside bounds
        const scale = bounds.max_radius / r;
        local = local.scale(scale);
        local.x = math.clamp(local.x, bounds.x_min, bounds.x_max);
        local.y = math.clamp(local.y, bounds.y_min, bounds.y_max);
    }
    return stance_pos.add(local.rotate(stance_yaw));
}

pub fn nStepCaptureRadius(params: BipedParams, n_steps: u8) f64 {
    if (n_steps == 0) {
        return math.hypot(params.foot_half_len, params.foot_half_width) + params.flywheel_cmp_offset;
    }
    const w0 = params.omega0();
    const decay = math.exp(-w0 * params.min_step_time);
    var total: f64 = nStepCaptureRadius(params, 0);
    var factor: f64 = decay;
    var k: u8 = 1;
    while (k <= n_steps) : (k += 1) {
        total += params.max_step_radius * factor;
        factor *= decay;
    }
    return total;
}

pub fn planPushRecovery(params: BipedParams, state: BipedState) RecoveryPlan {
    const w0 = params.omega0();
    const dcm = computeDcm(state.com_pos, state.com_vel, w0);

    // 1. Check 0-step capturability using support polygon + flywheel CMP margin
    const zmp_eff_len = params.foot_half_len + params.flywheel_cmp_offset;
    const zmp_eff_wid = params.foot_half_width + params.flywheel_cmp_offset;
    const clamped_dcm_in_foot = clampPointToSupportPolygon(
        dcm,
        state.stance_pos,
        state.stance_yaw,
        zmp_eff_len,
        zmp_eff_wid,
    );
    const zero_step_err = dcm.sub(clamped_dcm_in_foot).norm();

    const nom_y = if (state.stance_foot == .left) -params.nominal_hip_width else params.nominal_hip_width;
    const nom_world = state.stance_pos.add((Vec2{ .x = 0.0, .y = nom_y }).rotate(state.stance_yaw));

    if (zero_step_err < 1e-6) {
        return .{
            .dcm_initial = dcm,
            .cmp_optimal = clamped_dcm_in_foot,
            .target_foothold = nom_world,
            .predicted_dcm_at_td = dcm,
            .step_duration = params.max_step_time,
            .capture_steps_needed = 0,
            .residual_dcm_err = 0.0,
            .zero_step_capturable = true,
        };
    }

    // 2. Push CMP as far toward the diverging DCM as physically permitted inside the stance foot + flywheel bound
    const cmp_opt = clamped_dcm_in_foot;
    const dcm_offset = dcm.sub(cmp_opt);
    const bounds = stanceStepBounds(params, state.stance_foot);

    // 3. Evaluate candidate step durations in [min_step_time, max_step_time] to find minimum capture residual
    //    (with a bias toward faster recovery steps when residual is equal).
    var best_t = params.min_step_time;
    var best_foothold = nom_world;
    var best_pred_dcm = dcm;
    var best_err = math.inf(f64);

    const num_t_samples: usize = 21;
    var i: usize = 0;
    while (i < num_t_samples) : (i += 1) {
        const alpha = @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(num_t_samples - 1));
        const t = params.min_step_time + alpha * (params.max_step_time - params.min_step_time);
        const growth = math.exp(w0 * t);
        const pred_dcm = cmp_opt.add(dcm_offset.scale(growth));
        const proj_foot = projectFootholdToBounds(pred_dcm, state.stance_pos, state.stance_yaw, bounds);

        // Residual error between predicted DCM at touchdown and nearest reachable foothold
        // plus small regularizer preferring comfortable step times when fully capturable
        const err = pred_dcm.sub(proj_foot).norm();
        const reg = 0.015 * @abs(t - 0.36);
        const score = err + reg;
        if (score < best_err) {
            best_err = score;
            best_t = t;
            best_foothold = proj_foot;
            best_pred_dcm = pred_dcm;
        }
    }

    const true_residual = best_pred_dcm.sub(best_foothold).norm();
    const dcm_dist = dcm_offset.norm();
    var steps_needed: u8 = 1;
    if (true_residual > 0.03) {
        steps_needed = 2;
        if (dcm_dist > nStepCaptureRadius(params, 2)) {
            steps_needed = 3;
            if (dcm_dist > nStepCaptureRadius(params, 3)) {
                steps_needed = 4;
            }
        }
    }

    return .{
        .dcm_initial = dcm,
        .cmp_optimal = cmp_opt,
        .target_foothold = best_foothold,
        .predicted_dcm_at_td = best_pred_dcm,
        .step_duration = best_t,
        .capture_steps_needed = steps_needed,
        .residual_dcm_err = true_residual,
        .zero_step_capturable = false,
    };
}

pub fn stepLipmRk4(
    com_pos: *Vec2,
    com_vel: *Vec2,
    cmp: Vec2,
    omega0: f64,
    dt: f64,
) void {
    const w2 = omega0 * omega0;
    const p0 = com_pos.*;
    const v0 = com_vel.*;

    const k1_p = v0;
    const k1_v = p0.sub(cmp).scale(w2);

    const k2_p = v0.add(k1_v.scale(0.5 * dt));
    const k2_v = p0.add(k1_p.scale(0.5 * dt)).sub(cmp).scale(w2);

    const k3_p = v0.add(k2_v.scale(0.5 * dt));
    const k3_v = p0.add(k2_p.scale(0.5 * dt)).sub(cmp).scale(w2);

    const k4_p = v0.add(k3_v.scale(dt));
    const k4_v = p0.add(k3_p.scale(dt)).sub(cmp).scale(w2);

    const dp = k1_p.add(k2_p.scale(2.0)).add(k3_p.scale(2.0)).add(k4_p).scale(dt / 6.0);
    const dv = k1_v.add(k2_v.scale(2.0)).add(k3_v.scale(2.0)).add(k4_v).scale(dt / 6.0);

    com_pos.* = p0.add(dp);
    com_vel.* = v0.add(dv);
}
