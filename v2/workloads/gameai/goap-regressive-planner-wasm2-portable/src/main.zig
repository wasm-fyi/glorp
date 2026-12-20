const std = @import("std");
const ws = @import("world_state.zig");
const act_mod = @import("actions.zig");
const planner = @import("planner.zig");

const WorldState = ws.WorldState;
const Bit = ws.Bit;

/// 4 MiB static arena inside Memory64 linear memory, reset on every benchmark() call.
var g_heap_buf: [4 * 1024 * 1024]u8 = undefined;

fn makeScenarioStart(idx: u32) WorldState {
    var s = WorldState{ .values = 0, .care = ~@as(u64, 0) };
    s.set(.at_courtyard, true);
    s.set(.power_on, true);
    s.set(.cameras_active, true);
    s.set(.turret_online, true);
    s.set(.door_locked, true);
    s.set(.guard_patrolling, true);
    s.set(.intel_encrypted, true);

    switch (idx & 7) {
        0 => {
            s.set(.has_knife, true);
            s.set(.has_hacking_rig, true);
            s.set(.has_lockpick, true);
        },
        1 => {
            s.set(.has_knife, true);
            s.set(.has_pistol, true);
            s.set(.has_ammo_pouch, true);
            s.set(.has_hacking_rig, true);
        },
        2 => {
            s.set(.has_knife, true);
            s.set(.has_lockpick, true);
            s.set(.has_hacking_rig, true);
            s.set(.injured, true);
        },
        3 => {
            s.set(.has_knife, true);
            s.set(.has_hacking_rig, true);
            s.set(.alarm_active, true);
        },
        4 => {
            s.set(.has_knife, true);
            s.set(.has_keycard, true);
            s.set(.has_hacking_rig, true);
        },
        5 => {
            s.set(.has_knife, true);
            s.set(.has_lockpick, true);
            s.set(.has_emp_grenade, true);
            s.set(.has_hacking_rig, true);
        },
        6 => {
            s.set(.has_knife, true);
            s.set(.has_pistol, true);
            s.set(.has_ammo_pouch, true);
            s.set(.has_smoke_grenade, true);
            s.set(.has_hacking_rig, true);
        },
        else => {
            s.set(.has_knife, true);
            s.set(.has_lockpick, true);
            s.set(.has_hacking_rig, true);
            s.set(.stamina_low, true);
        },
    }
    return s;
}

fn makeScenarioGoal(idx: u32) WorldState {
    var g = WorldState{};
    switch (idx & 3) {
        0 => {
            g.set(.exfil_reached, true);
            g.set(.intel_acquired, true);
        },
        1 => {
            g.set(.exfil_reached, true);
            g.set(.intel_encrypted, false);
            g.set(.alarm_active, false);
        },
        2 => {
            g.set(.commander_neutralized, true);
            g.set(.intel_acquired, true);
            g.set(.turret_online, false);
        },
        else => {
            g.set(.exfil_reached, true);
            g.set(.guard_neutralized, true);
            g.set(.cameras_active, false);
        },
    }
    return g;
}

/// Vectorized SIMD checksum mixer combining 4-lane cost/expansion/plan signatures.
fn mixPlanSimd(acc: @Vector(4, i32), cost: u32, expanded: u32, steps_len: u32, ok_flag: u32) @Vector(4, i32) {
    const cur: @Vector(4, i32) = .{
        @bitCast(cost),
        @bitCast(expanded),
        @bitCast(steps_len),
        @bitCast(ok_flag),
    };
    const mult: @Vector(4, i32) = .{ 131, 257, 521, 1031 };
    return acc *% mult +% cur;
}

export fn benchmark() callconv(.c) u64 {
    var lib_buf: [40]act_mod.Action = undefined;
    const actions = act_mod.buildActionLibrary(&lib_buf);

    var digest: u64 = 0x474F_4150_5A49_4731;
    var simd_acc: @Vector(4, i32) = .{ 17, 31, 53, 97 };

    for (0..16) |sc_idx| {
        var fba = std.heap.FixedBufferAllocator.init(&g_heap_buf);
        const alloc = fba.allocator();

        const start = makeScenarioStart(@intCast(sc_idx));
        const goal = makeScenarioGoal(@intCast(sc_idx >> 1));

        const res = planner.planRegressive(alloc, start, goal, actions, @intCast(sc_idx), 4096) catch unreachable;
        const sim = planner.verifyAndSimulatePlan(start, goal, res.steps, actions);

        digest = std.hash.Fnv1a_64.hash(std.mem.asBytes(&res.total_cost)) ^ (digest *% 1099511628211);
        digest ^= @as(u64, res.expanded) << 17;
        digest ^= @as(u64, @intFromBool(res.found and sim.ok)) << 48;
        for (res.steps) |step| {
            digest = (digest ^ @as(u64, step)) *% 1099511628211;
        }
        simd_acc = mixPlanSimd(simd_acc, res.total_cost, res.expanded, @intCast(res.steps.len), @intFromBool(sim.ok));

        // Dynamic world perturbation mid-plan: inject unexpected alarm + guard alert, then replan
        if (res.found and res.steps.len >= 2) {
            var mid_state = start;
            const split = res.steps.len / 2;
            const partial = planner.verifyAndSimulatePlan(start, WorldState{}, res.steps[0..split], actions);
            mid_state = partial.end_state;
            mid_state.set(.alarm_active, true);
            mid_state.set(.guard_alert, true);

            const replan = planner.planRegressive(alloc, mid_state, goal, actions, @intCast(sc_idx + 1), 4096) catch unreachable;
            const resim = planner.verifyAndSimulatePlan(mid_state, goal, replan.steps, actions);
            digest = (digest ^ replan.total_cost ^ @as(u64, @intFromBool(resim.ok))) *% 1099511628211;
            for (replan.steps) |step| {
                digest = (digest ^ @as(u64, step)) *% 1099511628211;
            }
        }
    }

    const simd_arr: [4]i32 = simd_acc;
    for (simd_arr) |lane| {
        digest = (digest ^ @as(u64, @as(u32, @bitCast(lane)))) *% 1099511628211;
    }
    return digest;
}
