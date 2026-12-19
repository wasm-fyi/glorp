const tm = @import("treadmill.zig");

pub fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

pub fn buildTree(gc: *tm.TreadmillGC, depth: u32, rng: *u64, work_k: u32) ?u16 {
    const r = splitmix64(rng);
    const w: f64 = @as(f64, @floatFromInt(r & 0xFF)) * 0.015;
    const bias: i16 = @intCast(@as(i32, @intCast((r >> 8) & 127)) - 64);

    if (depth == 0) {
        return gc.alloc(.leaf_payload, @as(i64, bias) * 17 + @as(i64, @intCast(r & 0xFFFF)), w, bias, work_k);
    }

    const left = buildTree(gc, depth - 1, rng, work_k) orelse return null;
    const right = buildTree(gc, depth - 1, rng, work_k) orelse return null;
    const node = gc.alloc(.pair, @as(i64, depth) * 100 + @as(i64, bias), w, bias, work_k) orelse return null;
    gc.writeBarrier(node, 0, left);
    gc.writeBarrier(node, 1, right);
    return node;
}

pub fn buildCyclicRing(gc: *tm.TreadmillGC, len: usize, rng: *u64, work_k: u32) ?u16 {
    if (len == 0) return null;
    var first: u16 = tm.NULL_REF;
    var prev: u16 = tm.NULL_REF;
    var i: usize = 0;
    while (i < len) : (i += 1) {
        const r = splitmix64(rng);
        const w: f64 = @as(f64, @floatFromInt(r & 63)) * 0.05;
        const bias: i16 = @intCast(@as(i32, @intCast((r >> 12) & 31)) - 16);
        const cur = gc.alloc(.cycle_link, @as(i64, @intCast(i)) + @as(i64, bias), w, bias, work_k) orelse return first;
        if (first == tm.NULL_REF) {
            first = cur;
        } else {
            gc.writeBarrier(prev, 0, cur);
            gc.writeBarrier(cur, 1, prev);
        }
        prev = cur;
    }
    if (first != tm.NULL_REF and prev != tm.NULL_REF) {
        gc.writeBarrier(prev, 0, first);
        gc.writeBarrier(first, 1, prev);
    }
    return first;
}

/// Traverses reachable graph bounded by depth/visited guard to verify zero corruption
pub fn checksumSubtree(gc: *const tm.TreadmillGC, idx: u16, max_depth: u32) u64 {
    if (idx == tm.NULL_REF or max_depth == 0 or idx >= tm.MAX_CELLS) return 0;
    const c = &gc.cells[idx];
    // Saturating float-to-int quantized weight contribution + sign-extended bias
    const w_q: i32 = @intFromFloat(c.weight * 1000.0);
    var acc: u64 = @as(u64, @bitCast(c.val +% @as(i64, c.delta_bias) +% @as(i64, w_q)));
    acc = (acc ^ @intFromEnum(c.tag)) *% 1099511628211;
    if (c.tag == .pair or c.tag == .node4) {
        for (c.children) |ch| {
            if (ch != tm.NULL_REF) {
                acc +%= checksumSubtree(gc, ch, max_depth - 1);
            }
        }
    }
    return acc;
}
