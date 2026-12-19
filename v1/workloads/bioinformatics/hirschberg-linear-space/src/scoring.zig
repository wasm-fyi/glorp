const std = @import("std");

pub const ScoreModel = struct {
    match: i32,
    transition: i32,
    transversion: i32,
    gap: i32, // negative penalty per base

    pub fn subst(self: ScoreModel, a: u8, b: u8) i32 {
        if (a == b) return self.match;
        const a_pur = (a == 'A' or a == 'G');
        const b_pur = (b == 'A' or b == 'G');
        return if (a_pur == b_pur) self.transition else self.transversion;
    }
};

pub const CigarOp = packed struct {
    op: u8, // '=', 'X', 'I', 'D'
    len: u24,
};

pub const AlignmentOutput = struct {
    ops: std.ArrayListUnmanaged(CigarOp) = .empty,
    score: i32 = 0,
    matches: u32 = 0,
    mismatches: u32 = 0,
    insertions: u32 = 0,
    deletions: u32 = 0,

    pub fn appendOp(self: *AlignmentOutput, alloc: std.mem.Allocator, raw_op: u8, swapped: bool) !void {
        const op: u8 = if (swapped) switch (raw_op) {
            'I' => 'D',
            'D' => 'I',
            else => raw_op,
        } else raw_op;

        switch (op) {
            '=' => self.matches += 1,
            'X' => self.mismatches += 1,
            'I' => self.insertions += 1,
            'D' => self.deletions += 1,
            else => {},
        }

        const n = self.ops.items.len;
        if (n > 0 and self.ops.items[n - 1].op == op and self.ops.items[n - 1].len < 0xFFFFFF) {
            self.ops.items[n - 1].len += 1;
        } else {
            try self.ops.append(alloc, .{ .op = op, .len = 1 });
        }
    }

    pub fn verify(self: *const AlignmentOutput, a: []const u8, b: []const u8, model: ScoreModel) bool {
        var ia: usize = 0;
        var ib: usize = 0;
        var calc_score: i32 = 0;
        for (self.ops.items) |c| {
            var k: u32 = 0;
            while (k < c.len) : (k += 1) {
                switch (c.op) {
                    '=' => {
                        if (ia >= a.len or ib >= b.len or a[ia] != b[ib]) return false;
                        calc_score += model.subst(a[ia], b[ib]);
                        ia += 1;
                        ib += 1;
                    },
                    'X' => {
                        if (ia >= a.len or ib >= b.len or a[ia] == b[ib]) return false;
                        calc_score += model.subst(a[ia], b[ib]);
                        ia += 1;
                        ib += 1;
                    },
                    'I' => {
                        if (ia >= a.len) return false;
                        calc_score += model.gap;
                        ia += 1;
                    },
                    'D' => {
                        if (ib >= b.len) return false;
                        calc_score += model.gap;
                        ib += 1;
                    },
                    else => return false,
                }
            }
        }
        return ia == a.len and ib == b.len and calc_score == self.score;
    }
};

/// Reference O(nm) Needleman-Wunsch solver used to verify small contig slices.
pub fn needlemanWunschScore(
    alloc: std.mem.Allocator,
    a: []const u8,
    b: []const u8,
    model: ScoreModel,
) !i32 {
    const rows = a.len + 1;
    const cols = b.len + 1;
    const dp = try alloc.alloc(i32, rows * cols);
    defer alloc.free(dp);

    dp[0] = 0;
    for (1..rows) |i| {
        dp[i * cols] = @as(i32, @intCast(i)) * model.gap;
    }
    for (1..cols) |j| {
        dp[j] = @as(i32, @intCast(j)) * model.gap;
    }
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
    return dp[a.len * cols + b.len];
}
