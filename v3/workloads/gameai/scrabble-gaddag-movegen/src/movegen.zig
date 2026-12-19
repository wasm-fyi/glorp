const std = @import("std");
const brd = @import("board.zig");
const gaddag = @import("gaddag.zig");

pub const Move = struct {
    row: u8,
    col: u8,
    horiz: bool,
    len: u8,
    score: u16,
    blank_mask: u32,
    word: [brd.SIZE]u8,
};

pub const Rack = struct {
    counts: [27]u8, // 0..25 = A..Z, 26 = '?' blank
    total: u8,

    pub fn fromLetters(tiles: []const u8) Rack {
        var r = Rack{ .counts = @splat(0), .total = 0 };
        for (tiles) |t| {
            if (t == '?') {
                r.counts[26] += 1;
                r.total += 1;
            } else if (t >= 'A' and t <= 'Z') {
                r.counts[t - 'A'] += 1;
                r.total += 1;
            }
        }
        return r;
    }

    pub fn simdSignature(self: *const Rack) i32 {
        var r16: [16]u8 align(16) = @splat(0);
        var w16: [16]i8 align(16) = @splat(0);
        for (0..16) |i| {
            r16[i] = self.counts[i] + self.counts[i % 11 + 16];
            w16[i] = @intCast(brd.LETTER_POINTS[i]);
        }
        return brd.gaddag_rack_simd_sig(&r16, &w16);
    }
};

const GenCtx = struct {
    board: *const brd.Board,
    dawg: gaddag.Dawg,
    moves: []Move,
    move_count: usize,
    horiz: bool,
    anchor_r: usize,
    anchor_c: usize,
    // Current partial placement along the line
    line_letters: [brd.SIZE]u8,
    line_present: [brd.SIZE]bool,
    line_is_blank: [brd.SIZE]bool,
    tiles_from_rack: u8,

    inline fn getCell(self: *const GenCtx, line_idx: usize, pos: usize) i16 {
        return if (self.horiz) self.board.cells[line_idx][pos] else self.board.cells[pos][line_idx];
    }

    inline fn getCrossMask(self: *const GenCtx, line_idx: usize, pos: usize) u32 {
        return if (self.horiz) self.board.cross_across[line_idx][pos] else self.board.cross_down[pos][line_idx];
    }

    inline fn getCrossSum(self: *const GenCtx, line_idx: usize, pos: usize) u16 {
        return if (self.horiz) self.board.cross_score_across[line_idx][pos] else self.board.cross_score_down[pos][line_idx];
    }

    inline fn getBonus(self: *const GenCtx, line_idx: usize, pos: usize) brd.Bonus {
        return if (self.horiz) brd.BONUS_GRID[line_idx][pos] else brd.BONUS_GRID[pos][line_idx];
    }

    fn recordMove(self: *GenCtx, min_pos: usize, max_pos: usize) void {
        if (self.tiles_from_rack == 0) return;
        if (self.move_count >= self.moves.len) return;

        // Extend bounds across any adjacent board tiles on left/right
        var start = min_pos;
        while (start > 0 and self.getCell(self.anchor_r, start - 1) >= 0) {
            start -= 1;
        }
        var end = max_pos;
        while (end + 1 < brd.SIZE and self.getCell(self.anchor_r, end + 1) >= 0) {
            end += 1;
        }

        const wlen = end - start + 1;
        if (wlen < 2) return;

        var main_sum: u16 = 0;
        var word_mult: u16 = 1;
        var cross_total: u16 = 0;
        var blank_mask: u32 = 0;
        var word_buf: [brd.SIZE]u8 = @splat(0);

        for (start..end + 1) |p| {
            const idx = p - start;
            const existing = self.getCell(self.anchor_r, p);
            if (existing >= 0) {
                const ch: u8 = @intCast(existing & 0x1F);
                word_buf[idx] = ch;
                if ((existing & 0x80) == 0) {
                    main_sum += brd.LETTER_POINTS[ch];
                } else {
                    blank_mask |= (@as(u32, 1) << @intCast(idx));
                }
            } else {
                const ch = self.line_letters[p];
                word_buf[idx] = ch;
                const is_b = self.line_is_blank[p];
                if (is_b) blank_mask |= (@as(u32, 1) << @intCast(idx));
                const base_pts: u16 = if (is_b) 0 else brd.LETTER_POINTS[ch];

                var lmult: u16 = 1;
                var wmult: u16 = 1;
                switch (self.getBonus(self.anchor_r, p)) {
                    .dl => lmult = 2,
                    .tl => lmult = 3,
                    .dw => wmult = 2,
                    .tw => wmult = 3,
                    .none => {},
                }
                main_sum += base_pts * lmult;
                word_mult *= wmult;

                const csum = self.getCrossSum(self.anchor_r, p);
                const has_perp = (p > 0 or true) and (csum > 0 or self.hasPerpNeighbor(p));
                if (has_perp) {
                    cross_total += (csum + base_pts * lmult) * wmult;
                }
            }
        }

        var score = main_sum * word_mult + cross_total;
        if (self.tiles_from_rack == 7) score += 50;

        self.moves[self.move_count] = .{
            .row = @intCast(if (self.horiz) self.anchor_r else start),
            .col = @intCast(if (self.horiz) start else self.anchor_r),
            .horiz = self.horiz,
            .len = @intCast(wlen),
            .score = score,
            .blank_mask = blank_mask,
            .word = word_buf,
        };
        self.move_count += 1;
    }

    inline fn hasPerpNeighbor(self: *const GenCtx, p: usize) bool {
        if (self.horiz) {
            if (self.anchor_r > 0 and self.board.cells[self.anchor_r - 1][p] >= 0) return true;
            if (self.anchor_r + 1 < brd.SIZE and self.board.cells[self.anchor_r + 1][p] >= 0) return true;
        } else {
            if (self.anchor_r > 0 and self.board.cells[p][self.anchor_r - 1] >= 0) return true;
            if (self.anchor_r + 1 < brd.SIZE and self.board.cells[p][self.anchor_r + 1] >= 0) return true;
        }
        return false;
    }

    fn gen(self: *GenCtx, pos: isize, min_pos: usize, max_pos: usize, rack: *Rack, state: i32, going_right: bool) void {
        if (pos < 0 or pos >= @as(isize, brd.SIZE)) return;
        const upos: usize = @intCast(pos);
        const existing = self.getCell(self.anchor_r, upos);

        if (existing >= 0) {
            const ch: u8 = @intCast(existing & 0x1F);
            const res = gaddag.stepArc(state, ch);
            if (res.found) {
                self.goOn(upos, ch, false, false, min_pos, max_pos, rack, res, going_right);
            }
            return;
        }

        const cross = self.getCrossMask(self.anchor_r, upos);
        if (cross == 0) return;

        for (0..26) |ch_u| {
            const ch: u8 = @intCast(ch_u);
            if ((cross & (@as(u32, 1) << @intCast(ch))) == 0) continue;

            if (rack.counts[ch] > 0) {
                const res = gaddag.stepArc(state, ch);
                if (res.found) {
                    rack.counts[ch] -= 1;
                    rack.total -= 1;
                    self.tiles_from_rack += 1;
                    self.goOn(upos, ch, true, false, min_pos, max_pos, rack, res, going_right);
                    self.tiles_from_rack -= 1;
                    rack.counts[ch] += 1;
                    rack.total += 1;
                }
            }
            if (rack.counts[26] > 0) {
                const res = gaddag.stepArc(state, ch);
                if (res.found) {
                    rack.counts[26] -= 1;
                    rack.total -= 1;
                    self.tiles_from_rack += 1;
                    self.goOn(upos, ch, true, true, min_pos, max_pos, rack, res, going_right);
                    self.tiles_from_rack -= 1;
                    rack.counts[26] += 1;
                    rack.total += 1;
                }
            }
        }
    }

    fn goOn(
        self: *GenCtx,
        pos: usize,
        ch: u8,
        placed_now: bool,
        is_blank: bool,
        min_pos_in: usize,
        max_pos_in: usize,
        rack: *Rack,
        res: gaddag.StepResult,
        going_right: bool,
    ) void {
        if (placed_now) {
            self.line_letters[pos] = ch;
            self.line_present[pos] = true;
            self.line_is_blank[pos] = is_blank;
        }
        const min_pos = @min(min_pos_in, pos);
        const max_pos = @max(max_pos_in, pos);

        if (!going_right) {
            // Can terminate here if no occupied square immediately to the left
            const left_free = (pos == 0 or self.getCell(self.anchor_r, pos - 1) < 0);
            const right_free = (self.anchor_c + 1 >= brd.SIZE or self.getCell(self.anchor_r, self.anchor_c + 1) < 0);
            if (res.is_terminal and left_free and right_free) {
                self.recordMove(min_pos, max_pos);
            }
            // Continue extending left if state has children and not hitting an already-processed anchor
            if (res.next_state > 0) {
                if (pos > 0 and !(pos - 1 == self.anchor_c)) {
                    self.gen(@as(isize, @intCast(pos)) - 1, min_pos, max_pos, rack, res.next_state, false);
                }
                // Or switch direction via '+' separator if left square is free
                if (left_free and self.anchor_c + 1 < brd.SIZE) {
                    const sep_res = gaddag.stepArc(res.next_state, gaddag.SEP);
                    if (sep_res.found and sep_res.next_state > 0) {
                        self.gen(@as(isize, @intCast(self.anchor_c)) + 1, min_pos, max_pos, rack, sep_res.next_state, true);
                    }
                }
            }
        } else {
            const right_free = (pos + 1 >= brd.SIZE or self.getCell(self.anchor_r, pos + 1) < 0);
            if (res.is_terminal and right_free) {
                self.recordMove(min_pos, max_pos);
            }
            if (res.next_state > 0 and pos + 1 < brd.SIZE) {
                self.gen(@as(isize, @intCast(pos)) + 1, min_pos, max_pos, rack, res.next_state, true);
            }
        }

        if (placed_now) {
            self.line_present[pos] = false;
            self.line_is_blank[pos] = false;
        }
    }
};

fn isAnchor(board: *const brd.Board, r: usize, c: usize, horiz: bool) bool {
    if (board.tiles_placed == 0) {
        return r == 7 and c == 7;
    }
    const empty = if (horiz) board.isEmpty(r, c) else board.isEmpty(c, r);
    if (!empty) return false;

    const rr = if (horiz) r else c;
    const cc = if (horiz) c else r;
    if (rr > 0 and !board.isEmpty(rr - 1, cc)) return true;
    if (rr + 1 < brd.SIZE and !board.isEmpty(rr + 1, cc)) return true;
    if (cc > 0 and !board.isEmpty(rr, cc - 1)) return true;
    if (cc + 1 < brd.SIZE and !board.isEmpty(rr, cc + 1)) return true;
    return false;
}

pub fn generateAllMoves(
    board: *const brd.Board,
    dawg: gaddag.Dawg,
    rack_in: *Rack,
    out_moves: []Move,
) usize {
    var ctx = GenCtx{
        .board = board,
        .dawg = dawg,
        .moves = out_moves,
        .move_count = 0,
        .horiz = true,
        .anchor_r = 0,
        .anchor_c = 0,
        .line_letters = @splat(0),
        .line_present = @splat(false),
        .line_is_blank = @splat(false),
        .tiles_from_rack = 0,
    };

    const dirs = [_]bool{ true, false };
    for (dirs) |horiz| {
        if (board.tiles_placed == 0 and !horiz) continue;
        ctx.horiz = horiz;
        for (0..brd.SIZE) |line_idx| {
            for (0..brd.SIZE) |pos| {
                if (!isAnchor(board, line_idx, pos, horiz)) continue;
                ctx.anchor_r = line_idx;
                ctx.anchor_c = pos;
                ctx.gen(@intCast(pos), pos, pos, rack_in, dawg.root_state, false);
            }
        }
    }

    return ctx.move_count;
}
