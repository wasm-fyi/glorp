const std = @import("std");
const qm = @import("quat_simd.zig");
const ct = @import("cone_twist.zig");
const Vec4 = qm.Vec4;
const Quat = qm.Quat;

pub const LIMBS_PER_RAGDOLL = 13;
pub const JOINTS_PER_RAGDOLL = 12;
pub const NUM_RAGDOLLS = 4;

fn makeLimb(pos: Vec4, mass: f32, r: f32, hl: f32, rot: Quat) ct.RigidLimb {
    const inv_m = if (mass > 0.0) 1.0 / mass else 0.0;
    const len = 2.0 * hl;
    // Capsule/cylinder inertia approx
    const ix = 0.5 * mass * r * r;
    const iyz = mass * (0.25 * r * r + (1.0 / 12.0) * len * len);
    return .{
        .pos = pos,
        .vel = qm.vec3(0, 0, 0),
        .rot = rot,
        .ang_vel = qm.vec3(0, 0, 0),
        .inv_mass = inv_m,
        .inv_inertia_local = if (mass > 0.0) qm.vec3(1.0 / ix, 1.0 / iyz, 1.0 / iyz) else qm.vec3(0, 0, 0),
        .radius = r,
        .half_len = hl,
    };
}

fn addRagdoll(
    limbs: []ct.RigidLimb,
    joints: []ct.ConeTwistJoint,
    l_off: usize,
    j_off: usize,
    origin: Vec4,
    phase: f32,
) void {
    const id = Quat.identity();
    const tilt = Quat.fromAxisAngle(qm.vec3(0, 0, 1), phase * 0.25);

    // 0: pelvis, 1: torso, 2: head
    limbs[l_off + 0] = makeLimb(origin + qm.vec3(0.0, 1.15, 0.0), 14.0, 0.14, 0.12, tilt);
    limbs[l_off + 1] = makeLimb(origin + qm.vec3(0.0, 1.50, 0.0), 22.0, 0.16, 0.20, tilt);
    limbs[l_off + 2] = makeLimb(origin + qm.vec3(0.0, 1.86, 0.0), 5.0, 0.11, 0.10, id);

    // 3..6: left/right upper & lower arms
    limbs[l_off + 3] = makeLimb(origin + qm.vec3(-0.34, 1.62, 0.0), 3.2, 0.06, 0.15, id);
    limbs[l_off + 4] = makeLimb(origin + qm.vec3(-0.64, 1.62, 0.0), 2.2, 0.05, 0.14, id);
    limbs[l_off + 5] = makeLimb(origin + qm.vec3(0.34, 1.62, 0.0), 3.2, 0.06, 0.15, id);
    limbs[l_off + 6] = makeLimb(origin + qm.vec3(0.64, 1.62, 0.0), 2.2, 0.05, 0.14, id);

    // 7..12: left/right thighs, shins, feet
    limbs[l_off + 7] = makeLimb(origin + qm.vec3(-0.12, 0.85, 0.0), 8.5, 0.08, 0.20, id);
    limbs[l_off + 8] = makeLimb(origin + qm.vec3(-0.12, 0.43, 0.0), 4.8, 0.06, 0.20, id);
    limbs[l_off + 9] = makeLimb(origin + qm.vec3(-0.12, 0.15, 0.06), 1.5, 0.05, 0.10, id);
    limbs[l_off + 10] = makeLimb(origin + qm.vec3(0.12, 0.85, 0.0), 8.5, 0.08, 0.20, id);
    limbs[l_off + 11] = makeLimb(origin + qm.vec3(0.12, 0.43, 0.0), 4.8, 0.06, 0.20, id);
    limbs[l_off + 12] = makeLimb(origin + qm.vec3(0.12, 0.15, 0.06), 1.5, 0.05, 0.10, id);

    // Initial angular perturbation so swing-cones & twists engage immediately
    limbs[l_off + 1].ang_vel = qm.vec3(1.8 * std.math.sin(phase), 1.2, 2.5 * std.math.cos(phase));
    limbs[l_off + 3].vel = qm.vec3(-1.5, 2.2, 1.1);
    limbs[l_off + 5].vel = qm.vec3(1.5, -1.0, -1.4);

    const q_up = Quat.fromAxisAngle(qm.vec3(0, 0, 1), std.math.pi * 0.5);
    const q_down = Quat.fromAxisAngle(qm.vec3(0, 0, 1), -std.math.pi * 0.5);
    const q_left = Quat.fromAxisAngle(qm.vec3(0, 1, 0), std.math.pi);

    const spec = [JOINTS_PER_RAGDOLL]ct.ConeTwistJoint{
        // Spine (pelvis -> torso)
        .{ .body_a = l_off + 0, .body_b = l_off + 1, .local_anchor_a = qm.vec3(0, 0.14, 0), .local_anchor_b = qm.vec3(0, -0.21, 0), .frame_a = q_up, .frame_b = q_up, .swing_span_y = 0.55, .swing_span_z = 0.70, .twist_span = 0.45, .damping = 0.25, .motor_target_twist = 0.0, .motor_strength = 0.4, .accum_swing_imp = 0, .accum_twist_imp = 0 },
        // Neck (torso -> head)
        .{ .body_a = l_off + 1, .body_b = l_off + 2, .local_anchor_a = qm.vec3(0, 0.23, 0), .local_anchor_b = qm.vec3(0, -0.12, 0), .frame_a = q_up, .frame_b = q_up, .swing_span_y = 0.65, .swing_span_z = 0.55, .twist_span = 0.85, .damping = 0.20, .motor_target_twist = 0.1, .motor_strength = 0.3, .accum_swing_imp = 0, .accum_twist_imp = 0 },
        // Left shoulder (elliptical cone!)
        .{ .body_a = l_off + 1, .body_b = l_off + 3, .local_anchor_a = qm.vec3(-0.18, 0.14, 0), .local_anchor_b = qm.vec3(0.16, 0, 0), .frame_a = q_left, .frame_b = q_left, .swing_span_y = 1.45, .swing_span_z = 0.90, .twist_span = 1.05, .damping = 0.18, .motor_target_twist = -0.2, .motor_strength = 0.25, .accum_swing_imp = 0, .accum_twist_imp = 0 },
        // Left elbow
        .{ .body_a = l_off + 3, .body_b = l_off + 4, .local_anchor_a = qm.vec3(-0.15, 0, 0), .local_anchor_b = qm.vec3(0.15, 0, 0), .frame_a = q_left, .frame_b = q_left, .swing_span_y = 1.25, .swing_span_z = 0.18, .twist_span = 0.35, .damping = 0.22, .motor_target_twist = 0.0, .motor_strength = 0.2, .accum_swing_imp = 0, .accum_twist_imp = 0 },
        // Right shoulder (elliptical cone!)
        .{ .body_a = l_off + 1, .body_b = l_off + 5, .local_anchor_a = qm.vec3(0.18, 0.14, 0), .local_anchor_b = qm.vec3(-0.16, 0, 0), .frame_a = id, .frame_b = id, .swing_span_y = 1.45, .swing_span_z = 0.90, .twist_span = 1.05, .damping = 0.18, .motor_target_twist = 0.2, .motor_strength = 0.25, .accum_swing_imp = 0, .accum_twist_imp = 0 },
        // Right elbow
        .{ .body_a = l_off + 5, .body_b = l_off + 6, .local_anchor_a = qm.vec3(0.15, 0, 0), .local_anchor_b = qm.vec3(-0.15, 0, 0), .frame_a = id, .frame_b = id, .swing_span_y = 1.25, .swing_span_z = 0.18, .twist_span = 0.35, .damping = 0.22, .motor_target_twist = 0.0, .motor_strength = 0.2, .accum_swing_imp = 0, .accum_twist_imp = 0 },
        // Left hip (elliptical cone!)
        .{ .body_a = l_off + 0, .body_b = l_off + 7, .local_anchor_a = qm.vec3(-0.12, -0.10, 0), .local_anchor_b = qm.vec3(0, 0.21, 0), .frame_a = q_down, .frame_b = q_down, .swing_span_y = 1.15, .swing_span_z = 0.65, .twist_span = 0.55, .damping = 0.22, .motor_target_twist = 0.0, .motor_strength = 0.3, .accum_swing_imp = 0, .accum_twist_imp = 0 },
        // Left knee
        .{ .body_a = l_off + 7, .body_b = l_off + 8, .local_anchor_a = qm.vec3(0, -0.21, 0), .local_anchor_b = qm.vec3(0, 0.21, 0), .frame_a = q_down, .frame_b = q_down, .swing_span_y = 0.20, .swing_span_z = 1.30, .twist_span = 0.20, .damping = 0.25, .motor_target_twist = 0.0, .motor_strength = 0.2, .accum_swing_imp = 0, .accum_twist_imp = 0 },
        // Left ankle
        .{ .body_a = l_off + 8, .body_b = l_off + 9, .local_anchor_a = qm.vec3(0, -0.21, 0), .local_anchor_b = qm.vec3(0, 0.06, -0.05), .frame_a = q_down, .frame_b = q_down, .swing_span_y = 0.45, .swing_span_z = 0.60, .twist_span = 0.30, .damping = 0.20, .motor_target_twist = 0.0, .motor_strength = 0.2, .accum_swing_imp = 0, .accum_twist_imp = 0 },
        // Right hip (elliptical cone!)
        .{ .body_a = l_off + 0, .body_b = l_off + 10, .local_anchor_a = qm.vec3(0.12, -0.10, 0), .local_anchor_b = qm.vec3(0, 0.21, 0), .frame_a = q_down, .frame_b = q_down, .swing_span_y = 1.15, .swing_span_z = 0.65, .twist_span = 0.55, .damping = 0.22, .motor_target_twist = 0.0, .motor_strength = 0.3, .accum_swing_imp = 0, .accum_twist_imp = 0 },
        // Right knee
        .{ .body_a = l_off + 10, .body_b = l_off + 11, .local_anchor_a = qm.vec3(0, -0.21, 0), .local_anchor_b = qm.vec3(0, 0.21, 0), .frame_a = q_down, .frame_b = q_down, .swing_span_y = 0.20, .swing_span_z = 1.30, .twist_span = 0.20, .damping = 0.25, .motor_target_twist = 0.0, .motor_strength = 0.2, .accum_swing_imp = 0, .accum_twist_imp = 0 },
        // Right ankle
        .{ .body_a = l_off + 11, .body_b = l_off + 12, .local_anchor_a = qm.vec3(0, -0.21, 0), .local_anchor_b = qm.vec3(0, 0.06, -0.05), .frame_a = q_down, .frame_b = q_down, .swing_span_y = 0.45, .swing_span_z = 0.60, .twist_span = 0.30, .damping = 0.20, .motor_target_twist = 0.0, .motor_strength = 0.2, .accum_swing_imp = 0, .accum_twist_imp = 0 },
    };

    for (0..JOINTS_PER_RAGDOLL) |k| {
        joints[j_off + k] = spec[k];
    }
}

pub fn runRagdollSimulation(allocator: std.mem.Allocator) !u64 {
    const total_limbs = NUM_RAGDOLLS * LIMBS_PER_RAGDOLL;
    const total_joints = NUM_RAGDOLLS * JOINTS_PER_RAGDOLL;

    const limbs = try allocator.alloc(ct.RigidLimb, total_limbs);
    const joints = try allocator.alloc(ct.ConeTwistJoint, total_joints);

    for (0..NUM_RAGDOLLS) |r| {
        const ox = (@as(f32, @floatFromInt(r)) - 1.5) * 2.5;
        const oz = @as(f32, @floatFromInt(r & 1)) * 1.2;
        addRagdoll(
            limbs,
            joints,
            r * LIMBS_PER_RAGDOLL,
            r * JOINTS_PER_RAGDOLL,
            qm.vec3(ox, 0.5 + @as(f32, @floatFromInt(r)) * 0.25, oz),
            @as(f32, @floatFromInt(r)) * 0.7 + 0.3,
        );
    }

    const dt: f32 = 1.0 / 60.0;
    const frames: usize = 36;
    const solver_iters: usize = 10;

    for (0..frames) |f| {
        // Gravity + periodic impact on torso
        for (limbs, 0..) |*limb, idx| {
            if (limb.inv_mass > 0.0) {
                limb.vel[1] -= 9.81 * dt;
                if (f == 10 and (idx % LIMBS_PER_RAGDOLL) == 1) {
                    limb.vel[0] += 2.8;
                    limb.ang_vel[2] -= 3.5;
                }
            }
        }

        // Sequential impulse iterations for cone-twist joints + ground plane contacts
        for (0..solver_iters) |_| {
            for (joints) |*j| {
                ct.solveConeTwistJoint(limbs, j, dt);
            }
            for (limbs) |*limb| {
                const bottom = limb.pos[1] - limb.radius;
                if (bottom < 0.0) {
                    const target_vy = @max(0.0, (-bottom) * 0.2 / dt);
                    if (limb.vel[1] < target_vy) {
                        limb.vel[1] = target_vy;
                        // Floor friction
                        limb.vel[0] *= 0.85;
                        limb.vel[2] *= 0.85;
                        limb.ang_vel *= qm.splat3(0.88);
                    }
                }
            }
        }

        // Integrate positions & orientations
        for (limbs) |*limb| {
            limb.pos += limb.vel * qm.splat3(dt);
            if (limb.pos[1] < limb.radius) {
                limb.pos[1] = limb.radius;
            }
            limb.rot = limb.rot.integrate(limb.ang_vel, dt);
            limb.vel *= qm.splat3(0.995);
            limb.ang_vel *= qm.splat3(0.99);
        }
    }

    // FNV-1a 64-bit checksum
    var h: u64 = 14695981039346656037;
    const FNV_PRIME: u64 = 1099511628211;
    for (limbs) |limb| {
        h = (h ^ @as(u32, @bitCast(limb.pos[0]))) *% FNV_PRIME;
        h = (h ^ @as(u32, @bitCast(limb.pos[1]))) *% FNV_PRIME;
        h = (h ^ @as(u32, @bitCast(limb.pos[2]))) *% FNV_PRIME;
        h = (h ^ @as(u32, @bitCast(limb.rot.v[0]))) *% FNV_PRIME;
        h = (h ^ @as(u32, @bitCast(limb.rot.v[3]))) *% FNV_PRIME;
    }
    for (joints) |j| {
        h = (h ^ @as(u32, @bitCast(j.accum_swing_imp))) *% FNV_PRIME;
        h = (h ^ @as(u32, @bitCast(j.accum_twist_imp))) *% FNV_PRIME;
    }
    return h;
}
