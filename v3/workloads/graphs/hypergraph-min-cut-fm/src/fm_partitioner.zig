const std = @import("std");
const hg_mod = @import("hypergraph.zig");

const NONE: u32 = std.math.maxInt(u32);

const GainBuckets = struct {
    max_gain: i32,
    head: []u32,
    prev: []u32,
    next: []u32,
    in_bucket: []bool,
    cur_max_idx: i32,
    count: u32,

    fn init(alloc: std.mem.Allocator, num_cells: u32, max_gain: i32) !GainBuckets {
        const span: usize = @intCast(2 * max_gain + 1);
        const head = try alloc.alloc(u32, span);
        @memset(head, NONE);
        const prev = try alloc.alloc(u32, num_cells);
        const next = try alloc.alloc(u32, num_cells);
        const in_bucket = try alloc.alloc(bool, num_cells);
        @memset(prev, NONE);
        @memset(next, NONE);
        @memset(in_bucket, false);
        return .{
            .max_gain = max_gain,
            .head = head,
            .prev = prev,
            .next = next,
            .in_bucket = in_bucket,
            .cur_max_idx = -1,
            .count = 0,
        };
    }

    fn reset(self: *GainBuckets) void {
        @memset(self.head, NONE);
        @memset(self.in_bucket, false);
        self.cur_max_idx = -1;
        self.count = 0;
    }

    fn insert(self: *GainBuckets, cell: u32, gain: i32) void {
        const idx: i32 = gain + self.max_gain;
        const uidx: usize = @intCast(idx);
        const old_head = self.head[uidx];
        self.prev[cell] = NONE;
        self.next[cell] = old_head;
        if (old_head != NONE) {
            self.prev[old_head] = cell;
        }
        self.head[uidx] = cell;
        self.in_bucket[cell] = true;
        if (idx > self.cur_max_idx) {
            self.cur_max_idx = idx;
        }
        self.count += 1;
    }

    fn remove(self: *GainBuckets, cell: u32, gain: i32) void {
        if (!self.in_bucket[cell]) return;
        const idx: usize = @intCast(gain + self.max_gain);
        const p = self.prev[cell];
        const n = self.next[cell];
        if (p != NONE) {
            self.next[p] = n;
        } else {
            self.head[idx] = n;
        }
        if (n != NONE) {
            self.prev[n] = p;
        }
        self.prev[cell] = NONE;
        self.next[cell] = NONE;
        self.in_bucket[cell] = false;
        self.count -= 1;
        if (self.count == 0) {
            self.cur_max_idx = -1;
        } else {
            while (self.cur_max_idx >= 0 and self.head[@intCast(self.cur_max_idx)] == NONE) {
                self.cur_max_idx -= 1;
            }
        }
    }

    fn topGain(self: *const GainBuckets) i32 {
        return self.cur_max_idx - self.max_gain;
    }

    fn peekBest(self: *const GainBuckets) ?u32 {
        if (self.cur_max_idx < 0) return null;
        const c = self.head[@intCast(self.cur_max_idx)];
        if (c == NONE) return null;
        return c;
    }
};

pub const FmResult = struct {
    initial_cut: u64,
    final_cut: u64,
    w0: u32,
    w1: u32,
    passes: u32,
    total_moves: u32,
    simd_sig: u64,
};

const FmWorkspace = struct {
    hg: *const hg_mod.Hypergraph,
    side: []u8,
    locked: []bool,
    gain: []i32,
    count0: []u32,
    count1: []u32,
    b0: GainBuckets,
    b1: GainBuckets,
    move_cell: []u32,
    move_cut: []u64,
    move_w0: []u32,
    min_w0: u32,
    max_w0: u32,
    w0: u32,
    cur_cut: u64,
};

fn computeInitialState(ws: *FmWorkspace) void {
    const hg = ws.hg;
    @memset(ws.count0, 0);
    @memset(ws.count1, 0);
    @memset(ws.locked, false);
    ws.b0.reset();
    ws.b1.reset();

    var w0: u32 = 0;
    for (0..hg.num_cells) |ci| {
        if (ws.side[ci] == 0) w0 += hg.cell_weight[ci];
    }
    ws.w0 = w0;

    var cut: u64 = 0;
    for (0..hg.num_nets) |ni| {
        const s = hg.net_head[ni];
        const e = hg.net_head[ni + 1];
        if (s == e) continue;
        var c0: u32 = 0;
        var c1: u32 = 0;
        for (s..e) |pi| {
            if (ws.side[hg.net_pins[pi]] == 0) {
                c0 += 1;
            } else {
                c1 += 1;
            }
        }
        ws.count0[ni] = c0;
        ws.count1[ni] = c1;
        if (c0 > 0 and c1 > 0) {
            cut += hg.net_weight[ni];
        }
    }
    ws.cur_cut = cut;

    for (0..hg.num_cells) |ci| {
        const c: u32 = @intCast(ci);
        const s = ws.side[c];
        var g: i32 = 0;
        for (hg.cell_head[c]..hg.cell_head[c + 1]) |ni_idx| {
            const ni = hg.cell_nets[ni_idx];
            const nw: i32 = @intCast(hg.net_weight[ni]);
            const fs = if (s == 0) ws.count0[ni] else ws.count1[ni];
            const ts = if (s == 0) ws.count1[ni] else ws.count0[ni];
            if (fs == 1) g += nw;
            if (ts == 0) g -= nw;
        }
        ws.gain[c] = g;
        if (s == 0) {
            ws.b0.insert(c, g);
        } else {
            ws.b1.insert(c, g);
        }
    }
}

fn adjustCellGain(ws: *FmWorkspace, cell: u32, delta: i32) void {
    if (ws.locked[cell]) return;
    const old_g = ws.gain[cell];
    const new_g = old_g + delta;
    if (ws.side[cell] == 0) {
        ws.b0.remove(cell, old_g);
        ws.gain[cell] = new_g;
        ws.b0.insert(cell, new_g);
    } else {
        ws.b1.remove(cell, old_g);
        ws.gain[cell] = new_g;
        ws.b1.insert(cell, new_g);
    }
}

fn moveCellAndUpdateGains(ws: *FmWorkspace, cell: u32) void {
    const hg = ws.hg;
    const from_side = ws.side[cell];
    const to_side: u8 = 1 - from_side;
    const g = ws.gain[cell];

    if (from_side == 0) {
        ws.b0.remove(cell, g);
        ws.w0 -= hg.cell_weight[cell];
    } else {
        ws.b1.remove(cell, g);
        ws.w0 += hg.cell_weight[cell];
    }
    ws.locked[cell] = true;
    ws.cur_cut = @intCast(@as(i64, @intCast(ws.cur_cut)) - @as(i64, g));

    for (hg.cell_head[cell]..hg.cell_head[cell + 1]) |idx| {
        const ni = hg.cell_nets[idx];
        const nw: i32 = @intCast(hg.net_weight[ni]);
        const ps = hg.net_head[ni];
        const pe = hg.net_head[ni + 1];

        const t_before = if (to_side == 1) ws.count1[ni] else ws.count0[ni];
        if (t_before == 0) {
            for (ps..pe) |pi| {
                adjustCellGain(ws, hg.net_pins[pi], nw);
            }
        } else if (t_before == 1) {
            for (ps..pe) |pi| {
                const u = hg.net_pins[pi];
                if (u != cell and ws.side[u] == to_side) {
                    adjustCellGain(ws, u, -nw);
                    break;
                }
            }
        }

        if (from_side == 0) {
            ws.count0[ni] -= 1;
            ws.count1[ni] += 1;
        } else {
            ws.count1[ni] -= 1;
            ws.count0[ni] += 1;
        }

        const f_after = if (from_side == 0) ws.count0[ni] else ws.count1[ni];
        if (f_after == 0) {
            for (ps..pe) |pi| {
                adjustCellGain(ws, hg.net_pins[pi], -nw);
            }
        } else if (f_after == 1) {
            for (ps..pe) |pi| {
                const u = hg.net_pins[pi];
                if (u != cell and ws.side[u] == from_side) {
                    adjustCellGain(ws, u, nw);
                    break;
                }
            }
        }
    }
    ws.side[cell] = to_side;
}

fn findBestMove(ws: *const FmWorkspace) ?u32 {
    const hg = ws.hg;
    const c0_opt = ws.b0.peekBest();
    const c1_opt = ws.b1.peekBest();

    const ok0 = if (c0_opt) |c0| (ws.w0 - hg.cell_weight[c0] >= ws.min_w0) else false;
    const ok1 = if (c1_opt) |c1| (ws.w0 + hg.cell_weight[c1] <= ws.max_w0) else false;

    if (ok0 and ok1) {
        const g0 = ws.b0.topGain();
        const g1 = ws.b1.topGain();
        if (g0 > g1) return c0_opt.?;
        if (g1 > g0) return c1_opt.?;
        // Tie-break toward better balance
        const half = hg.total_weight / 2;
        const d0 = if (ws.w0 > half) ws.w0 - half else half - ws.w0;
        const new_w0_if0 = ws.w0 - hg.cell_weight[c0_opt.?];
        const d_after0 = if (new_w0_if0 > half) new_w0_if0 - half else half - new_w0_if0;
        return if (d_after0 <= d0) c0_opt.? else c1_opt.?;
    }
    if (ok0) return c0_opt.?;
    if (ok1) return c1_opt.?;

    // Fallback: scan top buckets of side that improves balance
    if (c0_opt != null and ws.w0 > ws.max_w0) return c0_opt.?;
    if (c1_opt != null and ws.w0 < ws.min_w0) return c1_opt.?;
    return null;
}

fn runFmPassTail(ws: *FmWorkspace, pass_idx: u32, max_passes: u32, total_moves: *u32) u32 {
    if (pass_idx >= max_passes) return pass_idx;
    computeInitialState(ws);
    const start_cut = ws.cur_cut;
    const start_w0 = ws.w0;
    const half = ws.hg.total_weight / 2;

    var best_cut = start_cut;
    var best_diff: u32 = if (start_w0 > half) start_w0 - half else half - start_w0;
    var best_k: u32 = 0;

    var step: u32 = 0;
    while (step < ws.hg.num_cells) {
        const chosen = findBestMove(ws) orelse break;
        moveCellAndUpdateGains(ws, chosen);
        ws.move_cell[step] = chosen;
        ws.move_cut[step] = ws.cur_cut;
        ws.move_w0[step] = ws.w0;
        step += 1;

        const balanced = ws.w0 >= ws.min_w0 and ws.w0 <= ws.max_w0;
        if (balanced) {
            const diff = if (ws.w0 > half) ws.w0 - half else half - ws.w0;
            if (ws.cur_cut < best_cut or (ws.cur_cut == best_cut and diff < best_diff)) {
                best_cut = ws.cur_cut;
                best_diff = diff;
                best_k = step;
            }
        }
    }

    total_moves.* += step;

    // Roll back suffix after best_k
    var k: u32 = step;
    while (k > best_k) {
        k -= 1;
        const c = ws.move_cell[k];
        ws.side[c] = 1 - ws.side[c];
    }

    const verified_cut = ws.hg.exactCutCost(ws.side);
    if (verified_cut != best_cut) unreachable;

    if (best_k == 0 or best_cut >= start_cut) {
        return pass_idx + 1;
    }
    return @call(.always_tail, runFmPassTail, .{ ws, pass_idx + 1, max_passes, total_moves });
}

fn simdSideChecksum(side: []const u8, cell_weight: []const u32) u64 {
    const Vec4 = @Vector(4, i32);
    var acc: Vec4 = .{ 0x1234567, 0x7654321, 0x2468ace, 0x13579bd };
    var i: usize = 0;
    while (i + 4 <= side.len) : (i += 4) {
        const s: Vec4 = .{
            if (side[i] == 0) 1 else -1,
            if (side[i + 1] == 0) 1 else -1,
            if (side[i + 2] == 0) 1 else -1,
            if (side[i + 3] == 0) 1 else -1,
        };
        const w: Vec4 = .{
            @intCast(cell_weight[i]),
            @intCast(cell_weight[i + 1]),
            @intCast(cell_weight[i + 2]),
            @intCast(cell_weight[i + 3]),
        };
        acc = acc +% (s *% w) ^ (acc << @as(@Vector(4, u5), .{ 3, 5, 7, 11 }));
    }
    var h: u64 = (@as(u64, @as(u32, @bitCast(acc[0]))) << 32) ^ @as(u32, @bitCast(acc[1]));
    h ^= (@as(u64, @as(u32, @bitCast(acc[2]))) << 16) ^ @as(u32, @bitCast(acc[3]));
    while (i < side.len) : (i += 1) {
        h = (h *% 1099511628211) ^ (@as(u64, side[i]) * 257 + cell_weight[i]);
    }
    return h;
}

pub fn solve(alloc: std.mem.Allocator, hg: *const hg_mod.Hypergraph, init_seed: u64) !FmResult {
    const n = hg.num_cells;
    const m = hg.num_nets;

    const side = try alloc.alloc(u8, n);
    // Deterministic balanced initial partition using a shuffled index order
    var prng = std.Random.DefaultPrng.init(init_seed);
    const rand = prng.random();
    const order = try alloc.alloc(u32, n);
    for (0..n) |i| order[i] = @intCast(i);
    var i: usize = n;
    while (i > 1) {
        i -= 1;
        const j = rand.uintLessThan(usize, i + 1);
        const t = order[i];
        order[i] = order[j];
        order[j] = t;
    }

    var w0: u32 = 0;
    const half = hg.total_weight / 2;
    for (order) |c| {
        if (w0 + hg.cell_weight[c] <= half + hg.max_cell_weight / 2) {
            side[c] = 0;
            w0 += hg.cell_weight[c];
        } else {
            side[c] = 1;
        }
    }

    const initial_cut = hg.exactCutCost(side);
    const tol = @max(hg.total_weight / 10, hg.max_cell_weight * 2);
    const min_w0 = if (half > tol) half - tol else 0;
    const max_w0 = @min(hg.total_weight, half + tol);

    var ws = FmWorkspace{
        .hg = hg,
        .side = side,
        .locked = try alloc.alloc(bool, n),
        .gain = try alloc.alloc(i32, n),
        .count0 = try alloc.alloc(u32, m),
        .count1 = try alloc.alloc(u32, m),
        .b0 = try GainBuckets.init(alloc, n, hg.max_gain),
        .b1 = try GainBuckets.init(alloc, n, hg.max_gain),
        .move_cell = try alloc.alloc(u32, n),
        .move_cut = try alloc.alloc(u64, n),
        .move_w0 = try alloc.alloc(u32, n),
        .min_w0 = min_w0,
        .max_w0 = max_w0,
        .w0 = w0,
        .cur_cut = initial_cut,
    };

    var total_moves: u32 = 0;
    const passes = runFmPassTail(&ws, 0, 12, &total_moves);
    const final_cut = hg.exactCutCost(ws.side);
    if (final_cut > initial_cut) return error.CutIncreased;

    var final_w0: u32 = 0;
    for (0..n) |ci| {
        if (ws.side[ci] == 0) final_w0 += hg.cell_weight[ci];
    }
    if (final_w0 < min_w0 or final_w0 > max_w0) return error.BalanceViolated;

    return .{
        .initial_cut = initial_cut,
        .final_cut = final_cut,
        .w0 = final_w0,
        .w1 = hg.total_weight - final_w0,
        .passes = passes,
        .total_moves = total_moves,
        .simd_sig = simdSideChecksum(ws.side, hg.cell_weight),
    };
}
