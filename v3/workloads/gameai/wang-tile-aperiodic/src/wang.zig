const std = @import("std");

pub const NUM_TILES: usize = 11;
pub const ALL_MASK: u16 = (1 << NUM_TILES) - 1;

/// Exact Jeandel-Rao minimal aperiodic 11-tile Wang set (East, North, West, South).
pub const Tile = extern struct {
    e: u32,
    n: u32,
    w: u32,
    s: u32,
};

pub const JEANDEL_RAO_TILES: [NUM_TILES]Tile = .{
    .{ .e = 2, .n = 4, .w = 2, .s = 1 },
    .{ .e = 2, .n = 2, .w = 2, .s = 0 },
    .{ .e = 1, .n = 1, .w = 3, .s = 1 },
    .{ .e = 1, .n = 2, .w = 3, .s = 2 },
    .{ .e = 3, .n = 1, .w = 3, .s = 3 },
    .{ .e = 0, .n = 1, .w = 3, .s = 1 },
    .{ .e = 0, .n = 0, .w = 0, .s = 1 },
    .{ .e = 3, .n = 1, .w = 0, .s = 2 },
    .{ .e = 0, .n = 2, .w = 1, .s = 2 },
    .{ .e = 1, .n = 2, .w = 1, .s = 4 },
    .{ .e = 3, .n = 3, .w = 1, .s = 2 },
};

pub const CompatTables = struct {
    allow_e: [NUM_TILES]u16, // tiles allowed to the East (right) of tile t
    allow_w: [NUM_TILES]u16, // tiles allowed to the West (left) of tile t
    allow_n: [NUM_TILES]u16, // tiles allowed to the North (up) of tile t
    allow_s: [NUM_TILES]u16, // tiles allowed to the South (down) of tile t
};

pub fn buildCompatTables() CompatTables {
    var tab: CompatTables = .{
        .allow_e = @splat(0),
        .allow_w = @splat(0),
        .allow_n = @splat(0),
        .allow_s = @splat(0),
    };
    for (0..NUM_TILES) |a| {
        for (0..NUM_TILES) |b| {
            const bit: u16 = @as(u16, 1) << @intCast(b);
            if (JEANDEL_RAO_TILES[a].e == JEANDEL_RAO_TILES[b].w) tab.allow_e[a] |= bit;
            if (JEANDEL_RAO_TILES[a].w == JEANDEL_RAO_TILES[b].e) tab.allow_w[a] |= bit;
            if (JEANDEL_RAO_TILES[a].n == JEANDEL_RAO_TILES[b].s) tab.allow_n[a] |= bit;
            if (JEANDEL_RAO_TILES[a].s == JEANDEL_RAO_TILES[b].n) tab.allow_s[a] |= bit;
        }
    }
    return tab;
}

pub const SolveOutcome = struct {
    grid: []u8,
    backtracks: u64,
    propagations: u64,
    tile_histogram: [NUM_TILES]u32,
};

const TrailEntry = struct {
    cell: u16,
    prev_mask: u16,
};

pub fn solveWangGrid(
    alloc: std.mem.Allocator,
    w: usize,
    h: usize,
    seed: u64,
    tabs: *const CompatTables,
) !SolveOutcome {
    const n = w * h;
    const domains = try alloc.alloc(u16, n);
    @memset(domains, ALL_MASK);

    // Deterministic boundary seeds so each run explores a distinct aperiodic patch
    const seed_tile_a: u4 = @intCast(seed % NUM_TILES);
    const seed_tile_b: u4 = @intCast((seed / 11 + 3) % NUM_TILES);
    domains[0] = @as(u16, 1) << seed_tile_a;
    if (w > 4 and h > 4) {
        domains[(h / 2) * w + (w / 2)] &= ~(@as(u16, 1) << seed_tile_b);
    }

    const trail = try alloc.alloc(TrailEntry, n * 16);
    var trail_len: usize = 0;

    const queue = try alloc.alloc(u16, n * 4);
    const in_queue = try alloc.alloc(bool, n);
    @memset(in_queue, false);

    // Deterministic per-cell tile trial order rotated by seed
    var order: [NUM_TILES]u8 = undefined;
    for (0..NUM_TILES) |i| {
        order[i] = @intCast((i + (seed % NUM_TILES)) % NUM_TILES);
    }

    var backtracks: u64 = 0;
    var propagations: u64 = 0;

    const Ctx = struct {
        w: usize,
        h: usize,
        n: usize,
        domains: []u16,
        tabs: *const CompatTables,
        trail: []TrailEntry,
        trail_len: *usize,
        queue: []u16,
        in_queue: []bool,
        order: [NUM_TILES]u8,
        backtracks: *u64,
        propagations: *u64,

        fn unionMask(mask: u16, lut: *const [NUM_TILES]u16) u16 {
            var m = mask;
            var acc: u16 = 0;
            while (m != 0) {
                const bit: u4 = @intCast(@ctz(m));
                m &= m - 1;
                acc |= lut[bit];
            }
            return acc;
        }

        fn propagate(self: *@This(), start_cell: ?u16) bool {
            var q_head: usize = 0;
            var q_tail: usize = 0;

            if (start_cell) |sc| {
                self.queue[q_tail] = sc;
                q_tail += 1;
                self.in_queue[sc] = true;
            } else {
                for (0..self.n) |idx| {
                    if (@popCount(self.domains[idx]) < NUM_TILES) {
                        self.queue[q_tail] = @intCast(idx);
                        q_tail += 1;
                        self.in_queue[idx] = true;
                    }
                }
            }

            while (q_head < q_tail) {
                const c = self.queue[q_head];
                q_head += 1;
                self.in_queue[c] = false;
                self.propagations.* += 1;

                const dom = self.domains[c];
                if (dom == 0) {
                    while (q_head < q_tail) : (q_head += 1) {
                        self.in_queue[self.queue[q_head]] = false;
                    }
                    return false;
                }

                const cx = @as(usize, c) % self.w;
                const cy = @as(usize, c) / self.w;

                const neighbors = [4]struct { active: bool, n_idx: usize, allowed: u16 }{
                    .{ .active = cx + 1 < self.w, .n_idx = @as(usize, c) + 1, .allowed = unionMask(dom, &self.tabs.allow_e) },
                    .{ .active = cx > 0, .n_idx = @as(usize, c) - 1, .allowed = unionMask(dom, &self.tabs.allow_w) },
                    .{ .active = cy + 1 < self.h, .n_idx = @as(usize, c) + self.w, .allowed = unionMask(dom, &self.tabs.allow_n) },
                    .{ .active = cy > 0, .n_idx = @as(usize, c) - self.w, .allowed = unionMask(dom, &self.tabs.allow_s) },
                };

                for (neighbors) |nb| {
                    if (!nb.active) continue;
                    const old_m = self.domains[nb.n_idx];
                    const new_m = old_m & nb.allowed;
                    if (new_m != old_m) {
                        if (self.trail_len.* < self.trail.len) {
                            self.trail[self.trail_len.*] = .{ .cell = @intCast(nb.n_idx), .prev_mask = old_m };
                            self.trail_len.* += 1;
                        }
                        self.domains[nb.n_idx] = new_m;
                        if (new_m == 0) {
                            while (q_head < q_tail) : (q_head += 1) {
                                self.in_queue[self.queue[q_head]] = false;
                            }
                            return false;
                        }
                        if (!self.in_queue[nb.n_idx]) {
                            self.queue[q_tail] = @intCast(nb.n_idx);
                            q_tail += 1;
                            self.in_queue[nb.n_idx] = true;
                        }
                    }
                }
            }
            return true;
        }

        fn rollback(self: *@This(), saved_len: usize) void {
            while (self.trail_len.* > saved_len) {
                self.trail_len.* -= 1;
                const e = self.trail[self.trail_len.*];
                self.domains[e.cell] = e.prev_mask;
            }
        }

        fn search(self: *@This(), depth: usize) bool {
            // MRV: pick unassigned cell with smallest domain (> 1)
            var best_cell: usize = std.math.maxInt(usize);
            var best_cnt: u32 = 99;
            for (0..self.n) |idx| {
                const cnt = @popCount(self.domains[idx]);
                if (cnt == 0) return false;
                if (cnt > 1 and cnt < best_cnt) {
                    best_cnt = cnt;
                    best_cell = idx;
                    if (cnt == 2) break;
                }
            }
            if (best_cell == std.math.maxInt(usize)) {
                return true; // All cells collapsed to singleton
            }

            const dom = self.domains[best_cell];
            const rot = (depth + best_cell) % NUM_TILES;
            for (0..NUM_TILES) |k| {
                const tid = self.order[(k + rot) % NUM_TILES];
                const bit: u16 = @as(u16, 1) << @intCast(tid);
                if ((dom & bit) == 0) continue;

                const saved = self.trail_len.*;
                self.trail[self.trail_len.*] = .{ .cell = @intCast(best_cell), .prev_mask = dom };
                self.trail_len.* += 1;
                self.domains[best_cell] = bit;

                if (self.propagate(@intCast(best_cell)) and self.search(depth + 1)) {
                    return true;
                }
                self.rollback(saved);
                self.backtracks.* += 1;
            }
            return false;
        }
    };

    var ctx = Ctx{
        .w = w,
        .h = h,
        .n = n,
        .domains = domains,
        .tabs = tabs,
        .trail = trail,
        .trail_len = &trail_len,
        .queue = queue,
        .in_queue = in_queue,
        .order = order,
        .backtracks = &backtracks,
        .propagations = &propagations,
    };

    _ = ctx.propagate(null);
    _ = ctx.search(0);

    const grid = try alloc.alloc(u8, n);
    var hist: [NUM_TILES]u32 = @splat(0);
    for (0..n) |i| {
        const d = domains[i];
        const tid: u8 = if (d != 0) @intCast(@ctz(d)) else 0;
        grid[i] = tid;
        if (tid < NUM_TILES) hist[tid] += 1;
    }

    return .{
        .grid = grid,
        .backtracks = backtracks,
        .propagations = propagations,
        .tile_histogram = hist,
    };
}
