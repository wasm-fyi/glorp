const std = @import("std");
const ws = @import("world_state.zig");
const act_mod = @import("actions.zig");

const WorldState = ws.WorldState;
const Action = act_mod.Action;

pub const PlanResult = struct {
    found: bool,
    total_cost: u32,
    expanded: u32,
    steps: []const u16,
};

const NodeRecord = struct {
    state: WorldState,
    g_cost: u32,
    f_cost: u32,
    parent_idx: i32,
    action_id: u16,
};

const QueueItem = struct {
    node_idx: u32,
    f_cost: u32,
    h_cost: u32,
};

fn compareQueue(_: void, a: QueueItem, b: QueueItem) std.math.Order {
    if (a.f_cost < b.f_cost) return .lt;
    if (a.f_cost > b.f_cost) return .gt;
    if (a.h_cost < b.h_cost) return .lt;
    if (a.h_cost > b.h_cost) return .gt;
    return std.math.order(a.node_idx, b.node_idx);
}

const StateKey = struct {
    values: u64,
    care: u64,
};

pub fn planRegressive(
    allocator: std.mem.Allocator,
    start: WorldState,
    goal: WorldState,
    actions: []const Action,
    cost_bias: u32,
    max_expansions: u32,
) !PlanResult {
    if (WorldState.satisfies(start, goal)) {
        return .{
            .found = true,
            .total_cost = 0,
            .expanded = 0,
            .steps = &.{},
        };
    }

    var nodes = std.ArrayList(NodeRecord).empty;
    var closed = std.AutoHashMap(StateKey, u32).init(allocator);
    var open = std.PriorityQueue(QueueItem, void, compareQueue).empty;

    const canon_goal = goal.canonical();
    const h0 = WorldState.unsatisfiedBits(start, canon_goal);
    try nodes.append(allocator, .{
        .state = canon_goal,
        .g_cost = 0,
        .f_cost = h0,
        .parent_idx = -1,
        .action_id = 0xFFFF,
    });
    try open.push(allocator, .{ .node_idx = 0, .f_cost = h0, .h_cost = h0 });
    try closed.put(.{ .values = canon_goal.values, .care = canon_goal.care }, 0);

    var expanded: u32 = 0;
    while (open.pop()) |cur_q| {
        const cur_idx = cur_q.node_idx;
        const cur = nodes.items[cur_idx];

        if (WorldState.satisfies(start, cur.state)) {
            // Reconstruct forward execution order:
            // In regressive search, parent of node is closer to the goal, so
            // walking cur -> root naturally yields the forward action order!
            var seq = std.ArrayList(u16).empty;
            var walk: i32 = @intCast(cur_idx);
            while (walk >= 0) {
                const rec = nodes.items[@intCast(walk)];
                if (rec.action_id != 0xFFFF) {
                    try seq.append(allocator, rec.action_id);
                }
                walk = rec.parent_idx;
            }
            return .{
                .found = true,
                .total_cost = cur.g_cost,
                .expanded = expanded,
                .steps = try seq.toOwnedSlice(allocator),
            };
        }

        expanded += 1;
        if (expanded >= max_expansions) break;

        for (actions) |a| {
            const next_opt = WorldState.regress(cur.state, a.pre, a.eff);
            if (next_opt) |next_state| {
                const dynamic_penalty: u32 = if ((cost_bias & 1) != 0 and a.eff.get(.alarm_active)) 3 else 0;
                const step_cost = a.base_cost + dynamic_penalty;
                const new_g = cur.g_cost + step_cost;
                const key = StateKey{ .values = next_state.values, .care = next_state.care };

                if (closed.get(key)) |prev_g| {
                    if (new_g >= prev_g) continue;
                }
                try closed.put(key, new_g);

                const h = WorldState.unsatisfiedBits(start, next_state);
                const new_f = new_g + h;
                const new_idx: u32 = @intCast(nodes.items.len);
                try nodes.append(allocator, .{
                    .state = next_state,
                    .g_cost = new_g,
                    .f_cost = new_f,
                    .parent_idx = @intCast(cur_idx),
                    .action_id = a.id,
                });
                try open.push(allocator, .{ .node_idx = new_idx, .f_cost = new_f, .h_cost = h });
            }
        }
    }

    return .{
        .found = false,
        .total_cost = 0,
        .expanded = expanded,
        .steps = &.{},
    };
}

pub fn verifyAndSimulatePlan(start: WorldState, goal: WorldState, steps: []const u16, actions: []const Action) struct { ok: bool, end_state: WorldState } {
    var cur = start;
    for (steps) |aid| {
        if (aid >= actions.len) return .{ .ok = false, .end_state = cur };
        const a = actions[aid];
        if (WorldState.applyForward(cur, a.pre, a.eff)) |next| {
            cur = next;
        } else {
            return .{ .ok = false, .end_state = cur };
        }
    }
    return .{ .ok = WorldState.satisfies(cur, goal), .end_state = cur };
}
