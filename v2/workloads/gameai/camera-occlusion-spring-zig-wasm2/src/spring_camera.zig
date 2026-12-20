const std = @import("std");
const m = @import("math3d.zig");
const Vec3 = m.Vec3;

pub const SpringScalar = struct {
    value: f32,
    velocity: f32,

    /// Critically-damped spring (exact exponential approximation, Game Programming Gems 4).
    pub fn step(self: *SpringScalar, target: f32, smooth_time: f32, dt: f32) f32 {
        const st = @max(smooth_time, 0.0005);
        const omega = 2.0 / st;
        const x = omega * dt;
        const exp_factor = 1.0 / (1.0 + x + 0.48 * x * x + 0.235 * x * x * x);
        const delta = self.value - target;
        const temp = (self.velocity + omega * delta) * dt;
        self.velocity = (self.velocity - omega * temp) * exp_factor;
        var next_val = target + (delta + temp) * exp_factor;
        if ((target - self.value > 0.0) == (next_val > target)) {
            next_val = target;
            self.velocity = 0.0;
        }
        self.value = next_val;
        return self.value;
    }
};

pub const SpringVec3 = struct {
    x: SpringScalar,
    y: SpringScalar,
    z: SpringScalar,

    pub fn init(v: Vec3) SpringVec3 {
        return .{
            .x = .{ .value = v.x, .velocity = 0.0 },
            .y = .{ .value = v.y, .velocity = 0.0 },
            .z = .{ .value = v.z, .velocity = 0.0 },
        };
    }

    pub fn step(self: *SpringVec3, target: Vec3, smooth_time: f32, dt: f32) Vec3 {
        return .{
            .x = self.x.step(target.x, smooth_time, dt),
            .y = self.y.step(target.y, smooth_time, dt),
            .z = self.z.step(target.z, smooth_time, dt),
        };
    }
};

pub const Collider = union(enum) {
    aabb: struct { min: Vec3, max: Vec3 },
    sphere: struct { center: Vec3, radius: f32 },
    capsule: struct { a: Vec3, b: Vec3, radius: f32 },
};

pub const SweepHit = struct {
    hit: bool,
    t: f32,
    normal: Vec3,
};

fn sweepSphereVsSphere(origin: Vec3, dir: Vec3, probe_r: f32, center: Vec3, r: f32) SweepHit {
    const sum_r = probe_r + r;
    const oc = origin.sub(center);
    const a = dir.lenSq();
    if (a < 1e-10) return .{ .hit = false, .t = 1.0, .normal = Vec3.init(0, 1, 0) };
    const b = oc.dot(dir);
    const c = oc.lenSq() - sum_r * sum_r;
    if (c <= 0.0) {
        const n = oc.normalize();
        return .{ .hit = true, .t = 0.0, .normal = n };
    }
    const disc = b * b - a * c;
    if (disc < 0.0) return .{ .hit = false, .t = 1.0, .normal = Vec3.init(0, 1, 0) };
    const t = (-b - @sqrt(disc)) / a;
    if (t < 0.0 or t > 1.0) return .{ .hit = false, .t = 1.0, .normal = Vec3.init(0, 1, 0) };
    const hit_p = origin.add(dir.scale(t));
    return .{ .hit = true, .t = t, .normal = hit_p.sub(center).normalize() };
}

fn sweepSphereVsAABB(origin: Vec3, dir: Vec3, probe_r: f32, bmin: Vec3, bmax: Vec3) SweepHit {
    const pad = Vec3.init(probe_r, probe_r, probe_r);
    const emin = bmin.sub(pad);
    const emax = bmax.add(pad);

    var t_min: f32 = 0.0;
    var t_max: f32 = 1.0;
    var hit_axis: u8 = 0;
    var hit_sign: f32 = 1.0;

    inline for (0..3) |axis| {
        const o = switch (axis) {
            0 => origin.x,
            1 => origin.y,
            else => origin.z,
        };
        const d = switch (axis) {
            0 => dir.x,
            1 => dir.y,
            else => dir.z,
        };
        const lo = switch (axis) {
            0 => emin.x,
            1 => emin.y,
            else => emin.z,
        };
        const hi = switch (axis) {
            0 => emax.x,
            1 => emax.y,
            else => emax.z,
        };
        if (@abs(d) < 1e-7) {
            if (o < lo or o > hi) return .{ .hit = false, .t = 1.0, .normal = Vec3.init(0, 1, 0) };
        } else {
            const inv_d = 1.0 / d;
            var t1 = (lo - o) * inv_d;
            var t2 = (hi - o) * inv_d;
            var sgn: f32 = -1.0;
            if (t1 > t2) {
                const tmp = t1;
                t1 = t2;
                t2 = tmp;
                sgn = 1.0;
            }
            if (t1 > t_min) {
                t_min = t1;
                hit_axis = @intCast(axis);
                hit_sign = sgn;
            }
            if (t2 < t_max) t_max = t2;
            if (t_min > t_max) return .{ .hit = false, .t = 1.0, .normal = Vec3.init(0, 1, 0) };
        }
    }

    // Refine corner/edge distance with binary search on [t_min, min(1, t_max)] for exact rounded AABB contact.
    const cp_start = m.closestPointOnAABB(origin, bmin, bmax);
    if (origin.sub(cp_start).lenSq() <= probe_r * probe_r) {
        return .{ .hit = true, .t = 0.0, .normal = origin.sub(cp_start).normalize() };
    }

    // Check if closest approach along the inner interval is within probe_r
    var lo_t = t_min;
    var hi_t = t_max;
    for (0..6) |_| {
        const mid1 = lo_t + (hi_t - lo_t) * 0.333333;
        const mid2 = lo_t + (hi_t - lo_t) * 0.666667;
        const p1 = origin.add(dir.scale(mid1));
        const p2 = origin.add(dir.scale(mid2));
        const d1 = p1.sub(m.closestPointOnAABB(p1, bmin, bmax)).lenSq();
        const d2 = p2.sub(m.closestPointOnAABB(p2, bmin, bmax)).lenSq();
        if (d1 <= d2) {
            hi_t = mid2;
        } else {
            lo_t = mid1;
        }
    }
    const p_best = origin.add(dir.scale(lo_t));
    const d_best_sq = p_best.sub(m.closestPointOnAABB(p_best, bmin, bmax)).lenSq();
    if (d_best_sq > probe_r * probe_r) {
        return .{ .hit = false, .t = 1.0, .normal = Vec3.init(0, 1, 0) };
    }

    // Bisect earliest contact in [t_min, lo_t]
    var a_t = t_min;
    var b_t = lo_t;
    for (0..8) |_| {
        const mid = 0.5 * (a_t + b_t);
        const pm = origin.add(dir.scale(mid));
        const dm_sq = pm.sub(m.closestPointOnAABB(pm, bmin, bmax)).lenSq();
        if (dm_sq <= probe_r * probe_r) {
            b_t = mid;
        } else {
            a_t = mid;
        }
    }

    const hit_p = origin.add(dir.scale(b_t));
    const box_p = m.closestPointOnAABB(hit_p, bmin, bmax);
    var n = hit_p.sub(box_p);
    if (n.lenSq() < 1e-8) {
        n = switch (hit_axis) {
            0 => Vec3.init(hit_sign, 0, 0),
            1 => Vec3.init(0, hit_sign, 0),
            else => Vec3.init(0, 0, hit_sign),
        };
    } else {
        n = n.normalize();
    }
    return .{ .hit = true, .t = b_t, .normal = n };
}

fn sweepSphereVsCapsule(origin: Vec3, dir: Vec3, probe_r: f32, ca: Vec3, cb: Vec3, cap_r: f32) SweepHit {
    const sum_r = probe_r + cap_r;
    const sum_r2 = sum_r * sum_r;
    const p1 = origin.add(dir);
    const closest = m.segmentSegmentDistSq(origin, p1, ca, cb);
    if (closest.dist_sq > sum_r2) {
        return .{ .hit = false, .t = 1.0, .normal = Vec3.init(0, 1, 0) };
    }

    const start_c = m.closestPointOnSegment(origin, ca, cb);
    if (origin.sub(start_c).lenSq() <= sum_r2) {
        return .{ .hit = true, .t = 0.0, .normal = origin.sub(start_c).normalize() };
    }

    var lo: f32 = 0.0;
    var hi: f32 = closest.s;
    for (0..10) |_| {
        const mid = 0.5 * (lo + hi);
        const pm = origin.add(dir.scale(mid));
        const cm = m.closestPointOnSegment(pm, ca, cb);
        if (pm.sub(cm).lenSq() <= sum_r2) {
            hi = mid;
        } else {
            lo = mid;
        }
    }
    const hit_p = origin.add(dir.scale(hi));
    const cap_c = m.closestPointOnSegment(hit_p, ca, cb);
    return .{ .hit = true, .t = hi, .normal = hit_p.sub(cap_c).normalize() };
}

pub fn sweepScene(origin: Vec3, target: Vec3, probe_r: f32, scene: []const Collider) SweepHit {
    const dir = target.sub(origin);
    var best = SweepHit{ .hit = false, .t = 1.0, .normal = Vec3.init(0, 1, 0) };

    for (scene) |col| {
        const h = switch (col) {
            .aabb => |box| sweepSphereVsAABB(origin, dir, probe_r, box.min, box.max),
            .sphere => |sph| sweepSphereVsSphere(origin, dir, probe_r, sph.center, sph.radius),
            .capsule => |cap| sweepSphereVsCapsule(origin, dir, probe_r, cap.a, cap.b, cap.radius),
        };
        if (h.hit and h.t < best.t) {
            best = h;
        }
    }
    return best;
}

/// Computes normalized device coordinates [-1, 1]^2 and depth > 0 if in front of camera.
pub fn projectToNDC(world_pt: Vec3, cam_pos: Vec3, cam_look: Vec3, fov_y_rad: f32, aspect: f32) struct { x: f32, y: f32, valid: bool } {
    const forward = cam_look.sub(cam_pos).normalize();
    const world_up = Vec3.init(0.0, 1.0, 0.0);
    var right = forward.cross(world_up);
    if (right.lenSq() < 1e-6) {
        right = Vec3.init(1.0, 0.0, 0.0);
    } else {
        right = right.normalize();
    }
    const up = right.cross(forward).normalize();

    const rel = world_pt.sub(cam_pos);
    const z_cam = rel.dot(forward);
    if (z_cam <= 0.1) return .{ .x = 0, .y = 0, .valid = false };

    const tan_half_y = @tan(fov_y_rad * 0.5);
    const tan_half_x = tan_half_y * aspect;

    const x_ndc = (rel.dot(right) / z_cam) / tan_half_x;
    const y_ndc = (rel.dot(up) / z_cam) / tan_half_y;
    return .{ .x = x_ndc, .y = y_ndc, .valid = true };
}

/// Evaluates rule-of-thirds composition score in [0, 1] for player + optional POI.
pub fn ruleOfThirdsScore(
    player_pos: Vec3,
    poi_pos: Vec3,
    has_poi: bool,
    cam_pos: Vec3,
    cam_look: Vec3,
    clearance_t: f32,
) f32 {
    const fov_y: f32 = 1.04719755; // 60 deg
    const aspect: f32 = 16.0 / 9.0;

    const p_ndc = projectToNDC(player_pos.add(Vec3.init(0, 1.35, 0)), cam_pos, cam_look, fov_y, aspect);
    if (!p_ndc.valid) return 0.0;

    // Rule of thirds lines at x = +-1/3, y = -1/3 (lower third for grounded character).
    const dx_left = @abs(p_ndc.x - (-0.333333));
    const dx_right = @abs(p_ndc.x - 0.333333);
    const dx = @min(dx_left, dx_right);
    const dy = @abs(p_ndc.y - (-0.28));
    const player_fit = @exp(-3.5 * (dx * dx + dy * dy));

    var poi_fit: f32 = 0.75;
    if (has_poi) {
        const t_ndc = projectToNDC(poi_pos, cam_pos, cam_look, fov_y, aspect);
        if (!t_ndc.valid or @abs(t_ndc.x) > 1.1 or @abs(t_ndc.y) > 1.1) {
            poi_fit = 0.1;
        } else {
            // Opposite third from player horizontally, upper third vertically
            const opp_x: f32 = if (p_ndc.x < 0.0) 0.333333 else -0.333333;
            const pdx = t_ndc.x - opp_x;
            const pdy = t_ndc.y - 0.25;
            poi_fit = @exp(-2.2 * (pdx * pdx + pdy * pdy));
        }
    }

    const occlusion_penalty = 0.35 + 0.65 * clearance_t;
    return m.clampF32((0.55 * player_fit + 0.45 * poi_fit) * occlusion_penalty, 0.0, 1.0);
}

pub const CameraRig = struct {
    pivot_spring: SpringVec3,
    arm_spring: SpringScalar,
    shoulder_spring: SpringScalar,
    pitch_spring: SpringScalar,
    yaw: f32,
    pitch: f32,
    nominal_arm: f32,
    probe_radius: f32,
    last_pos: Vec3,
    last_look: Vec3,
    last_framing_score: f32,

    pub fn init(player_pos: Vec3) CameraRig {
        const pivot = player_pos.add(Vec3.init(0.0, 1.55, 0.0));
        return .{
            .pivot_spring = SpringVec3.init(pivot),
            .arm_spring = .{ .value = 4.2, .velocity = 0.0 },
            .shoulder_spring = .{ .value = 0.65, .velocity = 0.0 },
            .pitch_spring = .{ .value = 0.24, .velocity = 0.0 },
            .yaw = 0.0,
            .pitch = 0.24,
            .nominal_arm = 4.2,
            .probe_radius = 0.28,
            .last_pos = pivot.add(Vec3.init(0.65, 1.0, -4.2)),
            .last_look = pivot,
            .last_framing_score = 0.8,
        };
    }

    pub fn update(
        self: *CameraRig,
        player_pos: Vec3,
        player_vel: Vec3,
        poi_pos: Vec3,
        has_poi: bool,
        desired_yaw: f32,
        desired_pitch: f32,
        scene: []const Collider,
        dt: f32,
    ) void {
        // Smooth follow pivot with slight velocity lead
        const lead = player_vel.scale(0.14);
        const raw_pivot = player_pos.add(Vec3.init(0.0, 1.55, 0.0)).add(lead);
        const pivot = self.pivot_spring.step(raw_pivot, 0.09, dt);

        // Evaluate framing candidates: left vs right shoulder and slight pitch offsets
        const shoulder_cands = [_]f32{ 0.68, -0.68, 0.0 };
        const pitch_offsets = [_]f32{ 0.0, -0.07, 0.09 };

        var best_score: f32 = -1.0;
        var best_shoulder: f32 = 0.68;
        var best_pitch: f32 = desired_pitch;

        for (shoulder_cands) |sh| {
            for (pitch_offsets) |po| {
                const p_cand = m.clampF32(desired_pitch + po, -0.45, 0.95);
                const cp = @cos(p_cand);
                const sp = @sin(p_cand);
                const cy = @cos(desired_yaw);
                const sy = @sin(desired_yaw);

                const back = Vec3.init(-sy * cp, sp, -cy * cp);
                const right = Vec3.init(cy, 0.0, -sy);

                const cand_pos = pivot.add(back.scale(self.nominal_arm)).add(right.scale(sh));
                const hit = sweepScene(pivot, cand_pos, self.probe_radius, scene);
                const resolved = pivot.add(cand_pos.sub(pivot).scale(hit.t));
                const look_target = if (has_poi) pivot.lerp(poi_pos, 0.32) else pivot.add(Vec3.init(0, 0.1, 0));

                var score = ruleOfThirdsScore(player_pos, poi_pos, has_poi, resolved, look_target, hit.t);
                // Mild hysteresis favoring current shoulder side to prevent oscillation
                if ((sh > 0.0 and self.shoulder_spring.value > 0.0) or (sh < 0.0 and self.shoulder_spring.value < 0.0)) {
                    score += 0.06;
                }
                if (score > best_score) {
                    best_score = score;
                    best_shoulder = sh;
                    best_pitch = p_cand;
                }
            }
        }

        const eff_shoulder = self.shoulder_spring.step(best_shoulder, 0.24, dt);
        const eff_pitch = self.pitch_spring.step(best_pitch, 0.18, dt);
        self.yaw = desired_yaw;
        self.pitch = eff_pitch;

        const cp = @cos(eff_pitch);
        const sp = @sin(eff_pitch);
        const cy = @cos(self.yaw);
        const sy = @sin(self.yaw);
        const back = Vec3.init(-sy * cp, sp, -cy * cp);
        const right = Vec3.init(cy, 0.0, -sy);

        // First test shoulder offset against wall, then full arm sweep
        const shoulder_anchor = pivot.add(right.scale(eff_shoulder));
        const sh_hit = sweepScene(pivot, shoulder_anchor, self.probe_radius, scene);
        const safe_anchor = pivot.lerp(shoulder_anchor, @max(0.0, sh_hit.t - 0.02));

        const desired_cam = safe_anchor.add(back.scale(self.nominal_arm));
        const arm_hit = sweepScene(safe_anchor, desired_cam, self.probe_radius, scene);
        const target_arm = @max(0.75, self.nominal_arm * arm_hit.t);

        // Asymmetric critically-damped spring: pull in fast on occlusion, release smoothly when clear
        const tau_arm: f32 = if (target_arm < self.arm_spring.value) 0.045 else 0.36;
        const smoothed_arm = self.arm_spring.step(target_arm, tau_arm, dt);

        self.last_pos = safe_anchor.add(back.scale(smoothed_arm));
        self.last_look = if (has_poi) pivot.lerp(poi_pos, 0.32) else pivot;
        self.last_framing_score = best_score;
    }
};
