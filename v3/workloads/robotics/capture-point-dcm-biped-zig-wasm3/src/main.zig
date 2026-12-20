const std = @import("std");
const math = std.math;
const dcm = @import("dcm.zig");

const Vec2 = dcm.Vec2;
const BipedParams = dcm.BipedParams;
const BipedState = dcm.BipedState;

var heap_buf: [65536]u8 align(16) = undefined;

fn fnv1a64(h: u64, v: u64) u64 {
    var acc = h;
    var byte_idx: u32 = 0;
    while (byte_idx < 8) : (byte_idx += 1) {
        const shift: u6 = @intCast(byte_idx * 8);
        acc ^= (v >> shift) & 0xff;
        acc *%= 1099511628211;
    }
    return acc;
}

fn quantizeF64(v: f64, scale: f64) u64 {
    const scaled = @as(i64, @intFromFloat(math.round(v * scale)));
    return @bitCast(scaled);
}

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn verifyKats(checksum: *u64) bool {
    const params = BipedParams{};
    const w0 = params.omega0();

    // KAT 1: Stationary CoM over stance foot is 0-step capturable
    const st0 = BipedState{
        .com_pos = .{ .x = 0.0, .y = 0.0 },
        .com_vel = .{ .x = 0.0, .y = 0.0 },
        .stance_pos = .{ .x = 0.0, .y = 0.0 },
        .stance_yaw = 0.0,
        .stance_foot = .left,
    };
    const p0 = dcm.planPushRecovery(params, st0);
    if (!p0.zero_step_capturable or p0.capture_steps_needed != 0) return false;
    if (p0.dcm_initial.sub(st0.com_pos).norm() > 1e-12) return false;

    // KAT 2: Strong lateral push away from stance foot (negative Y, right swing side)
    // Should require 1 step and place right foot near predicted DCM
    const st1 = BipedState{
        .com_pos = .{ .x = 0.01, .y = -0.04 },
        .com_vel = .{ .x = 0.12, .y = -0.58 },
        .stance_pos = .{ .x = 0.0, .y = 0.0 },
        .stance_yaw = 0.0,
        .stance_foot = .left,
    };
    const p1 = dcm.planPushRecovery(params, st1);
    if (p1.zero_step_capturable or p1.capture_steps_needed != 1) return false;
    if (p1.target_foothold.y >= -params.min_lateral_clearance + 1e-6) return false;
    if (p1.residual_dcm_err > 1e-3) return false;

    // KAT 3: Lateral push TOWARD the swing side past self-collision clearance (e.g. inward push)
    // Left stance pushed +Y must clamp right swing foot at y <= -min_lateral_clearance
    const st2 = BipedState{
        .com_pos = .{ .x = 0.0, .y = 0.05 },
        .com_vel = .{ .x = 0.0, .y = 0.50 },
        .stance_pos = .{ .x = 0.0, .y = 0.0 },
        .stance_yaw = 0.0,
        .stance_foot = .left,
    };
    const p2 = dcm.planPushRecovery(params, st2);
    if (p2.target_foothold.y > -params.min_lateral_clearance + 1e-9) return false;

    // KAT 4: Analytical LIPM RK4 step check: x(t) = cmp + (x0 - cmp)*cosh(w0*t) + (v0/w0)*sinh(w0*t)
    var sim_p = Vec2{ .x = 0.05, .y = -0.03 };
    var sim_v = Vec2{ .x = 0.20, .y = -0.40 };
    const cmp = Vec2{ .x = 0.0, .y = 0.0 };
    const t_end = 0.25;
    const substeps: usize = 50;
    const dt = t_end / @as(f64, @floatFromInt(substeps));
    var s: usize = 0;
    while (s < substeps) : (s += 1) {
        dcm.stepLipmRk4(&sim_p, &sim_v, cmp, w0, dt);
    }
    const exact_x = 0.05 * math.cosh(w0 * t_end) + (0.20 / w0) * math.sinh(w0 * t_end);
    const exact_y = -0.03 * math.cosh(w0 * t_end) + (-0.40 / w0) * math.sinh(w0 * t_end);
    if (@abs(sim_p.x - exact_x) > 1e-8 or @abs(sim_p.y - exact_y) > 1e-8) return false;

    checksum.* = fnv1a64(checksum.*, quantizeF64(p1.target_foothold.x, 1e6));
    checksum.* = fnv1a64(checksum.*, quantizeF64(p1.target_foothold.y, 1e6));
    checksum.* = fnv1a64(checksum.*, quantizeF64(p2.target_foothold.y, 1e6));
    checksum.* = fnv1a64(checksum.*, quantizeF64(sim_p.x, 1e6));
    return true;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();

    var checksum: u64 = 14695981039346656037;
    if (!verifyKats(&checksum)) {
        return 0xDEAD0001;
    }

    const num_scenarios: usize = 48;
    const residuals = alloc.alloc(f64, num_scenarios) catch return 0xDEAD0002;

    var rng: u64 = 0x243f6a8885a308d3;
    var sc: usize = 0;
    while (sc < num_scenarios) : (sc += 1) {
        const z_c = 0.78 + @as(f64, @floatFromInt(splitmix64(&rng) % 24)) * 0.01;
        const params = BipedParams{ .com_height = z_c };
        const w0 = params.omega0();

        const stance_foot: dcm.StanceFoot = if ((sc & 1) == 0) .left else .right;
        const yaw = (@as(f64, @floatFromInt(splitmix64(&rng) % 628)) - 314.0) * 0.005;
        const push_vx = (@as(f64, @floatFromInt(splitmix64(&rng) % 180)) - 70.0) * 0.01;
        const push_vy = (@as(f64, @floatFromInt(splitmix64(&rng) % 220)) - 110.0) * 0.01;

        var state = BipedState{
            .com_pos = .{ .x = 0.02 * math.cos(yaw), .y = 0.02 * math.sin(yaw) },
            .com_vel = .{ .x = push_vx, .y = push_vy },
            .stance_pos = .{ .x = 0.0, .y = 0.0 },
            .stance_yaw = yaw,
            .stance_foot = stance_foot,
        };

        // Run a 3-step closed-loop push recovery simulation
        var total_residual: f64 = 0.0;
        var step_idx: usize = 0;
        while (step_idx < 3) : (step_idx += 1) {
            const plan = dcm.planPushRecovery(params, state);
            checksum = fnv1a64(checksum, @as(u64, plan.capture_steps_needed));
            checksum = fnv1a64(checksum, quantizeF64(plan.target_foothold.x, 1e4));
            checksum = fnv1a64(checksum, quantizeF64(plan.target_foothold.y, 1e4));
            checksum = fnv1a64(checksum, quantizeF64(plan.step_duration, 1e4));

            total_residual += plan.residual_dcm_err;
            if (plan.zero_step_capturable) break;

            // Integrate LIPM forward across the planned swing phase (200 Hz)
            const sim_steps: usize = 40;
            const dt = plan.step_duration / @as(f64, @floatFromInt(sim_steps));
            var k: usize = 0;
            while (k < sim_steps) : (k += 1) {
                const cur_dcm = dcm.computeDcm(state.com_pos, state.com_vel, w0);
                const cmp = dcm.clampPointToSupportPolygon(
                    cur_dcm,
                    state.stance_pos,
                    state.stance_yaw,
                    params.foot_half_len + params.flywheel_cmp_offset,
                    params.foot_half_width + params.flywheel_cmp_offset,
                );
                dcm.stepLipmRk4(&state.com_pos, &state.com_vel, cmp, w0, dt);
            }

            // Touchdown: transfer stance to the newly placed foothold
            state.stance_pos = plan.target_foothold;
            state.stance_foot = state.stance_foot.opposite();
        }
        residuals[sc] = total_residual;
        checksum = fnv1a64(checksum, quantizeF64(state.com_pos.x, 1e4));
        checksum = fnv1a64(checksum, quantizeF64(state.com_pos.y, 1e4));
    }

    // Sort residuals with std.sort to verify worst-case push ordering
    std.sort.pdq(f64, residuals, {}, std.sort.asc(f64));
    checksum = fnv1a64(checksum, quantizeF64(residuals[0], 1e4));
    checksum = fnv1a64(checksum, quantizeF64(residuals[num_scenarios / 2], 1e4));
    checksum = fnv1a64(checksum, quantizeF64(residuals[num_scenarios - 1], 1e4));

    return checksum;
}
