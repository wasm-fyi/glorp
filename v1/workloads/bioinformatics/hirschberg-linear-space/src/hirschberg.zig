const std = @import("std");
const sc = @import("scoring.zig");

const ScoreModel = sc.ScoreModel;
const AlignmentOutput = sc.AlignmentOutput;

/// Computes only the last row of Needleman-Wunsch scores in O(min(a.len, b.len)) space
/// using two 1D score rows (`prev` and `curr`), scanning forward or reverse.
fn nwScoreRow(
    a: []const u8,
    b: []const u8,
    model: ScoreModel,
    reverse: bool,
    prev: []i32,
    curr: []i32,
    out_row: []i32,
) void {
    const n = b.len;
    prev[0] = 0;
    for (1..n + 1) |j| {
        prev[j] = prev[j - 1] + model.gap;
    }

    for (0..a.len) |i| {
        const ca = if (reverse) a[a.len - 1 - i] else a[i];
        curr[0] = prev[0] + model.gap;
        for (1..n + 1) |j| {
            const cb = if (reverse) b[b.len - j] else b[j - 1];
            const diag = prev[j - 1] + model.subst(ca, cb);
            const up = prev[j] + model.gap;
            const left = curr[j - 1] + model.gap;
            curr[j] = @max(diag, @max(up, left));
        }
        @memcpy(prev[0 .. n + 1], curr[0 .. n + 1]);
    }
    @memcpy(out_row[0 .. n + 1], prev[0 .. n + 1]);
}

fn alignSingleBase(
    alloc: std.mem.Allocator,
    base: u8,
    b: []const u8,
    model: ScoreModel,
    swapped: bool,
    out: *AlignmentOutput,
) !void {
    if (b.len == 0) {
        try out.appendOp(alloc, 'I', swapped);
        out.score += model.gap;
        return;
    }
    // Compare putting `base` at position j (match/mismatch) vs deleting all of `b` + inserting `base`
    var best_j: usize = b.len; // sentinel: pure gaps
    var best_score: i32 = model.gap * (@as(i32, @intCast(b.len)) + 1);
    for (0..b.len) |j| {
        const s = model.subst(base, b[j]) + model.gap * @as(i32, @intCast(b.len - 1));
        if (s >= best_score) {
            best_score = s;
            best_j = j;
        }
    }
    out.score += best_score;
    if (best_j == b.len) {
        try out.appendOp(alloc, 'I', swapped);
        for (0..b.len) |_| {
            try out.appendOp(alloc, 'D', swapped);
        }
    } else {
        for (0..best_j) |_| {
            try out.appendOp(alloc, 'D', swapped);
        }
        try out.appendOp(alloc, if (base == b[best_j]) '=' else 'X', swapped);
        for (best_j + 1..b.len) |_| {
            try out.appendOp(alloc, 'D', swapped);
        }
    }
}

const Scratch = struct {
    prev: []i32,
    curr: []i32,
    score_l: []i32,
    score_r: []i32,
    // Small leaf table of at most 256 cells for base-case acceleration (constant O(1) size)
    leaf_dp: [256]i32,
    leaf_ops: [64]u8,
};

fn alignSmallLeaf(
    alloc: std.mem.Allocator,
    a: []const u8,
    b: []const u8,
    model: ScoreModel,
    swapped: bool,
    scratch: *Scratch,
    out: *AlignmentOutput,
) !void {
    const rows = a.len + 1;
    const cols = b.len + 1;
    const dp = scratch.leaf_dp[0 .. rows * cols];

    dp[0] = 0;
    for (1..rows) |i| dp[i * cols] = @as(i32, @intCast(i)) * model.gap;
    for (1..cols) |j| dp[j] = @as(i32, @intCast(j)) * model.gap;

    for (1..rows) |i| {
        const ca = a[i - 1];
        const r = i * cols;
        const p = (i - 1) * cols;
        for (1..cols) |j| {
            const diag = dp[p + j - 1] + model.subst(ca, b[j - 1]);
            const up = dp[p + j] + model.gap;
            const left = dp[r + j - 1] + model.gap;
            dp[r + j] = @max(diag, @max(up, left));
        }
    }

    out.score += dp[a.len * cols + b.len];
    var op_len: usize = 0;
    var i = a.len;
    var j = b.len;
    while (i > 0 or j > 0) {
        if (i > 0 and j > 0) {
            const s = model.subst(a[i - 1], b[j - 1]);
            if (dp[i * cols + j] == dp[(i - 1) * cols + (j - 1)] + s) {
                scratch.leaf_ops[op_len] = if (a[i - 1] == b[j - 1]) '=' else 'X';
                op_len += 1;
                i -= 1;
                j -= 1;
                continue;
            }
        }
        if (i > 0 and dp[i * cols + j] == dp[(i - 1) * cols + j] + model.gap) {
            scratch.leaf_ops[op_len] = 'I';
            op_len += 1;
            i -= 1;
        } else {
            scratch.leaf_ops[op_len] = 'D';
            op_len += 1;
            j -= 1;
        }
    }

    while (op_len > 0) {
        op_len -= 1;
        try out.appendOp(alloc, scratch.leaf_ops[op_len], swapped);
    }
}

fn hirschbergRecurse(
    alloc: std.mem.Allocator,
    a_in: []const u8,
    b_in: []const u8,
    model: ScoreModel,
    swapped_in: bool,
    scratch: *Scratch,
    out: *AlignmentOutput,
) !void {
    // Always ensure b.len <= a.len so row scratch strictly requires O(min(n, m)) space!
    var a = a_in;
    var b = b_in;
    var swapped = swapped_in;
    if (a.len < b.len) {
        a = b_in;
        b = a_in;
        swapped = !swapped_in;
    }

    if (b.len == 0) {
        for (0..a.len) |_| {
            try out.appendOp(alloc, 'I', swapped);
            out.score += model.gap;
        }
        return;
    }
    if (a.len == 1) {
        try alignSingleBase(alloc, a[0], b, model, swapped, out);
        return;
    }
    if ((a.len + 1) * (b.len + 1) <= 256 and a.len + b.len <= 64) {
        try alignSmallLeaf(alloc, a, b, model, swapped, scratch, out);
        return;
    }

    const mid = a.len / 2;
    const n = b.len;

    // Note: score_l / score_r have capacity >= min(N, M) + 1; since b.len <= min(a_in, b_in)
    // is guaranteed only at top level? Wait: when a splits at mid, a[0..mid] could become shorter
    // than b, and the swap above makes the new b = a[0..mid] whose len <= mid <= max_row!
    nwScoreRow(a[0..mid], b, model, false, scratch.prev, scratch.curr, scratch.score_l);
    nwScoreRow(a[mid..], b, model, true, scratch.prev, scratch.curr, scratch.score_r);

    var split_j: usize = 0;
    var best_sum: i32 = std.math.minInt(i32);
    for (0..n + 1) |j| {
        const total = scratch.score_l[j] + scratch.score_r[n - j];
        if (total > best_sum) {
            best_sum = total;
            split_j = j;
        }
    }

    try hirschbergRecurse(alloc, a[0..mid], b[0..split_j], model, swapped, scratch, out);
    try hirschbergRecurse(alloc, a[mid..], b[split_j..], model, swapped, scratch, out);
}

pub fn alignHirschberg(
    alloc: std.mem.Allocator,
    a: []const u8,
    b: []const u8,
    model: ScoreModel,
) !AlignmentOutput {
    const row_cap = @min(a.len, b.len) + 1;
    var scratch = Scratch{
        .prev = try alloc.alloc(i32, row_cap),
        .curr = try alloc.alloc(i32, row_cap),
        .score_l = try alloc.alloc(i32, row_cap),
        .score_r = try alloc.alloc(i32, row_cap),
        .leaf_dp = undefined,
        .leaf_ops = undefined,
    };
    defer {
        alloc.free(scratch.prev);
        alloc.free(scratch.curr);
        alloc.free(scratch.score_l);
        alloc.free(scratch.score_r);
    }

    var out = AlignmentOutput{};
    try hirschbergRecurse(alloc, a, b, model, false, &scratch, &out);
    return out;
}

pub fn computeLinearScoreOnly(
    alloc: std.mem.Allocator,
    a: []const u8,
    b: []const u8,
    model: ScoreModel,
) !i32 {
    const short = if (a.len < b.len) a else b;
    const long = if (a.len < b.len) b else a;
    const n = short.len;
    const prev = try alloc.alloc(i32, n + 1);
    const curr = try alloc.alloc(i32, n + 1);
    const out_row = try alloc.alloc(i32, n + 1);
    defer {
        alloc.free(prev);
        alloc.free(curr);
        alloc.free(out_row);
    }
    nwScoreRow(long, short, model, false, prev, curr, out_row);
    return out_row[n];
}
