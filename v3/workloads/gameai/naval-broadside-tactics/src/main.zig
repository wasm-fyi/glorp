const std = @import("std");

extern "naval_mem" fn naval_mem_reset() void;
extern "naval_mem" fn naval_mem_upload_lut(src_ptr: u64, byte_len: u64) void;
extern "naval_mem" fn naval_mem_archive_records(slot: u64, src_ptr: u64, count: u64) void;
extern "naval_mem" fn naval_mem_eval_salvo(slot: u64, count: u64) i32;

const SEA_W: usize = 32;
const SEA_H: usize = 32;
const SEA_N: usize = SEA_W * SEA_H;
const NUM_DIRS: usize = 8;

var heap_buf: [262144]u8 align(16) = undefined;

const HullClass = enum(usize) {
    frigate = 0,
    brigantine = 1,
    ship_of_line = 2,
};

const Ship = struct {
    x: f32,
    y: f32,
    heading: f32,
    speed: f32,
    turn_rate: f32,
    muzzle_vel: f32,
    hull: HullClass,
    reload_timer: f32,
};

const SalvoRecord = extern struct {
    lead_angle: f32,
    tof: f32,
    hit_prob: f32,
    broadside_align: f32,
};

const PolarLUT = struct {
    table: [3][360]f32,

    fn init() PolarLUT {
        var lut: PolarLUT = undefined;
        const base_max = [3]f32{ 11.5, 10.2, 8.6 };
        const irons_deg = [3]f32{ 30.0, 35.0, 42.0 };
        for (0..3) |c| {
            for (0..360) |deg| {
                const a: f32 = if (deg <= 180) @floatFromInt(deg) else @floatFromInt(360 - deg);
                if (a < irons_deg[c]) {
                    // In irons: stall / drift backward
                    lut.table[c][deg] = 0.65 * (a / irons_deg[c]);
                } else {
                    const t = (a - irons_deg[c]) / (180.0 - irons_deg[c]);
                    // Peak on beam/broad reach (~105 deg), slight dip dead downwind
                    const reach_curve = std.math.sin(t * std.math.pi * 0.78 + 0.25);
                    lut.table[c][deg] = base_max[c] * (0.38 + 0.62 * reach_curve);
                }
            }
        }
        return lut;
    }

    fn speedAt(self: *const PolarLUT, hull: HullClass, rel_wind_rad: f32, wind_knots: f32) f32 {
        var deg = @mod(rel_wind_rad * (180.0 / std.math.pi), 360.0);
        if (deg < 0.0) deg += 360.0;
        const d0: usize = @intFromFloat(@floor(deg));
        const d1: usize = (d0 + 1) % 360;
        const frac = deg - @as(f32, @floatFromInt(d0));
        const c = @intFromEnum(hull);
        const s0 = self.table[c][d0];
        const s1 = self.table[c][d1];
        return (s0 + (s1 - s0) * frac) * (wind_knots / 14.0);
    }
};

fn buildSeaObstacles(shoals: *[SEA_N]u8) void {
    @memset(shoals, 0);
    // Archipelago reef channels forcing wind-relative tacking decisions
    for (6..14) |y| {
        for (10..14) |x| shoals[y * SEA_W + x] = 1;
    }
    for (17..25) |y| {
        for (18..22) |x| shoals[y * SEA_W + x] = 1;
    }
    for (9..16) |y| {
        shoals[y * SEA_W + 24] = 1;
        shoals[y * SEA_W + 25] = 1;
    }
}

const TackNode = struct {
    state: usize, // (cell * NUM_DIRS) + dir
    cost: f32,
};

fn tackNodeLess(_: void, a: TackNode, b: TackNode) std.math.Order {
    return std.math.order(a.cost, b.cost);
}

/// Plans optimal wind-relative tacking route across heading-augmented 32x32 sea grid.
fn planTackingRoute(
    alloc: std.mem.Allocator,
    lut: *const PolarLUT,
    shoals: *const [SEA_N]u8,
    hull: HullClass,
    wind_dir: f32,
    wind_knots: f32,
    sx: usize,
    sy: usize,
    gx: usize,
    gy: usize,
) !struct { cost: f32, tacks: u32, steps: u32 } {
    const total_states = SEA_N * NUM_DIRS;
    const dist = try alloc.alloc(f32, total_states);
    const parent = try alloc.alloc(i32, total_states);
    @memset(dist, 1.0e9);
    @memset(parent, -1);

    const dx_tbl = [8]i32{ 1, 1, 0, -1, -1, -1, 0, 1 };
    const dy_tbl = [8]i32{ 0, 1, 1, 1, 0, -1, -1, -1 };
    const step_len = [8]f32{ 1.0, 1.4142135, 1.0, 1.4142135, 1.0, 1.4142135, 1.0, 1.4142135 };
    const dir_rad = [8]f32{
        0.0,
        std.math.pi * 0.25,
        std.math.pi * 0.5,
        std.math.pi * 0.75,
        std.math.pi,
        std.math.pi * 1.25,
        std.math.pi * 1.5,
        std.math.pi * 1.75,
    };

    var pq: std.PriorityQueue(TackNode, void, tackNodeLess) = .empty;
    const start_cell = sy * SEA_W + sx;
    const init_state = start_cell * NUM_DIRS + 0;
    dist[init_state] = 0.0;
    try pq.push(alloc, .{ .state = init_state, .cost = 0.0 });

    var best_goal_state: ?usize = null;
    var best_goal_cost: f32 = 1.0e9;

    while (pq.pop()) |cur| {
        if (cur.cost > dist[cur.state]) continue;
        const cell = cur.state / NUM_DIRS;
        const prev_dir = cur.state % NUM_DIRS;
        const cx = cell % SEA_W;
        const cy = cell / SEA_W;

        if (cx == gx and cy == gy) {
            best_goal_state = cur.state;
            best_goal_cost = cur.cost;
            break;
        }

        for (0..NUM_DIRS) |nd| {
            const nx_i = @as(i32, @intCast(cx)) + dx_tbl[nd];
            const ny_i = @as(i32, @intCast(cy)) + dy_tbl[nd];
            if (nx_i < 0 or nx_i >= SEA_W or ny_i < 0 or ny_i >= SEA_H) continue;
            const nx: usize = @intCast(nx_i);
            const ny: usize = @intCast(ny_i);
            const ncell = ny * SEA_W + nx;
            if (shoals[ncell] != 0) continue;

            // Wind-relative sailing speed along candidate heading
            const rel_wind = dir_rad[nd] - wind_dir;
            const spd = @max(lut.speedAt(hull, rel_wind, wind_knots), 0.35);

            // Turn / tacking momentum loss penalty when changing heading across wind
            var ddir = if (nd > prev_dir) nd - prev_dir else prev_dir - nd;
            if (ddir > 4) ddir = 8 - ddir;
            const tack_penalty: f32 = @as(f32, @floatFromInt(ddir)) * 0.42;

            const ncost = cur.cost + (step_len[nd] * 10.0 / spd) + tack_penalty;
            const nstate = ncell * NUM_DIRS + nd;
            if (ncost < dist[nstate]) {
                dist[nstate] = ncost;
                parent[nstate] = @intCast(cur.state);
                try pq.push(alloc, .{ .state = nstate, .cost = ncost });
            }
        }
    }

    var tacks: u32 = 0;
    var steps: u32 = 0;
    if (best_goal_state) |gs| {
        var cur: i32 = @intCast(gs);
        var last_dir: usize = gs % NUM_DIRS;
        while (cur >= 0) {
            const ucur: usize = @intCast(cur);
            const d = ucur % NUM_DIRS;
            if (d != last_dir) {
                tacks += 1;
                last_dir = d;
            }
            steps += 1;
            cur = parent[ucur];
        }
    }
    return .{ .cost = best_goal_cost, .tacks = tacks, .steps = steps };
}

fn wrapAngle(a: f32) f32 {
    var r = @mod(a + std.math.pi, 2.0 * std.math.pi);
    if (r < 0.0) r += 2.0 * std.math.pi;
    return r - std.math.pi;
}

/// Solves quadratic moving-target ballistic lead for broadside cannons.
fn solveBroadsideLead(shooter: *const Ship, target: *const Ship) SalvoRecord {
    const rx = target.x - shooter.x;
    const ry = target.y - shooter.y;
    const tvx = target.speed * std.math.cos(target.heading);
    const tvy = target.speed * std.math.sin(target.heading);
    const svx = shooter.speed * std.math.cos(shooter.heading) * 0.25;
    const svy = shooter.speed * std.math.sin(shooter.heading) * 0.25;

    const rvx = tvx - svx;
    const rvy = tvy - svy;
    const s = shooter.muzzle_vel;

    const a = rvx * rvx + rvy * rvy - s * s;
    const b = 2.0 * (rx * rvx + ry * rvy);
    const c = rx * rx + ry * ry;

    var tof: f32 = std.math.sqrt(c) / s;
    const disc = b * b - 4.0 * a * c;
    if (disc >= 0.0 and @abs(a) > 1.0e-5) {
        const sd = std.math.sqrt(disc);
        const t1 = (-b - sd) / (2.0 * a);
        const t2 = (-b + sd) / (2.0 * a);
        if (t1 > 0.0 and t2 > 0.0) {
            tof = @min(t1, t2);
        } else if (t1 > 0.0) {
            tof = t1;
        } else if (t2 > 0.0) {
            tof = t2;
        }
    }

    const aim_x = rx + rvx * tof;
    const aim_y = ry + rvy * tof;
    const aim_angle = std.math.atan2(aim_y, aim_x);

    // Broadside arcs: port (+pi/2) and starboard (-pi/2), +-0.38 rad traverse
    const port_err = @abs(wrapAngle(aim_angle - (shooter.heading + std.math.pi * 0.5)));
    const stbd_err = @abs(wrapAngle(aim_angle - (shooter.heading - std.math.pi * 0.5)));
    const best_err = @min(port_err, stbd_err);

    const align_score = @max(0.0, 1.0 - best_err / 0.42);
    const dist = std.math.sqrt(c);
    const hit_prob = align_score * std.math.exp(-dist / 160.0);

    return .{
        .lead_angle = aim_angle,
        .tof = tof,
        .hit_prob = hit_prob,
        .broadside_align = align_score,
    };
}

pub export fn benchmark() u64 {
    naval_mem_reset();
    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();

    const lut = PolarLUT.init();
    naval_mem_upload_lut(@intFromPtr(&lut.table), @sizeOf(@TypeOf(lut.table)));

    var shoals: [SEA_N]u8 = undefined;
    buildSeaObstacles(&shoals);

    var hasher = std.hash.XxHash64.init(0x4E4156414C5633);

    // 1. Plan wind-relative tacking routes under 4 wind directions & 3 hull classes
    const wind_dirs = [4]f32{ 0.15, 1.40, 2.85, -1.10 };
    for (0..4) |w_idx| {
        const hull: HullClass = @enumFromInt(w_idx % 3);
        const route = planTackingRoute(
            alloc,
            &lut,
            &shoals,
            hull,
            wind_dirs[w_idx],
            14.5 + @as(f32, @floatFromInt(w_idx)) * 1.5,
            2,
            3,
            29,
            28,
        ) catch unreachable;
        const q_cost: u64 = @intFromFloat(route.cost * 1000.0);
        hasher.update(std.mem.asBytes(&q_cost));
        hasher.update(std.mem.asBytes(&route.tacks));
        hasher.update(std.mem.asBytes(&route.steps));
    }

    // 2. Simulate 4 naval broadside engagements with hull turn dynamics & ballistic lead solver
    var player = Ship{
        .x = 20.0,
        .y = 45.0,
        .heading = 0.3,
        .speed = 8.0,
        .turn_rate = 0.28,
        .muzzle_vel = 68.0,
        .hull = .frigate,
        .reload_timer = 0.0,
    };
    var enemy = Ship{
        .x = 85.0,
        .y = 58.0,
        .heading = 2.6,
        .speed = 7.2,
        .turn_rate = 0.22,
        .muzzle_vel = 62.0,
        .hull = .ship_of_line,
        .reload_timer = 0.0,
    };

    var records: [64]SalvoRecord = undefined;
    const dt: f32 = 0.25;
    const wind_angle: f32 = 0.75;

    for (0..4) |slot| {
        for (0..64) |step| {
            // Steer player to present broadside while keeping out of irons
            const dx = enemy.x - player.x;
            const dy = enemy.y - player.y;
            const los = std.math.atan2(dy, dx);
            const desired_heading = los + std.math.pi * 0.5;
            const herr = wrapAngle(desired_heading - player.heading);
            const turn = std.math.clamp(herr, -player.turn_rate * dt, player.turn_rate * dt);
            player.heading = wrapAngle(player.heading + turn);
            player.speed = lut.speedAt(player.hull, player.heading - wind_angle, 15.0);

            // Enemy maneuvers smoothly along sinusoidal evasive arc
            const e_turn = 0.14 * std.math.sin(@as(f32, @floatFromInt(step + slot * 7)) * 0.15) * dt;
            enemy.heading = wrapAngle(enemy.heading + e_turn);
            enemy.speed = lut.speedAt(enemy.hull, enemy.heading - wind_angle, 15.0);

            player.x += player.speed * std.math.cos(player.heading) * dt;
            player.y += player.speed * std.math.sin(player.heading) * dt;
            enemy.x += enemy.speed * std.math.cos(enemy.heading) * dt;
            enemy.y += enemy.speed * std.math.sin(enemy.heading) * dt;

            records[step] = solveBroadsideLead(&player, &enemy);
        }

        naval_mem_archive_records(@intCast(slot), @intFromPtr(&records), 64);
        const score = naval_mem_eval_salvo(@intCast(slot), 64);
        hasher.update(std.mem.asBytes(&score));
        hasher.update(std.mem.sliceAsBytes(&records));
    }

    return hasher.final();
}
