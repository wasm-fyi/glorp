const std = @import("std");

/// White moves 23 -> 0 and bears off below 0 (pts[i] > 0).
/// Black moves 0 -> 23 and bears off above 23 (pts[i] < 0).
pub const Board = struct {
    pts: [24]i8,
    bar_w: u8,
    bar_b: u8,
    off_w: u8,
    off_b: u8,
    turn: u1, // 0 = White, 1 = Black

    pub fn standard() Board {
        var b = Board{
            .pts = @splat(0),
            .bar_w = 0,
            .bar_b = 0,
            .off_w = 0,
            .off_b = 0,
            .turn = 0,
        };
        // White checkers (+): 2 on 23, 5 on 12, 3 on 7, 5 on 5
        b.pts[23] = 2;
        b.pts[12] = 5;
        b.pts[7] = 3;
        b.pts[5] = 5;
        // Black checkers (-): 2 on 0, 5 on 11, 3 on 16, 5 on 18
        b.pts[0] = -2;
        b.pts[11] = -5;
        b.pts[16] = -3;
        b.pts[18] = -5;
        return b;
    }

    pub fn hash(self: *const Board) u64 {
        var h: u64 = 14695981039346656037;
        for (self.pts) |p| {
            h ^= @as(u8, @bitCast(p));
            h *%= 1099511628211;
        }
        h ^= self.bar_w;
        h *%= 1099511628211;
        h ^= self.bar_b;
        h *%= 1099511628211;
        h ^= self.off_w;
        h *%= 1099511628211;
        h ^= self.off_b;
        h *%= 1099511628211;
        h ^= self.turn;
        h *%= 1099511628211;
        return h;
    }

    pub fn allInHome(self: *const Board, side: u1) bool {
        if (side == 0) {
            if (self.bar_w > 0) return false;
            for (6..24) |i| {
                if (self.pts[i] > 0) return false;
            }
            return true;
        } else {
            if (self.bar_b > 0) return false;
            for (0..18) |i| {
                if (self.pts[i] < 0) return false;
            }
            return true;
        }
    }

    pub fn highestChecker(self: *const Board, side: u1) i8 {
        if (side == 0) {
            var i: i8 = 5;
            while (i >= 0) : (i -= 1) {
                if (self.pts[@intCast(i)] > 0) return i + 1;
            }
            return 0;
        } else {
            var i: i8 = 18;
            while (i <= 23) : (i += 1) {
                if (self.pts[@intCast(i)] < 0) return 24 - i;
            }
            return 0;
        }
    }
};

pub const SubMove = struct {
    from: i8, // 25 = bar, 0..23 = point
    to: i8,   // -1 = bear off, 0..23 = point
};

pub const FullMove = struct {
    board: Board,
    board_hash: u64,
    steps: [4]SubMove,
    num_steps: u8,
};

pub const MAX_MOVES: usize = 64;

pub const MoveList = struct {
    items: [MAX_MOVES]FullMove,
    count: usize,
    max_dice_used: u8,
    max_single_die: u8,
};

fn tryApplySingleDie(b: *const Board, die: u8, out_boards: *[24]Board, out_steps: *[24]SubMove) usize {
    var n: usize = 0;
    const d: i8 = @intCast(die);
    if (b.turn == 0) {
        if (b.bar_w > 0) {
            const dst: usize = @intCast(24 - d);
            if (b.pts[dst] >= -1) {
                var nb = b.*;
                nb.bar_w -= 1;
                if (nb.pts[dst] == -1) {
                    nb.pts[dst] = 1;
                    nb.bar_b += 1;
                } else {
                    nb.pts[dst] += 1;
                }
                out_boards[n] = nb;
                out_steps[n] = .{ .from = 25, .to = @intCast(dst) };
                n += 1;
            }
            return n;
        }
        const can_bear = b.allInHome(0);
        const highest = if (can_bear) b.highestChecker(0) else 0;
        var src: i8 = 23;
        while (src >= 0) : (src -= 1) {
            const su: usize = @intCast(src);
            if (b.pts[su] <= 0) continue;
            const dst = src - d;
            if (dst >= 0) {
                const du: usize = @intCast(dst);
                if (b.pts[du] >= -1) {
                    var nb = b.*;
                    nb.pts[su] -= 1;
                    if (nb.pts[du] == -1) {
                        nb.pts[du] = 1;
                        nb.bar_b += 1;
                    } else {
                        nb.pts[du] += 1;
                    }
                    out_boards[n] = nb;
                    out_steps[n] = .{ .from = src, .to = dst };
                    n += 1;
                }
            } else if (can_bear) {
                const req_pip = src + 1;
                if (req_pip == d or (req_pip < d and req_pip == highest)) {
                    var nb = b.*;
                    nb.pts[su] -= 1;
                    nb.off_w += 1;
                    out_boards[n] = nb;
                    out_steps[n] = .{ .from = src, .to = -1 };
                    n += 1;
                }
            }
        }
    } else {
        if (b.bar_b > 0) {
            const dst: usize = @intCast(d - 1);
            if (b.pts[dst] <= 1) {
                var nb = b.*;
                nb.bar_b -= 1;
                if (nb.pts[dst] == 1) {
                    nb.pts[dst] = -1;
                    nb.bar_w += 1;
                } else {
                    nb.pts[dst] -= 1;
                }
                out_boards[n] = nb;
                out_steps[n] = .{ .from = 25, .to = @intCast(dst) };
                n += 1;
            }
            return n;
        }
        const can_bear = b.allInHome(1);
        const highest = if (can_bear) b.highestChecker(1) else 0;
        var src: i8 = 0;
        while (src <= 23) : (src += 1) {
            const su: usize = @intCast(src);
            if (b.pts[su] >= 0) continue;
            const dst = src + d;
            if (dst <= 23) {
                const du: usize = @intCast(dst);
                if (b.pts[du] <= 1) {
                    var nb = b.*;
                    nb.pts[su] += 1;
                    if (nb.pts[du] == 1) {
                        nb.pts[du] = -1;
                        nb.bar_w += 1;
                    } else {
                        nb.pts[du] -= 1;
                    }
                    out_boards[n] = nb;
                    out_steps[n] = .{ .from = src, .to = dst };
                    n += 1;
                }
            } else if (can_bear) {
                const req_pip = 24 - src;
                if (req_pip == d or (req_pip < d and req_pip == highest)) {
                    var nb = b.*;
                    nb.pts[su] += 1;
                    nb.off_b += 1;
                    out_boards[n] = nb;
                    out_steps[n] = .{ .from = src, .to = -1 };
                    n += 1;
                }
            }
        }
    }
    return n;
}

fn pushCandidate(
    list: *MoveList,
    b: Board,
    steps: [4]SubMove,
    num_steps: u8,
    first_die: u8,
) void {
    var nb = b;
    nb.turn ^= 1;
    const h = nb.hash();

    if (num_steps > list.max_dice_used or (num_steps == 1 and list.max_dice_used == 1 and first_die > list.max_single_die)) {
        list.count = 0;
        list.max_dice_used = num_steps;
        if (num_steps == 1) list.max_single_die = first_die;
    } else if (num_steps < list.max_dice_used) {
        return;
    } else if (num_steps == 1 and first_die < list.max_single_die) {
        return;
    }

    for (0..list.count) |i| {
        if (list.items[i].board_hash == h) return;
    }
    if (list.count < MAX_MOVES) {
        list.items[list.count] = .{
            .board = nb,
            .board_hash = h,
            .steps = steps,
            .num_steps = num_steps,
        };
        list.count += 1;
    }
}

fn searchDiceSeq(
    b: *const Board,
    dice: []const u8,
    idx: usize,
    cur_steps: *[4]SubMove,
    used: u8,
    first_die: u8,
    list: *MoveList,
) void {
    if (idx >= dice.len) {
        if (used > 0) {
            pushCandidate(list, b.*, cur_steps.*, used, first_die);
        }
        return;
    }
    var next_boards: [24]Board = undefined;
    var next_steps: [24]SubMove = undefined;
    const n = tryApplySingleDie(b, dice[idx], &next_boards, &next_steps);
    if (n == 0) {
        // Cannot play dice[idx]; stop this branch and record partial move if any
        if (used > 0) {
            pushCandidate(list, b.*, cur_steps.*, used, first_die);
        }
        return;
    }
    for (0..n) |i| {
        cur_steps[used] = next_steps[i];
        const fd = if (used == 0) dice[idx] else first_die;
        searchDiceSeq(&next_boards[i], dice, idx + 1, cur_steps, used + 1, fd, list);
    }
}

pub fn generateLegalMoves(b: *const Board, d1: u8, d2: u8, list: *MoveList) void {
    list.count = 0;
    list.max_dice_used = 0;
    list.max_single_die = 0;

    var steps: [4]SubMove = @splat(.{ .from = 0, .to = 0 });
    if (d1 == d2) {
        const dice = [_]u8{ d1, d1, d1, d1 };
        searchDiceSeq(b, &dice, 0, &steps, 0, 0, list);
    } else {
        const seq1 = [_]u8{ d1, d2 };
        const seq2 = [_]u8{ d2, d1 };
        searchDiceSeq(b, &seq1, 0, &steps, 0, 0, list);
        searchDiceSeq(b, &seq2, 0, &steps, 0, 0, list);
    }

    // If no moves possible at all, add a pass move
    if (list.count == 0) {
        var nb = b.*;
        nb.turn ^= 1;
        list.items[0] = .{
            .board = nb,
            .board_hash = nb.hash(),
            .steps = steps,
            .num_steps = 0,
        };
        list.count = 1;
    }
}
