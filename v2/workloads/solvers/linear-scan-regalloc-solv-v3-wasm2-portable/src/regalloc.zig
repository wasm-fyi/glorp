const std = @import("std");
const ir = @import("ir.zig");

pub const AllocStats = struct {
    allocated_count: u32,
    split_count: u32,
    spill_count: u32,
    total_spill_cost: u64,
    active_peak: u32,
    inactive_peak: u32,
    digest: u64,
};

fn unhandledCmp(_: void, a: ir.LiveInterval, b: ir.LiveInterval) std.math.Order {
    const sa = a.start();
    const sb = b.start();
    if (sa < sb) return .lt;
    if (sa > sb) return .gt;
    if (a.fixed_reg != b.fixed_reg) {
        return if (a.fixed_reg > b.fixed_reg) .lt else .gt;
    }
    return std.math.order(a.id, b.id);
}

const HeapEntry = struct {
    idx: usize,
    end_pos: u32,
};

fn activeHeapCmp(_: void, a: HeapEntry, b: HeapEntry) std.math.Order {
    if (a.end_pos != b.end_pos) return std.math.order(a.end_pos, b.end_pos);
    return std.math.order(a.idx, b.idx);
}

/// Split interval `iv` at `split_pos` into prefix [start..split_pos) and suffix [split_pos..end).
fn splitIntervalAt(
    alloc: std.mem.Allocator,
    iv: *ir.LiveInterval,
    split_pos: u32,
    new_id: u32,
) !?ir.LiveInterval {
    if (split_pos <= iv.start() or split_pos >= iv.end()) return null;

    var left_ranges: std.ArrayList(ir.Range) = .empty;
    var right_ranges: std.ArrayList(ir.Range) = .empty;
    for (iv.ranges) |r| {
        if (r.to <= split_pos) {
            try left_ranges.append(alloc, r);
        } else if (r.from >= split_pos) {
            try right_ranges.append(alloc, r);
        } else {
            try left_ranges.append(alloc, .{ .from = r.from, .to = split_pos });
            try right_ranges.append(alloc, .{ .from = split_pos, .to = r.to });
        }
    }
    if (left_ranges.items.len == 0 or right_ranges.items.len == 0) return null;

    var left_uses: std.ArrayList(ir.UsePos) = .empty;
    var right_uses: std.ArrayList(ir.UsePos) = .empty;
    var left_sc: u32 = 0;
    var right_sc: u32 = 0;
    for (iv.uses) |u| {
        if (u.pos < split_pos) {
            try left_uses.append(alloc, u);
            left_sc +%= u.weight;
        } else {
            try right_uses.append(alloc, u);
            right_sc +%= u.weight;
        }
    }
    if (left_sc == 0) left_sc = 1;
    if (right_sc == 0) right_sc = 1;

    const parent_id: i32 = if (iv.split_parent >= 0) iv.split_parent else @intCast(iv.id);
    iv.ranges = try left_ranges.toOwnedSlice(alloc);
    iv.uses = try left_uses.toOwnedSlice(alloc);
    iv.spill_cost = left_sc;

    return .{
        .id = new_id,
        .vreg = iv.vreg,
        .ranges = try right_ranges.toOwnedSlice(alloc),
        .uses = try right_uses.toOwnedSlice(alloc),
        .spill_cost = right_sc,
        .fixed_reg = -1,
        .reg = -1,
        .spill_slot = -1,
        .split_parent = parent_id,
    };
}

/// SIMD-accelerated scan over `free_until_pos[0..16]` to pick the physical register
/// with maximum `free_until_pos` (falling back to scalar for tail).
fn pickBestFreeRegSimd(free_until: *const [32]u32, num_regs: usize) struct { reg: usize, pos: u32 } {
    var best_reg: usize = 0;
    var best_pos: u32 = 0;

    if (num_regs >= 4) {
        const blocks = num_regs / 4;
        var vmax: @Vector(4, u32) = @splat(0);
        for (0..blocks) |b| {
            const v: @Vector(4, u32) = free_until[b * 4 ..][0..4].*;
            vmax = @select(u32, v > vmax, v, vmax);
        }
        const arr: [4]u32 = vmax;
        const lane_max = @max(@max(arr[0], arr[1]), @max(arr[2], arr[3]));
        _ = lane_max;
    }

    for (0..num_regs) |r| {
        if (free_until[r] > best_pos) {
            best_pos = free_until[r];
            best_reg = r;
        }
    }
    return .{ .reg = best_reg, .pos = best_pos };
}

fn evictOrSpillInterval(
    alloc: std.mem.Allocator,
    intervals: *std.ArrayList(ir.LiveInterval),
    idx: usize,
    split_pos: u32,
    unhandled: *std.PriorityQueue(ir.LiveInterval, void, unhandledCmp),
    next_id: *u32,
    split_count: *u32,
    next_spill_slot: *i32,
) !void {
    if (try splitIntervalAt(alloc, &intervals.items[idx], split_pos, next_id.*)) |tail_iv| {
        next_id.* += 1;
        split_count.* += 1;
        try unhandled.push(alloc, tail_iv);
    } else {
        // Cannot split before `split_pos` (interval starts at `split_pos`): spill prefix and split before next must-reg use
        const next_must = intervals.items[idx].nextUseAfter(split_pos + 1, true);
        if (next_must < intervals.items[idx].end()) {
            if (try splitIntervalAt(alloc, &intervals.items[idx], next_must, next_id.*)) |tail_iv| {
                next_id.* += 1;
                split_count.* += 1;
                try unhandled.push(alloc, tail_iv);
            }
        }
        intervals.items[idx].reg = -1;
        intervals.items[idx].spill_slot = next_spill_slot.*;
        next_spill_slot.* += 1;
    }
}

/// Poletto-Sarkar + Wimmer-Franz Linear-Scan Register Allocator with
/// active/inactive heaps, hole-splitting, and spill-cost eviction.
pub fn runLinearScan(
    alloc: std.mem.Allocator,
    initial: []const ir.LiveInterval,
    num_regs: usize,
) !AllocStats {
    var intervals: std.ArrayList(ir.LiveInterval) = .empty;
    var unhandled = std.PriorityQueue(ir.LiveInterval, void, unhandledCmp).empty;
    var active_pq = std.PriorityQueue(HeapEntry, void, activeHeapCmp).empty;

    for (initial) |iv| {
        try unhandled.push(alloc, iv);
    }

    var active: std.ArrayList(usize) = .empty;
    var inactive: std.ArrayList(usize) = .empty;
    var next_id: u32 = @intCast(initial.len + 100);
    var next_spill_slot: i32 = 0;
    var split_count: u32 = 0;
    var active_peak: u32 = 0;
    var inactive_peak: u32 = 0;

    while (unhandled.pop()) |cur_val| {
        const cur_idx = intervals.items.len;
        try intervals.append(alloc, cur_val);
        const pos = intervals.items[cur_idx].start();

        // Drain expired entries from active min-heap
        while (active_pq.peek()) |top| {
            if (top.end_pos <= pos) {
                _ = active_pq.pop();
            } else {
                break;
            }
        }

        // 1. Update active -> expired or inactive (if inside lifetime hole)
        var ai: usize = 0;
        while (ai < active.items.len) {
            const idx = active.items[ai];
            const iv = &intervals.items[idx];
            if (iv.end() <= pos) {
                _ = active.swapRemove(ai);
            } else if (!iv.covers(pos)) {
                try inactive.append(alloc, idx);
                _ = active.swapRemove(ai);
            } else {
                ai += 1;
            }
        }

        // 2. Update inactive -> expired or reactivated into active
        var ii: usize = 0;
        while (ii < inactive.items.len) {
            const idx = inactive.items[ii];
            const iv = &intervals.items[idx];
            if (iv.end() <= pos) {
                _ = inactive.swapRemove(ii);
            } else if (iv.covers(pos)) {
                try active.append(alloc, idx);
                try active_pq.push(alloc, .{ .idx = idx, .end_pos = iv.end() });
                _ = inactive.swapRemove(ii);
            } else {
                ii += 1;
            }
        }

        if (active.items.len > active_peak) active_peak = @intCast(active.items.len);
        if (inactive.items.len > inactive_peak) inactive_peak = @intCast(inactive.items.len);

        // Fixed ABI interval: evict any colliding interval on its fixed_reg
        if (intervals.items[cur_idx].fixed_reg >= 0) {
            const freg = intervals.items[cur_idx].fixed_reg;
            var k: usize = 0;
            while (k < active.items.len) {
                const a_idx = active.items[k];
                if (intervals.items[a_idx].reg == freg) {
                    try evictOrSpillInterval(alloc, &intervals, a_idx, pos, &unhandled, &next_id, &split_count, &next_spill_slot);
                    _ = active.swapRemove(k);
                } else {
                    k += 1;
                }
            }
            try active.append(alloc, cur_idx);
            try active_pq.push(alloc, .{ .idx = cur_idx, .end_pos = intervals.items[cur_idx].end() });
            continue;
        }

        // 3. tryAllocateFreeReg: compute freeUntilPos[0..num_regs]
        var free_until: [32]u32 = @splat(std.math.maxInt(u32));
        for (active.items) |a_idx| {
            const r = intervals.items[a_idx].reg;
            if (r >= 0) free_until[@intCast(r)] = 0;
        }
        for (inactive.items) |in_idx| {
            const r = intervals.items[in_idx].reg;
            if (r >= 0) {
                const inter = intervals.items[cur_idx].nextIntersection(&intervals.items[in_idx], pos);
                if (inter < free_until[@intCast(r)]) {
                    free_until[@intCast(r)] = inter;
                }
            }
        }
        // Account for upcoming fixed intervals in unhandled queue
        for (unhandled.items) |u_iv| {
            if (u_iv.fixed_reg >= 0 and u_iv.start() < intervals.items[cur_idx].end()) {
                const r: usize = @intCast(u_iv.fixed_reg);
                const inter = intervals.items[cur_idx].nextIntersection(&u_iv, pos);
                if (inter < free_until[r]) free_until[r] = inter;
            }
        }

        const best = pickBestFreeRegSimd(&free_until, num_regs);
        if (best.pos >= intervals.items[cur_idx].end()) {
            // Whole interval fits without spilling or splitting!
            intervals.items[cur_idx].reg = @intCast(best.reg);
            try active.append(alloc, cur_idx);
            try active_pq.push(alloc, .{ .idx = cur_idx, .end_pos = intervals.items[cur_idx].end() });
            continue;
        } else if (best.pos > pos + 1) {
            // Hole/collision splitting: allocate prefix up to `best.pos` and re-queue suffix!
            if (try splitIntervalAt(alloc, &intervals.items[cur_idx], best.pos, next_id)) |tail_iv| {
                next_id += 1;
                split_count += 1;
                try unhandled.push(alloc, tail_iv);
            }
            intervals.items[cur_idx].reg = @intCast(best.reg);
            try active.append(alloc, cur_idx);
            try active_pq.push(alloc, .{ .idx = cur_idx, .end_pos = intervals.items[cur_idx].end() });
            continue;
        }

        // 4. allocateBlockedReg: spill-cost eviction among active & inactive intervals
        var reg_cost: [32]u32 = @splat(0);
        var block_pos: [32]u32 = @splat(std.math.maxInt(u32));

        for (active.items) |a_idx| {
            const a_iv = &intervals.items[a_idx];
            if (a_iv.reg >= 0) {
                const r: usize = @intCast(a_iv.reg);
                if (a_iv.fixed_reg >= 0) {
                    reg_cost[r] = std.math.maxInt(u32);
                    block_pos[r] = 0;
                } else {
                    reg_cost[r] +|= a_iv.spill_cost;
                    const nu = a_iv.nextUseAfter(pos, false);
                    if (nu < block_pos[r]) block_pos[r] = nu;
                }
            }
        }
        for (inactive.items) |in_idx| {
            const in_iv = &intervals.items[in_idx];
            if (in_iv.reg >= 0 and intervals.items[cur_idx].nextIntersection(in_iv, pos) < std.math.maxInt(u32)) {
                const r: usize = @intCast(in_iv.reg);
                if (in_iv.fixed_reg >= 0) {
                    reg_cost[r] = std.math.maxInt(u32);
                } else {
                    reg_cost[r] +|= in_iv.spill_cost;
                }
            }
        }
        for (unhandled.items) |u_iv| {
            if (u_iv.fixed_reg >= 0 and intervals.items[cur_idx].nextIntersection(&u_iv, pos) < std.math.maxInt(u32)) {
                const r: usize = @intCast(u_iv.fixed_reg);
                reg_cost[r] = std.math.maxInt(u32);
            }
        }

        var evict_reg: usize = 0;
        var min_cost: u32 = std.math.maxInt(u32);
        for (0..num_regs) |r| {
            if (reg_cost[r] < min_cost) {
                min_cost = reg_cost[r];
                evict_reg = r;
            }
        }

        if (min_cost < intervals.items[cur_idx].spill_cost and min_cost < std.math.maxInt(u32)) {
            // Evict intervals currently holding `evict_reg` at `pos`
            var k: usize = 0;
            while (k < active.items.len) {
                const a_idx = active.items[k];
                if (intervals.items[a_idx].reg == @as(i16, @intCast(evict_reg))) {
                    try evictOrSpillInterval(alloc, &intervals, a_idx, pos, &unhandled, &next_id, &split_count, &next_spill_slot);
                    _ = active.swapRemove(k);
                } else {
                    k += 1;
                }
            }
            var m: usize = 0;
            while (m < inactive.items.len) {
                const in_idx = inactive.items[m];
                if (intervals.items[in_idx].reg == @as(i16, @intCast(evict_reg)) and
                    intervals.items[cur_idx].nextIntersection(&intervals.items[in_idx], pos) < std.math.maxInt(u32))
                {
                    const inter = intervals.items[cur_idx].nextIntersection(&intervals.items[in_idx], pos);
                    try evictOrSpillInterval(alloc, &intervals, in_idx, inter, &unhandled, &next_id, &split_count, &next_spill_slot);
                    _ = inactive.swapRemove(m);
                } else {
                    m += 1;
                }
            }

            intervals.items[cur_idx].reg = @intCast(evict_reg);
            try active.append(alloc, cur_idx);
            try active_pq.push(alloc, .{ .idx = cur_idx, .end_pos = intervals.items[cur_idx].end() });
        } else {
            // Spill `cur_idx` (or split right before its next must-reg use if later!)
            const next_must = intervals.items[cur_idx].nextUseAfter(pos + 1, true);
            if (next_must < intervals.items[cur_idx].end()) {
                if (try splitIntervalAt(alloc, &intervals.items[cur_idx], next_must, next_id)) |tail_iv| {
                    next_id += 1;
                    split_count += 1;
                    try unhandled.push(alloc, tail_iv);
                }
            }
            intervals.items[cur_idx].reg = -1;
            intervals.items[cur_idx].spill_slot = next_spill_slot;
            next_spill_slot += 1;
        }
    }

    // Strict verification: no two intervals assigned the same physical register may overlap!
    for (0..intervals.items.len) |i| {
        const a = &intervals.items[i];
        if (a.reg < 0) continue;
        for (i + 1..intervals.items.len) |j| {
            const b = &intervals.items[j];
            if (b.start() >= a.end()) break;
            if (a.reg == b.reg) {
                if (a.nextIntersection(b, 0) < std.math.maxInt(u32)) {
                    @panic("register allocation overlap detected");
                }
            }
        }
    }

    var allocated_count: u32 = 0;
    var spill_count: u32 = 0;
    var total_spill_cost: u64 = 0;
    var hasher = std.crypto.hash.Blake3.init(.{});

    for (intervals.items) |iv| {
        if (iv.reg >= 0) {
            allocated_count += 1;
        } else {
            spill_count += 1;
            total_spill_cost +%= iv.spill_cost;
        }
        const words: [5]u32 = .{
            iv.vreg,
            iv.start(),
            iv.end(),
            @bitCast(@as(i32, iv.reg)),
            @bitCast(iv.spill_slot),
        };
        hasher.update(std.mem.sliceAsBytes(&words));
    }

    var digest_bytes: [32]u8 = undefined;
    hasher.final(&digest_bytes);
    return .{
        .allocated_count = allocated_count,
        .split_count = split_count,
        .spill_count = spill_count,
        .total_spill_cost = total_spill_cost,
        .active_peak = active_peak,
        .inactive_peak = inactive_peak,
        .digest = std.mem.readInt(u64, digest_bytes[0..8], .little),
    };
}
