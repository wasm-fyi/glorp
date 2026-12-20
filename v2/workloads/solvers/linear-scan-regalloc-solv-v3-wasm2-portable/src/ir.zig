const std = @import("std");

pub const Range = struct {
    from: u32,
    to: u32,
};

pub const UsePos = struct {
    pos: u32,
    must_reg: bool,
    weight: u32,
};

pub const LiveInterval = struct {
    id: u32,
    vreg: u32,
    ranges: []Range,
    uses: []UsePos,
    spill_cost: u32,
    fixed_reg: i16, // >= 0 if precolored ABI/call-clobber interval
    reg: i16,
    spill_slot: i32,
    split_parent: i32,

    pub inline fn start(self: *const LiveInterval) u32 {
        return self.ranges[0].from;
    }

    pub inline fn end(self: *const LiveInterval) u32 {
        return self.ranges[self.ranges.len - 1].to;
    }

    pub fn covers(self: *const LiveInterval, pos: u32) bool {
        for (self.ranges) |r| {
            if (pos >= r.from and pos < r.to) return true;
            if (r.from > pos) break;
        }
        return false;
    }

    /// First intersection point >= min_pos between `self` and `other`, or `std.math.maxInt(u32)` if disjoint.
    pub fn nextIntersection(self: *const LiveInterval, other: *const LiveInterval, min_pos: u32) u32 {
        var i: usize = 0;
        var j: usize = 0;
        while (i < self.ranges.len and j < other.ranges.len) {
            const a = self.ranges[i];
            const b = other.ranges[j];
            if (a.to <= min_pos) {
                i += 1;
                continue;
            }
            if (b.to <= min_pos) {
                j += 1;
                continue;
            }
            const lo = @max(min_pos, @max(a.from, b.from));
            const hi = @min(a.to, b.to);
            if (lo < hi) return lo;
            if (a.to < b.to) {
                i += 1;
            } else {
                j += 1;
            }
        }
        return std.math.maxInt(u32);
    }

    /// Next use position >= min_pos (preferring must_reg uses).
    pub fn nextUseAfter(self: *const LiveInterval, min_pos: u32, must_only: bool) u32 {
        for (self.uses) |u| {
            if (u.pos >= min_pos and (!must_only or u.must_reg)) return u.pos;
        }
        return std.math.maxInt(u32);
    }
};

fn splitMix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn rangeLessThan(_: void, a: Range, b: Range) bool {
    if (a.from != b.from) return a.from < b.from;
    return a.to < b.to;
}

fn useLessThan(_: void, a: UsePos, b: UsePos) bool {
    return a.pos < b.pos;
}

pub fn intervalLessThan(_: void, a: LiveInterval, b: LiveInterval) bool {
    const sa = a.start();
    const sb = b.start();
    if (sa != sb) return sa < sb;
    if (a.fixed_reg != b.fixed_reg) return a.fixed_reg > b.fixed_reg;
    return a.vreg < b.vreg;
}

/// Synthesize realistic SSA live intervals with lifetime holes, loop-weighted
/// spill costs, and fixed ABI/call-site constraints.
pub fn buildSsaIntervals(
    alloc: std.mem.Allocator,
    scenario: usize,
    num_regs: usize,
) ![]LiveInterval {
    var rng: u64 = 0x51A5_C4A2_0000_0001 +% @as(u64, @intCast(scenario)) *% 0x9e3779b97f4a7c15;

    const num_vregs: usize = switch (scenario) {
        0 => 72,  // Tight loop kernel with high live-through pressure
        1 => 110, // Diamond/switch CFG with fragmented lifetime holes
        2 => 140, // Call-heavy SSA IR with fixed caller-saved clobbers
        else => 180, // Register-starved spill stress function
    };
    const code_len: u32 = switch (scenario) {
        0 => 320,
        1 => 480,
        2 => 640,
        else => 720,
    };

    var out: std.ArrayList(LiveInterval) = .empty;
    var next_id: u32 = 0;

    // Synthesize virtual register intervals with 1..3 disjoint segments (holes!)
    for (0..num_vregs) |v| {
        const s0: u32 = @intCast((splitMix64(&rng) % (code_len - 24)));
        const span0: u32 = 12 + @as(u32, @intCast(splitMix64(&rng) % 76));
        const e0: u32 = @min(code_len, s0 + span0);

        var rlist: std.ArrayList(Range) = .empty;
        try rlist.append(alloc, .{ .from = s0, .to = e0 });

        var ulist: std.ArrayList(UsePos) = .empty;
        try ulist.append(alloc, .{ .pos = s0, .must_reg = true, .weight = 2 });
        if (e0 > s0 + 4) {
            const mid = s0 + (e0 - s0) / 2;
            try ulist.append(alloc, .{ .pos = mid, .must_reg = (v % 3 != 0), .weight = 3 });
        }
        try ulist.append(alloc, .{ .pos = e0 - 1, .must_reg = true, .weight = 2 });

        // Add lifetime hole + second/third live segment for ~45% of vregs
        if (scenario != 0 and (v % 2 == 0) and e0 + 30 < code_len) {
            const gap: u32 = 8 + @as(u32, @intCast(splitMix64(&rng) % 24));
            const s1 = e0 + gap;
            const span1: u32 = 10 + @as(u32, @intCast(splitMix64(&rng) % 52));
            const e1 = @min(code_len, s1 + span1);
            if (e1 > s1 + 2) {
                try rlist.append(alloc, .{ .from = s1, .to = e1 });
                try ulist.append(alloc, .{ .pos = s1 + 1, .must_reg = true, .weight = 4 });
                try ulist.append(alloc, .{ .pos = e1 - 1, .must_reg = false, .weight = 2 });
            }
        }

        // Loop nesting bonus in middle region [code_len/4 .. 3*code_len/4]
        var loop_weight: u32 = 1;
        if (s0 >= code_len / 4 and e0 <= (3 * code_len) / 4) {
            loop_weight = 10;
        } else if (v % 5 == 0) {
            loop_weight = 5;
        }
        var sc: u32 = 0;
        for (ulist.items) |u| sc +%= u.weight * loop_weight;

        std.sort.pdq(Range, rlist.items, {}, rangeLessThan);
        std.sort.pdq(UsePos, ulist.items, {}, useLessThan);

        try out.append(alloc, .{
            .id = next_id,
            .vreg = @intCast(v),
            .ranges = try rlist.toOwnedSlice(alloc),
            .uses = try ulist.toOwnedSlice(alloc),
            .spill_cost = sc,
            .fixed_reg = -1,
            .reg = -1,
            .spill_slot = -1,
            .split_parent = -1,
        });
        next_id += 1;
    }

    // Add fixed ABI/call-site clobber intervals on caller-saved registers (0..min(2, num_regs))
    if (scenario >= 2 and num_regs >= 4) {
        var call_pos: u32 = 48;
        while (call_pos + 6 < code_len) : (call_pos += 84) {
            for (0..2) |r| {
                const rngs = try alloc.alloc(Range, 1);
                rngs[0] = .{ .from = call_pos, .to = call_pos + 2 };
                const uses = try alloc.alloc(UsePos, 1);
                uses[0] = .{ .pos = call_pos, .must_reg = true, .weight = 100 };
                try out.append(alloc, .{
                    .id = next_id,
                    .vreg = 10_000 + next_id,
                    .ranges = rngs,
                    .uses = uses,
                    .spill_cost = 100_000,
                    .fixed_reg = @intCast(r),
                    .reg = @intCast(r),
                    .spill_slot = -1,
                    .split_parent = -1,
                });
                next_id += 1;
            }
        }
    }

    std.sort.pdq(LiveInterval, out.items, {}, intervalLessThan);
    return try out.toOwnedSlice(alloc);
}
